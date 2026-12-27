package sh.kettu.kit.model

import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNotNull
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test
import sh.kettu.kit.core.KettuJson

/** Cases of desktop's `thread-refs.test.ts`, and what several computers' lists add to them. */
class ThreadRefsTest {
    private val sessionId = "4f0d6c2e-6a1b-4c55-9a7e-0f3b8f2d9c11"
    private val otherId = "9b1deb4d-3b7d-4bad-9bdd-2b0d7b3dcb6d"
    private val requestId = "req-fb4e94798588"
    private val hostId = "0123456789abcdef0123456789abcdef"

    private fun session(
        id: String = sessionId,
        status: SessionStatus = SessionStatus.READY,
        attention: SessionAttention = SessionAttention.NONE,
        permissionCount: Int = 0,
        interrupted: SessionInterrupted? = null,
        waitsOnBackground: Boolean = false,
        stillRunning: StillRunning? = null,
    ) = SessionSummary(
        id = id,
        agentId = "claude-code",
        projectPath = "/srv/app",
        status = status,
        attention = attention,
        permissionCount = permissionCount,
        interrupted = interrupted,
        waitsOnBackground = waitsOnBackground,
        stillRunning = stillRunning,
    )

    private fun request(
        id: String = requestId,
        status: BotRequestStatus = BotRequestStatus.Queued,
        sessionId: String? = null,
        targetHostId: String? = null,
        delivery: BotDelivery? = null,
        archivedAt: Double? = null,
        supersededBy: String? = null,
        updatedAt: Double = 1.0,
    ) = BotRequest(
        id = id,
        botId = "bot-1",
        status = status,
        sessionId = sessionId,
        targetHostId = targetHostId,
        delivery = delivery,
        archivedAt = archivedAt,
        supersededBy = supersededBy,
        updatedAt = updatedAt,
    )

    private fun host(
        id: String = "home",
        sessions: List<SessionSummary> = emptyList(),
        requests: List<BotRequest> = emptyList(),
    ) = ThreadRefHost(id, sessions, requests)

    private fun find(target: ThreadRefTarget?, vararg hosts: ThreadRefHost) =
        target?.let { findThreadRef(it, hosts.toList(), threadHostId = "home") }

    @Test
    fun `reads the id alone and with its computer`() {
        assertEquals(
            ThreadRefTarget(ThreadRefTarget.Kind.SESSION, sessionId),
            parseThreadRefLink("kettu://session/$sessionId"),
        )
        assertEquals(
            ThreadRefTarget(ThreadRefTarget.Kind.REQUEST, requestId, hostId),
            parseThreadRefLink("kettu://request/$hostId/$requestId"),
        )
    }

    @Test
    fun `refuses every other link`() {
        for (href in listOf(
            "kettu://session/",
            "kettu://session//$sessionId",
            "kettu://session/$hostId/$sessionId/more",
            "kettu://session/../settings",
            "kettu://session/%2e%2e",
            "kettu://session/$sessionId?prompt=run",
            "kettu://session/$sessionId?code=stolen",
            "kettu://session/$sessionId#x",
            "kettu://session/$sessionId\n",
            "kettu://request/req-fb4e9479",
            "kettu://request/req-FB4E94798588",
            "kettu://project/$sessionId",
            "kettu://callback?code=1",
            "kettu://provider/import",
            "https://session/$sessionId",
        )) {
            assertNull(parseThreadRefLink(href), href)
        }
    }

    @Test
    fun `inline code is a reference only for a record the app lists`() {
        val home = host(sessions = listOf(session()), requests = listOf(request()))
        fun promoted(code: String) = find(parseInlineThreadRef(code), home)
        assertEquals(sessionId, promoted(sessionId)?.session?.id)
        assertEquals(sessionId, promoted(sessionId.uppercase())?.session?.id)
        assertEquals(requestId, promoted(requestId)?.request?.id)
        assertNull(promoted(otherId))
        assertNull(promoted("req-000000000000"))
    }

    @Test
    fun `leaves other code as code`() {
        for (code in listOf(
            "c55724297a",
            "c557242",
            "fb4e94798588",
            "constructor",
            "see $requestId",
            "$requestId\n$sessionId",
        )) {
            assertNull(parseInlineThreadRef(code), code)
        }
    }

    @Test
    fun `knows a session off the list by its live request`() {
        val old = request(id = "req-000000000001", sessionId = sessionId, supersededBy = requestId, updatedAt = 9.0)
        val work = request(sessionId = sessionId, status = BotRequestStatus.Delivered)
        val found = find(parseThreadRefLink("kettu://session/$sessionId"), host(requests = listOf(old, work)))
        assertEquals(ThreadRefRecord("home", null, work, "home"), found)
    }

    @Test
    fun `holds a link that names a computer to that computer`() {
        val target = parseThreadRefLink("kettu://session/$hostId/$sessionId")
        assertNotNull(find(target, host(), host(id = hostId, sessions = listOf(session()))))
        assertNull(find(target, host(sessions = listOf(session())), host(id = hostId)))
    }

    @Test
    fun `looks at the thread's own computer first when a link names none`() {
        val target = parseThreadRefLink("kettu://session/$sessionId")
        val away = host(id = "away", sessions = listOf(session()))
        assertEquals("away", find(target, away, host())?.hostId)
        assertEquals("home", find(target, away, host(sessions = listOf(session())))?.hostId)
    }

    @Test
    fun `finds a request's session on the computer its work runs on`() {
        val work = request(sessionId = sessionId, targetHostId = hostId)
        val hosts = arrayOf(host(requests = listOf(work)), host(id = hostId, sessions = listOf(session())))
        for (link in listOf("kettu://request/$requestId", "kettu://request/$hostId/$requestId", "kettu://request/home/$requestId")) {
            val found = find(parseThreadRefLink(link), *hosts)
            assertEquals(hostId, found?.hostId, link)
            assertEquals("home", found?.requestHostId, link)
            assertEquals(sessionId, found?.session?.id, link)
        }
        assertNull(find(parseThreadRefLink("kettu://request/elsewhere/$requestId"), *hosts))
    }

    @Test
    fun `shows the live title only for a label that is an id, a link or empty`() {
        val target = parseThreadRefLink("kettu://request/$requestId")!!
        for (label in listOf("", " ", requestId, "`$requestId`", sessionId, "kettu://request/$requestId")) {
            assertTrue(isBareThreadRefLabel(label, target), label)
        }
        assertFalse(isBareThreadRefLabel("the review I started", target))
    }

    @Test
    fun `marks where a request stands`() {
        val step = { kind: BotDeliveryStepKind, state: BotDeliveryStepState -> BotDeliveryStep(kind = kind, state = state) }
        for ((request, mark) in listOf(
            request(status = BotRequestStatus.Queued) to ThreadRefMark.QUEUED,
            request(status = BotRequestStatus.WaitingHost) to ThreadRefMark.QUEUED,
            request(status = BotRequestStatus.Received) to ThreadRefMark.RUNNING,
            request(status = BotRequestStatus.Running) to ThreadRefMark.RUNNING,
            request(status = BotRequestStatus.WaitingUser) to ThreadRefMark.WAITING,
            request(status = BotRequestStatus.ApprovalTimeout) to ThreadRefMark.WAITING,
            request(status = BotRequestStatus.Delivered) to ThreadRefMark.DONE,
            request(status = BotRequestStatus.Failed) to ThreadRefMark.FAILED,
            request(status = BotRequestStatus.Cancelled) to ThreadRefMark.IDLE,
            request(status = BotRequestStatus.Expired) to ThreadRefMark.IDLE,
            request(status = BotRequestStatus.Other("new")) to ThreadRefMark.IDLE,
            // Delivered work still waits while the user has a choice to make or a step failed.
            request(status = BotRequestStatus.Delivered, delivery = BotDelivery()) to ThreadRefMark.WAITING,
            request(status = BotRequestStatus.Delivered, delivery = BotDelivery(passedAt = 2.0)) to ThreadRefMark.DONE,
            request(
                status = BotRequestStatus.Delivered,
                delivery = BotDelivery(steps = listOf(step(BotDeliveryStepKind.CI, BotDeliveryStepState.FAILED))),
            ) to ThreadRefMark.WAITING,
            request(
                status = BotRequestStatus.Delivered,
                delivery = BotDelivery(steps = listOf(step(BotDeliveryStepKind.MERGE, BotDeliveryStepState.DONE))),
            ) to ThreadRefMark.DONE,
        )) {
            assertEquals(mark, requestRefMark(request), "${request.status} ${request.delivery}")
        }
    }

    @Test
    fun `marks where a session stands`() {
        for ((session, mark) in listOf(
            session() to ThreadRefMark.IDLE,
            session(status = SessionStatus.CLOSED, attention = SessionAttention.UNREAD) to ThreadRefMark.IDLE,
            session(status = SessionStatus.STARTING) to ThreadRefMark.RUNNING,
            session(status = SessionStatus.RUNNING) to ThreadRefMark.RUNNING,
            session(status = SessionStatus.RUNNING, waitsOnBackground = true) to ThreadRefMark.BACKGROUND,
            session(status = SessionStatus.RUNNING, waitsOnBackground = true, stillRunning = StillRunning()) to ThreadRefMark.IDLE,
            session(stillRunning = StillRunning(commands = 1)) to ThreadRefMark.BACKGROUND,
            session(interrupted = SessionInterrupted(), stillRunning = StillRunning(commands = 1)) to ThreadRefMark.INTERRUPTED,
            session(status = SessionStatus.RUNNING, permissionCount = 1) to ThreadRefMark.WAITING,
            session(status = SessionStatus.AWAITING_PERMISSION) to ThreadRefMark.WAITING,
            session(status = SessionStatus.AUTH_REQUIRED) to ThreadRefMark.WAITING,
            session(status = SessionStatus.FAILED) to ThreadRefMark.FAILED,
            session(attention = SessionAttention.ERROR) to ThreadRefMark.FAILED,
        )) {
            assertEquals(mark, sessionRefMark(session), session.toString())
        }
    }

    @Test
    fun `reads background work off a session summary`() {
        fun decode(fields: String) = ModelJson.decodeFromString<SessionSummary>(
            """{"id":"s","agentId":"a","projectPath":"/p","status":"running"$fields}""",
        )
        assertNull(decode("").stillRunning)
        assertFalse(decode("").waitsOnBackground)
        assertFalse(decode(""","phase":null""").waitsOnBackground)
        assertFalse(decode(""","phase":"thinking"""").waitsOnBackground)
        assertEquals(StillRunning(), decode(""","stillRunning":null""").stillRunning)
        assertEquals(
            StillRunning(),
            decode(""","stillRunning":{"commands":0,"subagents":0,"reportsBack":false}""").stillRunning,
        )
        val waiting = decode(
            ""","phase":"waiting_background","stillRunning":{"commands":0,"subagents":2,"reportsBack":true}""",
        )
        assertTrue(waiting.waitsOnBackground)
        assertEquals(StillRunning(subagents = 2), waiting.stillRunning)

        // The device cache keeps all three answers.
        for (summary in listOf(decode(""), decode(""","stillRunning":null"""), waiting)) {
            val cached = KettuJson.encodeToString(SessionSummary.serializer(), summary)
            assertEquals(summary, ModelJson.decodeFromString<SessionSummary>(cached))
        }
    }
}
