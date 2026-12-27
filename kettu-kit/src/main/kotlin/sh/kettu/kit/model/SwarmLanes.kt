package sh.kettu.kit.model

import java.time.Instant
import java.time.LocalDateTime
import java.time.OffsetDateTime
import java.time.ZoneId
import java.time.ZonedDateTime
import java.time.format.DateTimeFormatter
import java.util.Locale

// ============================================================================
// Pure Swarm Derivation: Member Palette, Lanes Timeline, Activity Counts,
// Collaboration Board Messages, and Session-List Member Rows.
// Ported from KettuAI/Kettu `src/shared/swarm.ts`.
// ============================================================================

/** Default shared message board channel name. */
const val DEFAULT_SWARM_CHANNEL: String = "general"

private const val MINUTE_MS: Long = 60_000L

/** Fixed side-panel / phone lanes window (12 minutes). */
const val SWARM_PANEL_SPAN_MS: Long = 12L * MINUTE_MS

/** Minimum wide/maximized lanes window (10 minutes). */
const val SWARM_MAX_MIN_SPAN_MS: Long = 10L * MINUTE_MS

/** Maximum wide/maximized lanes window (2 hours). */
const val SWARM_MAX_MAX_SPAN_MS: Long = 120L * MINUTE_MS

private const val UNPROMPTED_FALLBACK_MS: Long = MINUTE_MS
private const val HANDOFF_CLOCK_SLACK_MS: Long = 1_000L
private const val MAX_TOOLTIP_SUMMARY_LINES: Int = 3

/** Semantic palette key for a Swarm member mark across lanes, board, and session list. */
enum class SwarmMemberColorKey(val rawValue: String) {
    BLUE("blue"),
    PURPLE("purple"),
    GREEN("green"),
    CYAN("cyan"),
    PINK("pink"),
}

/** Join-order color cycle for non-coordinator members (coordinator is fixed blue). */
val SWARM_WORKER_COLOR_KEYS: List<SwarmMemberColorKey> = listOf(
    SwarmMemberColorKey.PURPLE,
    SwarmMemberColorKey.GREEN,
    SwarmMemberColorKey.CYAN,
    SwarmMemberColorKey.PINK,
)

/** Pending approval request owned by a Swarm member's Kettu session. */
data class SwarmPendingApproval(
    val memberName: String,
    val sessionId: String,
    val entryId: String,
    val requestId: String? = null,
    val title: String,
    val ask: String? = null,
    val requestedAt: Long,
    val approveOptionId: String? = null,
    val rejectOptionId: String? = null,
    /** The permission asked for, which the approval card shows in full; null for other requests. */
    val permission: ThreadRequest.Permission? = null,
)

/** Block status on the Swarm member lanes timeline. */
enum class SwarmLaneTaskStatus(val rawValue: String) {
    DONE("done"),
    RUNNING("running"),
    WAITING("waiting"),
    FAILED("failed"),
}

/** Member lane descriptor with deterministic color key. */
data class SwarmLaneAgent(
    val id: String,
    val name: String,
    val role: SwarmMemberRole,
    val model: String? = null,
    val colorKey: SwarmMemberColorKey,
)

/** Single work stretch block derived for a member's lane. */
data class SwarmLaneTask(
    val id: String,
    val agentId: String,
    val title: String,
    val status: SwarmLaneTaskStatus,
    val start: Long,
    val end: Long? = null,
    val handoffTo: List<String> = emptyList(),
    val ask: String? = null,
    val summary: List<String> = emptyList(),
    val postSeq: Int? = null,
    val approval: SwarmPendingApproval? = null,
)

/** Complete derived lanes model shared by the Swarm panel and top-bar counts. */
data class SwarmLanesResult(
    val agents: List<SwarmLaneAgent>,
    val tasks: List<SwarmLaneTask>,
    val workingCount: Int,
    val needsYouCount: Int,
    val startedAt: Long,
    val latestActivityAt: Long,
    val now: Long,
)

/** Live working and pending-approval counts shared by the session header and lanes header. */
data class SwarmActivityCount(
    val workingCount: Int,
    val needsYouCount: Int,
)

/** Board message semantic kind. */
enum class SwarmBoardMessageKind(val rawValue: String) {
    ASK("ask"),
    REPLY("reply"),
    HANDOFF("handoff"),
    SHARE("share"),
    QUESTION("question"),
    SPAWN("spawn"),
}

/** Derived board message entry for the collaboration stream. */
data class SwarmBoardMessage(
    val id: String,
    val seq: Int,
    val channel: String,
    val from: String,
    val to: List<String>,
    val kind: SwarmBoardMessageKind,
    val text: String,
    val at: String? = null,
    val replyTo: String? = null,
) {
    val isToAll: Boolean get() = to.contains("all")
}

/** Derived member row for the session list under a Coordinator session. */
data class SwarmSidebarMember(
    val name: String,
    val colorKey: SwarmMemberColorKey,
    val sessionId: String? = null,
    val summary: SessionSummary? = null,
    val working: Boolean = false,
    val needsYou: Boolean = false,
)

private val MENTION_RE = Regex("""(?<![A-Za-z0-9._%+-])@(#?[A-Za-z0-9][A-Za-z0-9_-]{0,63})(?![A-Za-z0-9_-]|/)""")
private val REF_RE = Regex("""(?<![A-Za-z0-9_&#/@])#([1-9]\d{0,6})(?![A-Za-z0-9_])""")
private val DONE_TAG_RE = Regex("""\[done]""", RegexOption.IGNORE_CASE)
private val STALL_TAG_RE = Regex("""\[stall(?:ed)?]""", RegexOption.IGNORE_CASE)
private val FENCE_OPEN_RE = Regex("""^ {0,3}(`{3,}|~{3,})(.*)$""")
private val FENCE_CLOSE_RE = Regex("""^ {0,3}(`{3,}|~{3,})[ \t]*$""")
private val COORD_NAME_RE = Regex("""^coordinator(?:[-_]\d+)?$""")
private val VERIFIER_NAME_RE = Regex("""(?:^|[-_])verifier(?:[-_]\d+)?$""")
private val MONITOR_PREFIX_RE = Regex("""^monitor(?:[-_].+)$""")
private val MONITOR_SUFFIX_RE = Regex("""(?:^|[-_])monitor(?:[-_]\d+)?$""")
private val SHORT_TIME_RE = Regex("""^(\d{1,2}):(\d{2})(?::(\d{2}))?$""")
private val SQL_DATE_TIME_RE = Regex("""^\d{4}-\d{2}-\d{2} \d{2}:\d{2}""")
private val FENCE_LINE_RE = Regex("""^(?:`{3,}|~{3,})""")
private val BLOCKQUOTE_PREFIX_RE = Regex("""^(?:>\s*)+""")
private val HEADING_PREFIX_RE = Regex("""^#{1,6}\s+""")
private val LIST_PREFIX_RE = Regex("""^(?:[-*+]|\d+[.)])\s+""")
private val STATUS_TAG_RE = Regex("""\[(?:done|stall(?:ed)?)]""", RegexOption.IGNORE_CASE)
private val MD_IMAGE_RE = Regex("""!\[([^\]]*)]\([^)]*\)""")
private val MD_LINK_RE = Regex("""\[([^\]]+)]\([^)]*\)""")
private val INLINE_CODE_RE = Regex("""`+([^`]+)`+""")
private val STRONG_EM_RE = Regex("""(\*\*|__|~~)(.*?)\1""")
private val SINGLE_EM_RE = Regex("""(?<!\w)(\*|_)(?!\s)(.+?)(?<!\s)\1(?!\w)""")
private val WHITESPACE_RE = Regex("""\s+""")
private val LEADING_PUNCT_RE = Regex("""^[:\-—–·]+\s*""")
private val CLOCK_FMT: DateTimeFormatter = DateTimeFormatter.ofPattern("HH:mm", Locale.US)

private fun stripMarkdownCode(text: String): String {
    val lines = text.replace("\r\n", "\n").replace("\r", "\n").split("\n")
    val out = ArrayList<String>(lines.size)
    var fenceChar: Char? = null
    var fenceLen = 0

    for (line in lines) {
        if (fenceChar == null) {
            val open = FENCE_OPEN_RE.find(line)
            if (open != null) {
                val marker = open.groupValues[1]
                val info = open.groupValues[2]
                if (!(marker[0] == '`' && info.contains('`'))) {
                    fenceChar = marker[0]
                    fenceLen = marker.length
                    out.add("")
                    continue
                }
            }
            out.add(stripInlineCode(line))
        } else {
            val close = FENCE_CLOSE_RE.find(line)
            if (close != null && close.groupValues[1][0] == fenceChar && close.groupValues[1].length >= fenceLen) {
                fenceChar = null
                fenceLen = 0
            }
            out.add("")
        }
    }
    return out.joinToString("\n")
}

private fun stripInlineCode(line: String): String {
    if (!line.contains('`')) return line
    val sb = StringBuilder(line.length)
    var i = 0
    while (i < line.length) {
        if (line[i] != '`') {
            sb.append(line[i])
            i++
            continue
        }
        var ticks = 1
        while (i + ticks < line.length && line[i + ticks] == '`') ticks++
        val close = findClosingTicks(line, i + ticks, ticks)
        if (close == -1) {
            sb.append(line, i, i + ticks)
            i += ticks
        } else {
            sb.append(' ')
            i = close + ticks
        }
    }
    return sb.toString()
}

private fun findClosingTicks(line: String, from: Int, count: Int): Int {
    var i = from
    while (i < line.length) {
        if (line[i] != '`') {
            i++
            continue
        }
        var len = 1
        while (i + len < line.length && line[i + len] == '`') len++
        if (len == count) return i
        i += len
    }
    return -1
}

/** Normalizes a workspace isolation mode, falling back to [SwarmWorkspaceMode.INHERIT]. */
fun normalizeSwarmWorkspaceMode(value: String?): SwarmWorkspaceMode {
    val normalized = value?.trim()?.lowercase(Locale.ROOT) ?: return SwarmWorkspaceMode.INHERIT
    return when (normalized) {
        "share" -> SwarmWorkspaceMode.SHARE
        "branch" -> SwarmWorkspaceMode.BRANCH
        else -> SwarmWorkspaceMode.INHERIT
    }
}

/** Infers a Swarm member's semantic role from its name and optional explicit role field. */
fun inferSwarmMemberRole(name: String, explicitRole: String? = null): SwarmMemberRole {
    val rawRole = explicitRole?.trim()?.lowercase(Locale.ROOT).orEmpty()
    when (rawRole) {
        "coordinator" -> return SwarmMemberRole.COORDINATOR
        "verifier" -> return SwarmMemberRole.VERIFIER
        "monitor" -> return SwarmMemberRole.MONITOR
    }

    val normalized = name.trim().lowercase(Locale.ROOT)
    if (normalized == "coordinator" || COORD_NAME_RE.matches(normalized)) {
        return SwarmMemberRole.COORDINATOR
    }
    if (normalized == "verifier" || VERIFIER_NAME_RE.containsMatchIn(normalized)) {
        return SwarmMemberRole.VERIFIER
    }
    if (
        normalized == "monitor" ||
        MONITOR_PREFIX_RE.matches(normalized) ||
        MONITOR_SUFFIX_RE.containsMatchIn(normalized)
    ) {
        return SwarmMemberRole.MONITOR
    }
    return SwarmMemberRole.WORKER
}

/** Infers a non-coordinator worker role, ensuring `COORDINATOR` never escapes for a worker. */
fun inferSwarmWorkerRole(name: String, explicitRole: String? = null): SwarmMemberRole {
    val role = inferSwarmMemberRole(name, explicitRole)
    return if (role == SwarmMemberRole.COORDINATOR) SwarmMemberRole.WORKER else role
}

/**
 * Extracts `@mention` targets from post body text, ignoring fenced code blocks, inline code,
 * email addresses, and `@scope/pkg` paths. Returns lowercased unique targets in order of appearance.
 */
fun parseSwarmMentions(text: String): List<String> {
    if (!text.contains('@')) return emptyList()
    val cleaned = stripMarkdownCode(text)
    val seen = LinkedHashSet<String>()
    for (match in MENTION_RE.findAll(cleaned)) {
        seen.add(match.groupValues[1].lowercase(Locale.ROOT))
    }
    return seen.toList()
}

/**
 * Extracts positive `#seq` post references from post body text, ignoring code blocks, URL anchors,
 * HTML entities, `@#channel` mentions, and hex color literals.
 */
fun parseSwarmRefs(text: String): List<Int> {
    if (!text.contains('#')) return emptyList()
    val cleaned = stripMarkdownCode(text)
    val seen = LinkedHashSet<Int>()
    for (match in REF_RE.findAll(cleaned)) {
        val seq = match.groupValues[1].toIntOrNull() ?: continue
        if (seq > 0) seen.add(seq)
    }
    return seen.toList()
}

/**
 * Infers semantic post kind (`brief`, `done`, `stall`, `normal`): explicit `brief`/`done`/`stall`
 * takes precedence; otherwise scans non-code text for `[done]` and `[stall]` markers.
 */
fun inferSwarmPostKind(text: String, explicitKind: String? = null): SwarmPostKind {
    when (explicitKind?.trim()?.lowercase(Locale.ROOT)) {
        "brief" -> return SwarmPostKind.BRIEF
        "done" -> return SwarmPostKind.DONE
        "stall" -> return SwarmPostKind.STALL
    }
    val cleaned = stripMarkdownCode(text)
    val doneMatch = DONE_TAG_RE.find(cleaned)
    val stallMatch = STALL_TAG_RE.find(cleaned)
    if (doneMatch != null && stallMatch != null) {
        return if (doneMatch.range.first <= stallMatch.range.first) SwarmPostKind.DONE else SwarmPostKind.STALL
    }
    if (doneMatch != null) return SwarmPostKind.DONE
    if (stallMatch != null) return SwarmPostKind.STALL
    return SwarmPostKind.NORMAL
}

/**
 * Assigns each member a deterministic color key keyed by lowercased member name:
 * coordinator is fixed blue; other members cycle purple -> green -> cyan -> pink in join order.
 */
fun assignSwarmMemberColors(members: List<SwarmMember>): Map<String, SwarmMemberColorKey> =
    assignSwarmMemberColorsFromPairs(members.map { it.name to it.role })

/** Overload accepting `(name, role)` pairs for lightweight session-list derivation. */
fun assignSwarmMemberColorsFromPairs(members: List<Pair<String, SwarmMemberRole>>): Map<String, SwarmMemberColorKey> {
    val colors = LinkedHashMap<String, SwarmMemberColorKey>()
    var workerIndex = 0
    for ((name, role) in members) {
        val key = name.trim().lowercase(Locale.ROOT)
        if (key.isEmpty() || colors.containsKey(key)) continue
        if (role == SwarmMemberRole.COORDINATOR) {
            colors[key] = SwarmMemberColorKey.BLUE
        } else {
            colors[key] = SWARM_WORKER_COLOR_KEYS[workerIndex % SWARM_WORKER_COLOR_KEYS.size]
            workerIndex++
        }
    }
    return colors
}

/** Looks up a member's color key from an assignment map, falling back to purple. */
fun swarmMemberColorOf(
    colors: Map<String, SwarmMemberColorKey>,
    name: String,
): SwarmMemberColorKey = colors[name.trim().lowercase(Locale.ROOT)] ?: SwarmMemberColorKey.PURPLE

/** First letter or digit of a member name (ignoring leading `@`), uppercased. */
fun swarmMemberInitial(name: String): String {
    val cleaned = name.trim().trimStart('@')
    if (cleaned.isEmpty()) return "?"
    var i = 0
    var firstCp: Int? = null
    while (i < cleaned.length) {
        val cp = cleaned.codePointAt(i)
        if (firstCp == null) firstCp = cp
        if (Character.isLetterOrDigit(cp)) {
            return String(Character.toChars(cp)).uppercase(Locale.ROOT)
        }
        i += Character.charCount(cp)
    }
    return firstCp?.let { String(Character.toChars(it)).uppercase(Locale.ROOT) } ?: "?"
}

/**
 * Parses a Swarm timestamp (ISO-8601, `YYYY-MM-DD HH:MM[:SS]`, or local `HH:MM[:SS]`) into epoch ms.
 * Returns null when the input cannot be parsed.
 */
fun parseSwarmTimestamp(
    raw: String?,
    referenceMs: Long,
    zoneId: ZoneId = ZoneId.systemDefault(),
): Long? {
    val trimmed = raw?.trim()?.takeIf { it.isNotEmpty() } ?: return null

    val shortMatch = SHORT_TIME_RE.matchEntire(trimmed)
    if (shortMatch != null) {
        val hh = shortMatch.groupValues[1].toIntOrNull() ?: return null
        val mm = shortMatch.groupValues[2].toIntOrNull() ?: return null
        val ss = shortMatch.groupValues[3].takeIf { it.isNotEmpty() }?.toIntOrNull() ?: 0
        if (hh > 23 || mm > 59 || ss > 59) return null
        val refDate = Instant.ofEpochMilli(referenceMs).atZone(zoneId).toLocalDate()
        val candidate = refDate.atTime(hh, mm, ss).atZone(zoneId).toInstant().toEpochMilli()
        return if (candidate - referenceMs > 12L * 60L * MINUTE_MS) {
            candidate - 24L * 60L * MINUTE_MS
        } else {
            candidate
        }
    }

    val isoCandidate = if (SQL_DATE_TIME_RE.containsMatchIn(trimmed)) {
        trimmed.replaceFirst(' ', 'T')
    } else {
        trimmed
    }

    runCatching { Instant.parse(isoCandidate).toEpochMilli() }.getOrNull()?.let { return it }
    runCatching { OffsetDateTime.parse(isoCandidate).toInstant().toEpochMilli() }.getOrNull()?.let { return it }
    runCatching { ZonedDateTime.parse(isoCandidate).toInstant().toEpochMilli() }.getOrNull()?.let { return it }
    runCatching { LocalDateTime.parse(isoCandidate).atZone(zoneId).toInstant().toEpochMilli() }.getOrNull()?.let { return it }
    return null
}

private fun cleanMarkdownLine(rawLine: String): String {
    var line = rawLine.trim()
    if (line.isEmpty()) return ""
    if (FENCE_LINE_RE.containsMatchIn(line)) return ""
    line = BLOCKQUOTE_PREFIX_RE.replace(line, "")
    line = HEADING_PREFIX_RE.replace(line, "")
    line = LIST_PREFIX_RE.replace(line, "")
    line = STATUS_TAG_RE.replace(line, " ")
    line = MD_IMAGE_RE.replace(line, "$1")
    line = MD_LINK_RE.replace(line, "$1")
    line = INLINE_CODE_RE.replace(line, "$1")
    line = STRONG_EM_RE.replace(line, "$2")
    line = SINGLE_EM_RE.replace(line, "$2")
    line = WHITESPACE_RE.replace(line, " ").trim()
    line = LEADING_PUNCT_RE.replace(line, "").trim()
    return line
}

/**
 * Extracts a block's title from a post or summary: the first non-empty line stripped of Markdown
 * syntax and `[done]` / `[stall]` tags.
 */
fun stripSwarmPostTitle(text: String): String {
    val lines = text.replace("\r\n", "\n").replace("\r", "\n").split("\n")
    for (raw in lines) {
        val cleaned = cleanMarkdownLine(raw)
        if (cleaned.isNotEmpty()) return cleaned
    }
    return ""
}

private fun extractSwarmPostSummary(text: String): List<String> {
    val lines = text.replace("\r\n", "\n").replace("\r", "\n").split("\n")
    var skippedTitle = false
    val out = mutableListOf<String>()
    for (raw in lines) {
        val cleaned = cleanMarkdownLine(raw)
        if (cleaned.isEmpty()) continue
        if (!skippedTitle) {
            skippedTitle = true
            continue
        }
        out.add(cleaned)
        if (out.size >= MAX_TOOLTIP_SUMMARY_LINES) break
    }
    return out
}

private data class TimedPost(
    val post: SwarmPost,
    val agentKey: String,
    val ts: Long,
    val semanticKind: SwarmPostKind,
    val mentions: List<String>,
    val refs: List<Int>,
)

private fun postTargetsMember(
    tp: TimedPost,
    memberKey: String,
    postBySeq: Map<Int, SwarmPost>,
): Boolean {
    if (tp.agentKey == memberKey) return false
    for (mention in tp.mentions) {
        val target = mention.trim().lowercase(Locale.ROOT)
        if (target == memberKey || target == "all") return true
    }
    for (seq in tp.refs) {
        val refPost = postBySeq[seq]
        if (refPost != null && refPost.from.trim().lowercase(Locale.ROOT) == memberKey) return true
    }
    return false
}

/**
 * Counts active working members and pending approval ("needs you") members with the exact same
 * semantics used by the lanes header and the session header chip.
 * Members currently blocked on a pending approval count under `needsYouCount`, not `workingCount`.
 * A member's `state == WAITING` (idle on the board) never counts as `needsYouCount`.
 */
fun countSwarmActivity(
    snapshot: SwarmSnapshot?,
    pendingApprovals: List<SwarmPendingApproval>,
    badge: SwarmBadgeSummary? = null,
): SwarmActivityCount {
    if (snapshot == null) {
        val needsYouCount = maxOf(pendingApprovals.size, badge?.waitingApprovalCount ?: 0)
        val rawActive = badge?.active ?: 0
        return SwarmActivityCount(
            workingCount = maxOf(0, rawActive - needsYouCount),
            needsYouCount = needsYouCount,
        )
    }

    val approvalMembers = LinkedHashSet<String>()
    for (approval in pendingApprovals) {
        val key = approval.memberName.trim().lowercase(Locale.ROOT)
        if (key.isNotEmpty()) approvalMembers.add(key)
    }

    var workingCount = 0
    var matchedApprovals = 0
    for (member in snapshot.members) {
        val key = member.name.trim().lowercase(Locale.ROOT)
        if (key in approvalMembers) {
            matchedApprovals++
            continue
        }
        if (member.state == SwarmMemberState.WORKING) {
            workingCount++
        }
    }
    val unmatchedApprovals = maxOf(0, approvalMembers.size - matchedApprovals)
    return SwarmActivityCount(
        workingCount = workingCount,
        needsYouCount = matchedApprovals + unmatchedApprovals,
    )
}

/**
 * Computes the lanes time window span:
 * - Compact / side panel (`wide = false`): fixed 12 minutes;
 * - Wide / tablet / landscape (`wide = true`): covers runtime from `startedAt` to `now`,
 *   rounded up to whole minutes and clamped to 10 minutes .. 2 hours.
 */
fun computeSwarmTimelineSpan(
    startedAt: Long,
    now: Long,
    wide: Boolean,
): Long {
    if (!wide) return SWARM_PANEL_SPAN_MS
    val runtime = maxOf(0L, now - startedAt)
    val rounded = if (runtime == 0L) 0L else ((runtime + MINUTE_MS - 1L) / MINUTE_MS) * MINUTE_MS
    return rounded.coerceIn(SWARM_MAX_MIN_SPAN_MS, SWARM_MAX_MAX_SPAN_MS)
}

fun computeSwarmTimelineSpan(lanes: SwarmLanesResult, wide: Boolean): Long =
    computeSwarmTimelineSpan(startedAt = lanes.startedAt, now = lanes.now, wide = wide)

private class InternalLaneTask(
    val id: String,
    val agentId: String,
    val agentKey: String,
    val title: String,
    val status: SwarmLaneTaskStatus,
    val start: Long,
    var end: Long? = null,
    var handoffTo: List<String> = emptyList(),
    val ask: String? = null,
    val summary: List<String> = emptyList(),
    val postSeq: Int? = null,
    val approval: SwarmPendingApproval? = null,
    var endPost: TimedPost? = null,
)

/**
 * Derives the Swarm member lanes timeline (agents, work blocks, handoff curves, and counts)
 * purely from [SwarmSnapshot], per-member pending approval requests, and [now].
 */
fun deriveSwarmLanes(
    snapshot: SwarmSnapshot,
    pendingApprovals: List<SwarmPendingApproval>,
    now: Long,
    memberTurnStartedAt: Map<String, Long> = emptyMap(),
    zoneId: ZoneId = ZoneId.systemDefault(),
): SwarmLanesResult {
    val sortedPosts = snapshot.posts.sortedBy { it.seq }
    val postBySeq = sortedPosts.associateBy { it.seq }
    val createdAtMs: Long? = snapshot.createdAtIso?.let { parseSwarmTimestamp(it, now, zoneId) }
        ?: snapshot.createdAt?.takeIf { it.isFinite() && it > 0.0 }?.toLong()

    val timedPosts = ArrayList<TimedPost>(sortedPosts.size)
    var prevParsedTs: Long? = createdAtMs
    for (post in sortedPosts) {
        val parsed = post.time?.let { parseSwarmTimestamp(it, now, zoneId) }
            ?: post.at.takeIf { it.isFinite() && it > 0.0 }?.toLong()
        val ts = parsed ?: prevParsedTs ?: (now - UNPROMPTED_FALLBACK_MS)
        prevParsedTs = ts
        timedPosts.add(
            TimedPost(
                post = post,
                agentKey = post.from.trim().lowercase(Locale.ROOT),
                ts = ts,
                semanticKind = post.semanticKind,
                mentions = post.resolvedMentions,
                refs = post.resolvedRefs,
            ),
        )
    }

    val approvalsByMember = LinkedHashMap<String, MutableList<SwarmPendingApproval>>()
    for (approval in pendingApprovals) {
        val key = approval.memberName.trim().lowercase(Locale.ROOT)
        if (key.isEmpty()) continue
        approvalsByMember.getOrPut(key) { mutableListOf() }.add(approval)
    }
    for (list in approvalsByMember.values) {
        list.sortBy { it.requestedAt }
    }

    val speakers = timedPosts.mapTo(HashSet()) { it.agentKey }
    val visibleMembers = mutableListOf<SwarmMember>()
    val seenKeys = HashSet<String>()
    for (member in snapshot.members) {
        val key = member.name.trim().lowercase(Locale.ROOT)
        if (key.isEmpty() || key in seenKeys) continue
        if (member.state == SwarmMemberState.KILLED && key !in speakers && key !in approvalsByMember) {
            continue
        }
        seenKeys.add(key)
        visibleMembers.add(member)
    }
    // Ensure any member with a pending approval who is not yet in snapshot.members still gets a lane.
    for ((key, list) in approvalsByMember) {
        if (key in seenKeys) continue
        seenKeys.add(key)
        val first = list.first()
        visibleMembers.add(
            SwarmMember(
                name = first.memberName,
                role = inferSwarmMemberRole(first.memberName),
                state = SwarmMemberState.WORKING,
                sessionId = first.sessionId,
                workspace = SwarmWorkspaceMode.INHERIT,
                channels = listOf(DEFAULT_SWARM_CHANNEL),
            ),
        )
    }

    val colorMap = assignSwarmMemberColors(visibleMembers)
    val agents = visibleMembers.map { member ->
        SwarmLaneAgent(
            id = member.name,
            name = member.name,
            role = member.role,
            model = member.model?.takeIf { it.isNotBlank() },
            colorKey = swarmMemberColorOf(colorMap, member.name),
        )
    }
    val canonicalNameByKey = agents.associate { it.id.lowercase(Locale.ROOT) to it.id }

    val tasks = mutableListOf<InternalLaneTask>()
    var workingCount = 0
    var needsYouCount = 0

    for (member in visibleMembers) {
        val memberKey = member.name.trim().lowercase(Locale.ROOT)
        val ownPosts = timedPosts.filter { it.agentKey == memberKey }
        val turnStartedAt = memberTurnStartedAt[memberKey]

        var prevOwnSeq = 0
        var prevOwnTs: Long? = null
        var lastBlockEnd: Long? = null
        var openStall: Pair<TimedPost, InternalLaneTask>? = null

        fun findTrigger(afterSeq: Int, beforeSeq: Int?): TimedPost? {
            for (tp in timedPosts) {
                if (tp.post.seq <= afterSeq) continue
                if (beforeSeq != null && tp.post.seq >= beforeSeq) break
                if (postTargetsMember(tp, memberKey, postBySeq)) return tp
            }
            return null
        }

        for (tp in ownPosts) {
            val post = tp.post
            val ts = tp.ts
            val stall = openStall
            if (stall != null) {
                val (stallTp, stallTask) = stall
                val interveningTrigger = findTrigger(stallTp.post.seq, post.seq)
                if (
                    tp.semanticKind != SwarmPostKind.STALL &&
                    interveningTrigger != null &&
                    interveningTrigger.ts > stallTp.ts &&
                    interveningTrigger.ts < ts
                ) {
                    stallTask.end = interveningTrigger.ts
                    lastBlockEnd = interveningTrigger.ts
                    openStall = null
                } else {
                    val stallEnd = maxOf(stallTask.start, ts)
                    stallTask.end = stallEnd
                    lastBlockEnd = stallEnd
                    if (tp.semanticKind != SwarmPostKind.STALL) {
                        stallTask.endPost = tp
                        openStall = null
                        prevOwnSeq = post.seq
                        prevOwnTs = ts
                        continue
                    }
                    openStall = null
                }
            }

            if (tp.semanticKind == SwarmPostKind.STALL) {
                val start = lastBlockEnd?.let { maxOf(it, ts) } ?: ts
                val stallTask = InternalLaneTask(
                    id = "stall-${post.seq}",
                    agentId = member.name,
                    agentKey = memberKey,
                    title = stripSwarmPostTitle(post.text).ifEmpty { member.name },
                    status = SwarmLaneTaskStatus.FAILED,
                    start = start,
                    summary = extractSwarmPostSummary(post.text),
                    postSeq = post.seq,
                )
                tasks.add(stallTask)
                openStall = tp to stallTask
                prevOwnSeq = post.seq
                prevOwnTs = ts
                continue
            }

            val trigger = findTrigger(prevOwnSeq, post.seq)
            val rawStart = when {
                trigger != null -> trigger.ts
                prevOwnTs != null -> maxOf(prevOwnTs, ts - UNPROMPTED_FALLBACK_MS)
                else -> ts - UNPROMPTED_FALLBACK_MS
            }
            var start = lastBlockEnd?.let { maxOf(it, rawStart) } ?: rawStart
            if (start > ts) start = ts
            val end = maxOf(start, ts)

            tasks.add(
                InternalLaneTask(
                    id = "p-${post.seq}",
                    agentId = member.name,
                    agentKey = memberKey,
                    title = stripSwarmPostTitle(post.text).ifEmpty { member.name },
                    status = SwarmLaneTaskStatus.DONE,
                    start = start,
                    end = end,
                    summary = extractSwarmPostSummary(post.text),
                    postSeq = post.seq,
                    endPost = tp,
                ),
            )

            lastBlockEnd = end
            prevOwnSeq = post.seq
            prevOwnTs = ts
        }

        val activeApproval = approvalsByMember[memberKey]?.firstOrNull()
        if (activeApproval != null) {
            val requestedAt = if (activeApproval.requestedAt > 0L) {
                activeApproval.requestedAt
            } else {
                now - UNPROMPTED_FALLBACK_MS
            }
            val stall = openStall
            if (stall != null) {
                val stallEnd = maxOf(stall.second.start, minOf(now, requestedAt))
                stall.second.end = stallEnd
                lastBlockEnd = stallEnd
            }
            val rawStart = lastBlockEnd?.let { maxOf(it, requestedAt) } ?: requestedAt
            val start = minOf(now, rawStart)
            tasks.add(
                InternalLaneTask(
                    id = "ask-${activeApproval.sessionId}-${activeApproval.entryId}",
                    agentId = member.name,
                    agentKey = memberKey,
                    title = activeApproval.title.ifBlank { member.name },
                    status = SwarmLaneTaskStatus.WAITING,
                    start = start,
                    ask = activeApproval.ask?.takeIf { it.isNotBlank() },
                    approval = activeApproval,
                ),
            )
            needsYouCount++
        } else if (member.state == SwarmMemberState.WORKING) {
            val trigger = findTrigger(prevOwnSeq, null)
            val stall = openStall
            if (stall != null) {
                val resumeAt = when {
                    trigger != null -> maxOf(stall.second.start, trigger.ts)
                    turnStartedAt != null && turnStartedAt > stall.second.start -> minOf(now, turnStartedAt)
                    else -> stall.second.start
                }
                stall.second.end = resumeAt
                lastBlockEnd = resumeAt
            }
            val rawStart = when {
                trigger != null -> trigger.ts
                prevOwnTs != null -> if (turnStartedAt != null && turnStartedAt > prevOwnTs) turnStartedAt else prevOwnTs
                else -> turnStartedAt ?: createdAtMs ?: (now - UNPROMPTED_FALLBACK_MS)
            }
            val start = minOf(now, lastBlockEnd?.let { maxOf(it, rawStart) } ?: rawStart)
            val cleanedSummary = member.effectiveSummary?.let { stripSwarmPostTitle(it) }.orEmpty()
            tasks.add(
                InternalLaneTask(
                    id = "run-${member.name}",
                    agentId = member.name,
                    agentKey = memberKey,
                    title = cleanedSummary.ifEmpty { member.name },
                    status = SwarmLaneTaskStatus.RUNNING,
                    start = start,
                ),
            )
            workingCount++
        }
    }

    // Group tasks per agent sorted by start time for handoff curve resolution.
    val tasksByAgent = LinkedHashMap<String, MutableList<InternalLaneTask>>()
    for (task in tasks) {
        tasksByAgent.getOrPut(task.agentKey) { mutableListOf() }.add(task)
    }
    for (list in tasksByAgent.values) {
        list.sortWith(compareBy<InternalLaneTask> { it.start }.thenBy { it.postSeq ?: Int.MAX_VALUE })
    }

    // Handoff curves: a completed block whose ending post @-mentions or #seq-references another
    // member connects to that member's next block.
    for (task in tasks) {
        if (task.status != SwarmLaneTaskStatus.DONE) continue
        val endPost = task.endPost ?: continue
        val targetKeys = mutableListOf<String>()
        val seenTargets = HashSet<String>()

        fun addTarget(rawKey: String) {
            val key = rawKey.trim().lowercase(Locale.ROOT)
            if (key.isEmpty() || key == task.agentKey || key in seenTargets) return
            if (key !in canonicalNameByKey) return
            seenTargets.add(key)
            targetKeys.add(key)
        }

        for (mention in endPost.mentions) {
            val normalized = mention.trim().lowercase(Locale.ROOT)
            if (normalized == "all") {
                for (key in canonicalNameByKey.keys) addTarget(key)
            } else if (!normalized.startsWith("#")) {
                addTarget(normalized)
            }
        }
        for (refSeq in endPost.refs) {
            val refPost = postBySeq[refSeq]
            if (refPost != null) addTarget(refPost.from)
        }

        val handoffIds = mutableListOf<String>()
        for (targetKey in targetKeys) {
            val candidateTasks = tasksByAgent[targetKey] ?: continue
            val next = candidateTasks.firstOrNull { candidate ->
                if (candidate.postSeq != null && candidate.postSeq <= endPost.post.seq) return@firstOrNull false
                candidate.start >= endPost.ts - HANDOFF_CLOCK_SLACK_MS
            }
            if (next != null && next.id !in handoffIds) {
                handoffIds.add(next.id)
            }
        }
        if (handoffIds.isNotEmpty()) {
            task.handoffTo = handoffIds
        }
    }

    var startedAt = createdAtMs ?: Long.MAX_VALUE
    var latestActivityAt = createdAtMs ?: 0L
    for (tp in timedPosts) {
        if (tp.ts < startedAt) startedAt = tp.ts
        if (tp.ts > latestActivityAt) latestActivityAt = tp.ts
    }
    for (task in tasks) {
        if (task.start < startedAt) startedAt = task.start
        val endTs = task.end ?: now
        if (endTs > latestActivityAt) latestActivityAt = endTs
    }
    if (startedAt == Long.MAX_VALUE) {
        startedAt = now - SWARM_PANEL_SPAN_MS
    }
    if (latestActivityAt <= 0L) {
        latestActivityAt = now
    }

    val publicTasks = tasks.map { internal ->
        SwarmLaneTask(
            id = internal.id,
            agentId = internal.agentId,
            title = internal.title,
            status = internal.status,
            start = internal.start,
            end = internal.end,
            handoffTo = internal.handoffTo,
            ask = internal.ask,
            summary = internal.summary,
            postSeq = internal.postSeq,
            approval = internal.approval,
        )
    }

    return SwarmLanesResult(
        agents = agents,
        tasks = publicTasks,
        workingCount = workingCount,
        needsYouCount = needsYouCount,
        startedAt = startedAt,
        latestActivityAt = latestActivityAt,
        now = now,
    )
}

private fun formatBoardClock(
    rawTime: String?,
    atEpochMs: Double,
    zoneId: ZoneId,
): String? {
    val trimmed = rawTime?.trim().orEmpty()
    if (trimmed.isNotEmpty()) {
        val shortMatch = SHORT_TIME_RE.matchEntire(trimmed)
        if (shortMatch != null) {
            return trimmed.take(5)
        }
        val parsed = parseSwarmTimestamp(trimmed, System.currentTimeMillis(), zoneId)
        return if (parsed != null) {
            Instant.ofEpochMilli(parsed).atZone(zoneId).format(CLOCK_FMT)
        } else {
            trimmed
        }
    }
    if (atEpochMs.isFinite() && atEpochMs > 0.0) {
        return Instant.ofEpochMilli(atEpochMs.toLong()).atZone(zoneId).format(CLOCK_FMT)
    }
    return null
}

/**
 * Derives shared board messages from [SwarmSnapshot.posts].
 * A question addressed to `you` carries [SwarmBoardMessageKind.QUESTION] (showing the amber
 * "Needs you" badge) ONLY while the sender has an unanswered pending approval request; once
 * settled, it becomes a regular [SwarmBoardMessageKind.ASK] message.
 */
fun deriveSwarmBoardMessages(
    snapshot: SwarmSnapshot,
    pendingApprovals: List<SwarmPendingApproval>,
    zoneId: ZoneId = ZoneId.systemDefault(),
): List<SwarmBoardMessage> {
    val sortedPosts = snapshot.posts.sortedBy { it.seq }
    val postBySeq = sortedPosts.associateBy { it.seq }
    val canonicalByKey = snapshot.members.associate { it.name.trim().lowercase(Locale.ROOT) to it.name }
    val coordinatorName = snapshot.members.firstOrNull { it.role == SwarmMemberRole.COORDINATOR }?.name
    val pendingMembers = pendingApprovals
        .map { it.memberName.trim().lowercase(Locale.ROOT) }
        .filter { it.isNotEmpty() }
        .toSet()

    fun resolveName(raw: String): String {
        val key = raw.trim().lowercase(Locale.ROOT)
        if (key == "you" || key == "user") return "you"
        if (key == "all") return "all"
        return canonicalByKey[key] ?: raw.trim()
    }

    return sortedPosts.map { post ->
        val from = resolveName(post.from)
        val fromKey = from.lowercase(Locale.ROOT)

        val recipients = mutableListOf<String>()
        var broadcast = false
        for (mention in post.resolvedMentions) {
            val mKey = mention.trim().lowercase(Locale.ROOT)
            if (mKey.isEmpty() || mKey.startsWith("#")) continue
            if (mKey == "all") {
                broadcast = true
                break
            }
            val resolved = resolveName(mention)
            if (resolved.lowercase(Locale.ROOT) == fromKey) continue
            if (resolved !in recipients) recipients.add(resolved)
        }

        val firstValidRef = post.resolvedRefs.firstOrNull { it in postBySeq }
        val refAuthor = firstValidRef?.let { resolveName(postBySeq.getValue(it).from) }

        val to: List<String> = when {
            broadcast -> listOf("all")
            recipients.isNotEmpty() -> recipients
            refAuthor != null && refAuthor.lowercase(Locale.ROOT) != fromKey -> listOf(refAuthor)
            coordinatorName != null && fromKey != coordinatorName.lowercase(Locale.ROOT) && fromKey != "you" ->
                listOf(coordinatorName)
            else -> listOf("all")
        }

        val addressedToYou = "you" in to
        val semanticKind = post.semanticKind
        val kind = when {
            addressedToYou -> if (fromKey in pendingMembers) SwarmBoardMessageKind.QUESTION else SwarmBoardMessageKind.ASK
            semanticKind == SwarmPostKind.BRIEF -> SwarmBoardMessageKind.HANDOFF
            semanticKind == SwarmPostKind.DONE -> SwarmBoardMessageKind.SHARE
            semanticKind == SwarmPostKind.STALL -> SwarmBoardMessageKind.ASK
            firstValidRef != null -> SwarmBoardMessageKind.REPLY
            post.text.trim().endsWith("?") -> SwarmBoardMessageKind.ASK
            else -> SwarmBoardMessageKind.REPLY
        }

        SwarmBoardMessage(
            id = post.seq.toString(),
            seq = post.seq,
            channel = post.effectiveChannel,
            from = from,
            to = to,
            kind = kind,
            text = post.text,
            at = formatBoardClock(post.time, post.at, zoneId),
            replyTo = firstValidRef?.toString(),
        )
    }
}

/** Resolves a Swarm member's Kettu session ID by direct id, ACP conversation id, or title fallback. */
fun resolveSwarmMemberSessionId(
    member: SwarmMember,
    coordinatorSessionId: String,
    sessionsById: Map<String, SessionSummary>,
): String? {
    if (member.role == SwarmMemberRole.COORDINATOR) return coordinatorSessionId
    if (!member.sessionId.isNullOrEmpty() && member.sessionId in sessionsById) return member.sessionId
    if (member.conversationId.isNotEmpty()) {
        for (summary in sessionsById.values) {
            if (summary.acpSessionId == member.conversationId) return summary.id
        }
    }
    val normalizedName = member.name.trim().lowercase(Locale.ROOT)
    for (summary in sessionsById.values) {
        if (summary.origin != SessionOrigin.SUBAGENT) continue
        if (summary.parentId != coordinatorSessionId) continue
        val title = summary.title?.trim()?.lowercase(Locale.ROOT) ?: continue
        if (title == normalizedName || title == "@$normalizedName") {
            return summary.id
        }
    }
    return null
}

/**
 * Derives the ordered list of Swarm member rows for a Coordinator session row using the live
 * [SwarmSnapshot] when loaded, falling back to the Coordinator's [subagents] summaries before
 * the thread is opened. Colors match the lanes and message board identically.
 */
fun deriveSwarmSidebarMembers(
    hasSwarm: Boolean,
    snapshot: SwarmSnapshot?,
    subagents: List<SessionSummary>,
): List<SwarmSidebarMember> {
    if (!hasSwarm) return emptyList()

    val bySessionId = HashMap<String, SessionSummary>(subagents.size)
    val byConversationId = HashMap<String, SessionSummary>(subagents.size)
    val byNormalizedName = HashMap<String, SessionSummary>(subagents.size)
    for (sub in subagents) {
        bySessionId[sub.id] = sub
        sub.acpSessionId?.takeIf { it.isNotEmpty() }?.let { byConversationId[it] = sub }
        val norm = sub.title?.trim()?.trimStart('@')?.lowercase(Locale.ROOT).orEmpty()
        if (norm.isNotEmpty() && norm !in byNormalizedName) {
            byNormalizedName[norm] = sub
        }
    }

    fun SessionSummary.isSubagentRunning(): Boolean =
        status.isRunning || status == SessionStatus.STARTING

    if (snapshot != null) {
        val liveMembers = snapshot.members.filter { it.state != SwarmMemberState.KILLED }
        val colors = assignSwarmMemberColors(liveMembers)
        val out = mutableListOf<SwarmSidebarMember>()
        for (member in liveMembers) {
            if (member.role == SwarmMemberRole.COORDINATOR) continue
            val matched = member.sessionId?.let { bySessionId[it] }
                ?: member.conversationId.takeIf { it.isNotEmpty() }?.let { byConversationId[it] }
                ?: byNormalizedName[member.name.trim().trimStart('@').lowercase(Locale.ROOT)]
            val needsYou = (matched?.permissionCount ?: 0) > 0 || matched?.attention == SessionAttention.PERMISSION
            val working = !needsYou && (member.state == SwarmMemberState.WORKING || (matched?.isSubagentRunning() == true))
            out.add(
                SwarmSidebarMember(
                    name = member.name,
                    colorKey = swarmMemberColorOf(colors, member.name),
                    sessionId = matched?.id ?: member.sessionId,
                    summary = matched,
                    working = working,
                    needsYou = needsYou,
                ),
            )
        }
        return out
    }

    val prefixed = subagents.filter { it.title?.trim()?.startsWith("@") == true }
    val candidates = if (prefixed.isNotEmpty()) prefixed else subagents
    if (candidates.isEmpty()) return emptyList()

    val names = candidates.map { sub -> sub.title?.trim()?.trimStart('@')?.takeIf { it.isNotEmpty() } ?: sub.id }
    val colors = assignSwarmMemberColorsFromPairs(
        listOf("coordinator" to SwarmMemberRole.COORDINATOR) + names.map { it to SwarmMemberRole.WORKER },
    )
    return candidates.mapIndexed { index, sub ->
        val name = names[index]
        val needsYou = sub.permissionCount > 0 || sub.attention == SessionAttention.PERMISSION
        SwarmSidebarMember(
            name = name,
            colorKey = swarmMemberColorOf(colors, name),
            sessionId = sub.id,
            summary = sub,
            working = !needsYou && sub.isSubagentRunning(),
            needsYou = needsYou,
        )
    }
}
