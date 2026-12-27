package sh.kettu.kit.model

// References in a reply to a Kettu session or a Bot's work request: `kettu://session/<id>` and
// `kettu://request/<id>`, with the computer's id before the id for one on another computer
// (`kettu://session/<host>/<id>`), or the bare id as inline code. Mirrors desktop's
// `src/shared/thread-refs.ts`. The text comes from an agent, so a reference only ever names a
// record this device already lists: nothing here asks a host.

private val THREAD_REF_LINK_REGEX =
    Regex("""kettu://(session|request)/(?:([A-Za-z0-9_-]{1,128})/)?([A-Za-z0-9_-]{1,200})""")
private val REQUEST_ID_REGEX = Regex("""req-[0-9a-f]{12}""")
private val SESSION_UUID_REGEX =
    Regex("""[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}""")

/** What a reference names, before it is looked up. */
data class ThreadRefTarget(
    val kind: Kind,
    val id: String,
    /** The computer the reference names; null when it names none. */
    val hostId: String? = null,
) {
    enum class Kind { SESSION, REQUEST }
}

/** The session or request a `kettu://` link names, else null. */
fun parseThreadRefLink(href: String): ThreadRefTarget? {
    val match = THREAD_REF_LINK_REGEX.matchEntire(href) ?: return null
    val id = match.groupValues[3]
    val kind = if (match.groupValues[1] == "request") ThreadRefTarget.Kind.REQUEST else ThreadRefTarget.Kind.SESSION
    if (kind == ThreadRefTarget.Kind.REQUEST && !REQUEST_ID_REGEX.matches(id)) return null
    return ThreadRefTarget(kind = kind, id = id, hostId = match.groupValues[2].ifEmpty { null })
}

/** What inline code names when it is exactly a request id or a full UUID, else null. */
fun parseInlineThreadRef(code: String): ThreadRefTarget? {
    val id = code.trim()
    return when {
        REQUEST_ID_REGEX.matches(id) -> ThreadRefTarget(ThreadRefTarget.Kind.REQUEST, id)
        SESSION_UUID_REGEX.matches(id) -> ThreadRefTarget(ThreadRefTarget.Kind.SESSION, id.lowercase())
        else -> null
    }
}

/** Whether a link's text says nothing of its own, so the reference shows the live title. */
fun isBareThreadRefLabel(label: String, target: ThreadRefTarget): Boolean {
    val text = label.trim().removeSurrounding("`").trim()
    return text.isEmpty() ||
        text == target.id ||
        parseInlineThreadRef(text) != null ||
        parseThreadRefLink(text) != null
}

/** One computer's listed sessions and Bot requests, indexed on first use. */
class ThreadRefHost(
    val hostId: String,
    val sessions: List<SessionSummary>,
    val requests: List<BotRequest>,
) {
    private val sessionsById by lazy(LazyThreadSafetyMode.NONE) { sessions.associateBy { it.id } }
    private val requestsById by lazy(LazyThreadSafetyMode.NONE) { requests.associateBy { it.id } }
    private val requestsBySession by lazy(LazyThreadSafetyMode.NONE) {
        requests.filter { it.sessionId != null }
            .groupBy { it.sessionId!! }
            .mapValues { (_, own) -> own.maxWith(compareBy({ workRank(it) }, { it.updatedAt })) }
    }

    fun session(id: String): SessionSummary? = sessionsById[id]
    fun request(id: String): BotRequest? = requestsById[id]

    /** The request a work session belongs to, the live attempt before the ones it replaced. */
    fun requestOfSession(sessionId: String): BotRequest? = requestsBySession[sessionId]

    private fun workRank(request: BotRequest): Int {
        if (request.archivedAt != null) return 0
        if (request.supersededBy != null) return 1
        val awaitsApproval = request.status == BotRequestStatus.WaitingUser ||
            (request.status == BotRequestStatus.ApprovalTimeout && !request.escalatedEntryId.isNullOrEmpty())
        return when {
            awaitsApproval -> 4
            !request.status.isTerminal -> 3
            else -> 2
        }
    }
}

/** The records a reference names. At least one of [session] and [request] is set. */
data class ThreadRefRecord(
    /** The computer the session runs on, or the request's work will. */
    val hostId: String,
    val session: SessionSummary?,
    val request: BotRequest?,
    /** The computer that keeps [request] and its Bot. */
    val requestHostId: String?,
)

/**
 * The records [target] names among those [hosts] list, or null. The thread's own computer is
 * looked at first. A session off the list, as an archived one can be, is still known by the
 * request it worked on.
 */
fun findThreadRef(
    target: ThreadRefTarget,
    hosts: List<ThreadRefHost>,
    threadHostId: String,
): ThreadRefRecord? {
    val ordered = hosts.sortedByDescending { it.hostId == threadHostId }
    val expected = target.hostId

    fun ofRequest(owner: ThreadRefHost, request: BotRequest): ThreadRefRecord? {
        val runsOn = request.targetHostId?.takeIf { it.isNotBlank() } ?: owner.hostId
        if (expected != null && expected != owner.hostId && expected != runsOn) return null
        val session = request.sessionId?.let { id -> hosts.firstOrNull { it.hostId == runsOn }?.session(id) }
        return ThreadRefRecord(runsOn, session, request, owner.hostId)
    }

    if (target.kind == ThreadRefTarget.Kind.REQUEST) {
        return ordered.firstNotNullOfOrNull { host -> host.request(target.id)?.let { ofRequest(host, it) } }
    }
    for (host in ordered) {
        if (expected != null && expected != host.hostId) continue
        host.session(target.id)?.let { return ThreadRefRecord(host.hostId, it, null, null) }
    }
    return ordered.firstNotNullOfOrNull { host ->
        host.requestOfSession(target.id)?.let { ofRequest(host, it) }
    }
}

/** The mark before a reference's title; each has a shape of its own beside its color. */
enum class ThreadRefMark { WAITING, QUEUED, RUNNING, BACKGROUND, INTERRUPTED, FAILED, DONE, IDLE }

/** Where a request stands. */
fun requestRefMark(request: BotRequest): ThreadRefMark = when (request.status) {
    BotRequestStatus.WaitingUser, BotRequestStatus.ApprovalTimeout -> ThreadRefMark.WAITING
    BotRequestStatus.Queued, BotRequestStatus.WaitingHost -> ThreadRefMark.QUEUED
    BotRequestStatus.Received, BotRequestStatus.Running -> ThreadRefMark.RUNNING
    BotRequestStatus.Failed -> ThreadRefMark.FAILED
    BotRequestStatus.Delivered -> if (request.awaitsDeliveryAction) ThreadRefMark.WAITING else ThreadRefMark.DONE
    else -> ThreadRefMark.IDLE
}

/** Where a session stands, in the order of its list row's one status. */
fun sessionRefMark(session: SessionSummary): ThreadRefMark = when {
    session.permissionCount > 0 ||
        session.status == SessionStatus.AWAITING_PERMISSION ||
        session.status == SessionStatus.AUTH_REQUIRED -> ThreadRefMark.WAITING
    session.attention == SessionAttention.ERROR || session.status == SessionStatus.FAILED -> ThreadRefMark.FAILED
    session.status == SessionStatus.STARTING ||
        (session.status == SessionStatus.RUNNING && !session.waitsOnBackground) -> ThreadRefMark.RUNNING
    session.interrupted != null -> ThreadRefMark.INTERRUPTED
    session.stillRunning?.isActive ?: (session.status == SessionStatus.RUNNING) -> ThreadRefMark.BACKGROUND
    else -> ThreadRefMark.IDLE
}

/** Where a record stands; its request, when it has one, tells more than its session. */
val ThreadRefRecord.mark: ThreadRefMark
    get() = request?.let(::requestRefMark) ?: session?.let(::sessionRefMark) ?: ThreadRefMark.IDLE
