package sh.kettu.kit.model

// Computer (host) mentions in sent user messages. The desktop/web composer expands inline
// `[[host:<id>]]` tokens into `[@Name]` markers and appends a `Referenced computer(s)` block
// with structured `host` coordinates. Mirrors desktop's `src/shared/host-mentions.ts`.

const val HOST_MENTION_SINGLE_HEADER =
    "Referenced computer (pass the exact `host` value to `start_session`, `list_agents`, `list_sessions`, `send_message`, or `computer_*` tools; omit `host` for local):"
const val HOST_MENTION_PLURAL_HEADER =
    "Referenced computers (pass the exact `host` value to `start_session`, `list_agents`, `list_sessions`, `send_message`, or `computer_*` tools; omit `host` for local):"

private val HOST_MENTION_HEADERS = setOf(
    HOST_MENTION_SINGLE_HEADER,
    HOST_MENTION_PLURAL_HEADER,
)

private val KNOWN_HOST_PLATFORMS = setOf(
    "aix",
    "android",
    "cygwin",
    "darwin",
    "freebsd",
    "haiku",
    "linux",
    "netbsd",
    "openbsd",
    "sunos",
    "win32",
)

private val KNOWN_HOST_STATUSES = setOf(
    "online",
    "standby",
    "offline",
    "connecting",
)

/**
 * Recognized Kettu trailing metadata block prefixes that may legitimately follow the computer
 * block in canonical serialization order (sessions, workspace resources, browser elements,
 * attached artifacts).
 */
private val TRAILING_METADATA_HEADER_PREFIXES = listOf(
    "Referenced session",
    "Referenced sessions",
    "Referenced project session",
    "Referenced project sessions",
    "Referenced workspace resource:",
    "Referenced workspace resources:",
    "Referenced browser element (",
    "Referenced browser elements (",
    "Attached artifact (",
    "Attached artifacts (",
)

/** A computer referenced in a sent user message's `Referenced computer(s)` block. */
data class HostMentionRef(
    /** Draft-local token id referenced by `[[host:<id>]]` in the restored display text. */
    val id: String,
    /** Target host id from the sending session's perspective, or null when `host` is `local`. */
    val hostId: String?,
    /** Display name shown on the inline computer chip. */
    val name: String,
    /** Raw Node `process.platform` string (e.g. `"darwin"`, `"win32"`, `"linux"`). */
    val platform: String,
    /** Original reported hostname when distinct from [name]. */
    val hostName: String? = null,
    /** Connection state captured when referenced (`online`, `standby`, `offline`, `connecting`). */
    val status: String? = null,
)

/** Result of stripping a `Referenced computer(s)` block from a sent message. */
data class HostMentionsPrompt(
    /** Message body with `[@Name]` markers restored to `[[host:<id>]]` tokens. */
    val text: String,
    /** Structured computer references parsed from the trailing block. */
    val hosts: List<HostMentionRef>,
) {
    val hostsById: Map<String, HostMentionRef>
        get() = hosts.associateBy { it.id }
}

/** One resolved `[[host:<id>]]` token span inside display text. */
data class MatchedHostMentionToken(
    val range: IntRange,
    val host: HostMentionRef,
)

/** Encodes a local computer-reference id as its inline display token. */
fun hostMentionToken(id: String): String = "[[host:$id]]"

/**
 * Extracts a `Referenced computer(s)` block from a sent prompt, restoring inline `[@Name]`
 * markers to `[[host:<id>]]` tokens so the UI renders native computer chips. Returns null when
 * no valid computer-reference block is present.
 */
fun splitHostMentionsPrompt(raw: String, idPrefix: String = "h"): HostMentionsPrompt? {
    if ("Referenced computer" !in raw) return null
    val normalized = raw.replace("\r\n", "\n").trimEnd()
    if (normalized.isEmpty()) return null
    val lines = normalized.split('\n')

    // Partition into blank-line-separated blocks so a computer block followed by other canonical
    // Kettu trailing blocks (e.g. sessions or attached artifacts) is still extracted cleanly.
    val blocks = ArrayList<IntRange>()
    var idx = 0
    while (idx < lines.size) {
        while (idx < lines.size && lines[idx].isEmpty()) idx++
        if (idx >= lines.size) break
        val start = idx
        while (idx < lines.size && lines[idx].isNotEmpty()) idx++
        blocks += start until idx
    }
    if (blocks.isEmpty()) return null

    var hostBlockIndex = -1
    for (b in blocks.lastIndex downTo 0) {
        val firstLine = lines[blocks[b].first]
        if (firstLine in HOST_MENTION_HEADERS) {
            hostBlockIndex = b
            break
        }
        if (TRAILING_METADATA_HEADER_PREFIXES.none { firstLine.startsWith(it) }) {
            return null
        }
    }
    if (hostBlockIndex < 0) return null

    val hostRange = blocks[hostBlockIndex]
    val bulletStart = hostRange.first + 1
    if (bulletStart > hostRange.last) return null

    val parsed = ArrayList<Pair<String, HostMentionRef>>(hostRange.last - bulletStart + 1)
    for ((offset, lineIdx) in (bulletStart..hostRange.last).withIndex()) {
        val entry = parseHostMentionLine(lines[lineIdx], "$idPrefix${offset + 1}") ?: return null
        parsed += entry
    }
    if (parsed.isEmpty()) return null

    var body = if (hostRange.first == 0) {
        ""
    } else {
        lines.subList(0, hostRange.first).joinToString("\n").trimEnd()
    }
    if (body.isNotEmpty()) {
        body = replaceHostMarkers(body, parsed)
    }

    val trailingStartBlock = hostBlockIndex + 1
    if (trailingStartBlock < blocks.size) {
        val tailStartLine = blocks[trailingStartBlock].first
        val tail = lines.subList(tailStartLine, lines.size).joinToString("\n")
        if (tail.isNotEmpty()) {
            body = if (body.isEmpty()) tail else "$body\n\n$tail"
        }
    }

    return HostMentionsPrompt(text = body, hosts = parsed.map { it.second })
}

/** Finds every resolved `[[host:<id>]]` token in [text] in a single linear O(N) pass. */
fun findHostMentionTokens(
    text: String,
    resolve: (String) -> HostMentionRef?,
): List<MatchedHostMentionToken> {
    if ("[[host:" !in text) return emptyList()
    val out = ArrayList<MatchedHostMentionToken>()
    val prefix = "[[host:"
    var i = 0
    val len = text.length
    while (i < len) {
        val start = text.indexOf(prefix, i)
        if (start < 0) break
        val idStart = start + prefix.length
        var scan = idStart
        while (scan < len && isTokenIdChar(text[scan])) scan++
        if (scan > idStart && scan + 1 < len && text[scan] == ']' && text[scan + 1] == ']') {
            val id = text.substring(idStart, scan)
            val host = resolve(id)
            if (host != null) {
                out += MatchedHostMentionToken(range = start..(scan + 1), host = host)
                i = scan + 2
                continue
            }
        }
        i = idStart
    }
    return out
}

/** Replaces resolved `[[host:<id>]]` tokens in [text] with readable `@Name` text. */
fun expandHostMentionTokens(text: String, hostsById: Map<String, HostMentionRef>): String {
    if (hostsById.isEmpty()) return text
    val tokens = findHostMentionTokens(text) { hostsById[it] }
    if (tokens.isEmpty()) return text
    val sb = StringBuilder(text.length)
    var cursor = 0
    for (token in tokens) {
        sb.append(text, cursor, token.range.first)
        sb.append('@').append(token.host.name)
        cursor = token.range.last + 1
    }
    sb.append(text, cursor, text.length)
    return sb.toString()
}

/** Strips any trailing `Referenced computer(s)` block and renders inline mentions as `@Name`. */
fun readableHostMentionsText(raw: String): String {
    val parsed = splitHostMentionsPrompt(raw) ?: return raw
    return expandHostMentionTokens(parsed.text, parsed.hostsById)
}

private fun isTokenIdChar(ch: Char): Boolean =
    (ch in '0'..'9') || (ch in 'A'..'Z') || (ch in 'a'..'z') || ch == '_' || ch == '-'

private fun parseHostMentionLine(line: String, id: String): Pair<String, HostMentionRef>? {
    if (!line.startsWith("- [@") || !line.endsWith(")")) return null
    val markerStart = 2
    val markerClose = line.indexOf(']', markerStart)
    if (markerClose < 0) return null
    val afterMarker = markerClose + 1
    val marker = line.substring(markerStart, afterMarker)
    if (marker.length < 4) return null
    if (!line.startsWith(" (", afterMarker)) return null

    val bodyStart = afterMarker + 2
    val bodyEnd = line.length - 1
    if (bodyStart >= bodyEnd) return null
    val fields = parseFieldList(line.substring(bodyStart, bodyEnd)) ?: return null

    val rawHost = fields["host"]?.takeIf { it.isNotEmpty() } ?: return null
    val name = fields["name"]?.takeIf { it.isNotEmpty() } ?: return null
    val platform = fields["platform"]?.takeIf { it in KNOWN_HOST_PLATFORMS } ?: return null
    val hostId = if (rawHost == "local") null else rawHost
    val hostName = fields["hostName"]?.takeIf { it.isNotEmpty() }
    val status = fields["status"]?.takeIf { it in KNOWN_HOST_STATUSES }

    return marker to HostMentionRef(
        id = id,
        hostId = hostId,
        name = name,
        platform = platform,
        hostName = hostName,
        status = status,
    )
}

private fun parseFieldList(body: String): Map<String, String>? {
    val fields = LinkedHashMap<String, String>()
    var cursor = 0
    val len = body.length
    var first = true

    while (cursor < len) {
        if (!first) {
            if (!body.startsWith(", ", cursor)) return null
            cursor += 2
        }
        first = false

        if (cursor >= len || body[cursor] != '`') return null
        val keyStart = cursor + 1
        val keyClose = body.indexOf('`', keyStart)
        if (keyClose <= keyStart) return null
        val key = body.substring(keyStart, keyClose)
        if (!key.all { it in 'A'..'Z' || it in 'a'..'z' }) return null

        cursor = keyClose + 1
        if (cursor >= len || body[cursor] != ':') return null
        cursor++
        while (cursor < len && (body[cursor] == ' ' || body[cursor] == '\t')) cursor++

        if (cursor >= len || body[cursor] != '`') return null
        val valStart = cursor + 1
        val valClose = body.indexOf('`', valStart)
        if (valClose < valStart) return null
        fields[key] = body.substring(valStart, valClose)
        cursor = valClose + 1
    }

    return if (fields.isEmpty()) null else fields
}

private fun replaceHostMarkers(body: String, entries: List<Pair<String, HostMentionRef>>): String {
    val ordered = entries.sortedByDescending { it.first.length }
    val sb = StringBuilder(body.length)
    var i = 0
    val len = body.length
    while (i < len) {
        if (body[i] == '[') {
            val hit = ordered.firstOrNull { body.startsWith(it.first, i) }
            if (hit != null) {
                sb.append(hostMentionToken(hit.second.id))
                i += hit.first.length
                continue
            }
        }
        sb.append(body[i])
        i++
    }
    return sb.toString()
}
