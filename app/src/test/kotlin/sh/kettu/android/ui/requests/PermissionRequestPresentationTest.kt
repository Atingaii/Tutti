package cn.sparkon.tutti.ui.requests

import kotlinx.coroutines.Dispatchers
import org.junit.jupiter.api.AfterEach
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.BeforeEach
import org.junit.jupiter.api.Test
import cn.sparkon.tutti.app.HostModel
import cn.sparkon.tutti.app.HostUiState
import cn.sparkon.tutti.app.KettuStrings
import cn.sparkon.tutti.app.NeedItem
import cn.sparkon.tutti.app.RequestStore
import cn.sparkon.tutti.app.WaitingRequestEntry
import cn.sparkon.tutti.system.CachedPendingApproval
import cn.sparkon.tutti.system.LivePendingApproval
import cn.sparkon.tutti.system.PendingWidgetApprovalCache
import cn.sparkon.tutti.ui.bots.botWorkPermission
import cn.sparkon.tutti.ui.overview.isInboxEntryBatchEligible
import cn.sparkon.tutti.ui.overview.resolveInboxRowTitle
import cn.sparkon.tutti.ui.swarm.permissionApproval
import cn.sparkon.tutti.widget.WidgetSessionItem
import cn.sparkon.tutti.widget.resolveWidgetRequest
import cn.sparkon.tutti.widget.resolveWidgetSessionApproval
import sh.kettu.kit.client.FixtureChannel
import sh.kettu.kit.model.BotWorkRequestEntry
import sh.kettu.kit.model.PendingPermission
import sh.kettu.kit.model.PermissionKind
import sh.kettu.kit.model.PermissionRisk
import sh.kettu.kit.model.SessionStatus
import sh.kettu.kit.model.SessionSummary
import sh.kettu.kit.model.ThreadRequest
import sh.kettu.kit.model.ToolContent
import sh.kettu.kit.model.ToolEntry
import sh.kettu.kit.model.ToolInputDigest
import sh.kettu.kit.push.HostAttention
import sh.kettu.kit.remote.KnownHost

/**
 * What a request would do and what the agent says about it never trade places, and Allow is
 * offered only where all of it can be read.
 */
class PermissionRequestPresentationTest {

    private lateinit var prevLocale: String

    @BeforeEach
    fun setUp() {
        prevLocale = KettuStrings.currentLocale
        KettuStrings.currentLocale = "en"
        PendingWidgetApprovalCache.clear()
    }

    @AfterEach
    fun tearDown() {
        KettuStrings.currentLocale = prevLocale
        PendingWidgetApprovalCache.clear()
    }

    private fun request(
        input: String? = SHORT,
        description: String? = null,
        reason: String? = null,
        label: String? = null,
        title: String = TITLE,
        kind: ToolEntry.Kind = ToolEntry.Kind.EXECUTE,
        paths: List<String> = emptyList(),
        content: List<ToolContent> = emptyList(),
        digest: ToolInputDigest? = null,
        id: String = "r1",
        risk: PermissionRisk = PermissionRisk.SAFE,
    ) = ThreadRequest.Permission(
        tool = ToolEntry(
            id = "tool-$id",
            title = title,
            toolKind = kind,
            rawInput = input,
            rawInputDigest = digest,
            description = description,
            label = label,
            locations = paths.map { ToolEntry.Location(it) },
            content = content,
        ),
        permission = PendingPermission(
            requestId = id,
            options = listOf(
                PendingPermission.Option("allow-$id", "Allow once", PermissionKind.ALLOW_ONCE),
                PendingPermission.Option("deny-$id", "Deny", PermissionKind.REJECT_ONCE),
            ),
            risk = risk,
            reason = reason,
        ),
    )

    private fun entry(request: ThreadRequest): WaitingRequestEntry {
        val host = HostModel(
            knownHost = KnownHost(name = "Test", publicKey = ByteArray(32) { 1 }),
            channel = FixtureChannel(),
            deviceCache = null,
            dispatcher = Dispatchers.Unconfined,
        )
        val state = HostUiState(id = "h1", name = "Test")
        val session = SessionSummary(id = "s1", agentId = "claude-code", projectPath = "/work", status = SessionStatus.READY)
        return WaitingRequestEntry(
            id = "e1",
            needItem = NeedItem(host, state, null, NeedItem.Kind.Session(session), null, 0.0),
            request = request,
            askedAt = 0.0,
        )
    }

    private fun rowTitle(request: ThreadRequest) =
        resolveInboxRowTitle(entry(request), RequestStore.Snapshot()).first

    @Test
    fun `the command is shown with a description, a reason, both or none`() {
        for ((description, reason) in listOf(null to null, WORDS to null, null to WHY, WORDS to WHY)) {
            val req = request(description = description, reason = reason, label = "Tidy up")
            val shown = buildPermissionRequestPresentation(req)
            assertEquals(SHORT, shown.targetText)
            assertEquals(listOfNotNull("Tidy up", description, reason), shown.agentWords)
            assertEquals(SHORT, requestHeadline(req))
            assertEquals(SHORT, rowTitle(req))

            val approval = permissionApproval(req, "e1", "tester", "s1", 0L)
            assertEquals(SHORT, approval.title)
            assertNull(approval.ask)
            assertEquals(req, approval.permission)
        }
    }

    @Test
    fun `a Bot's work request shows the command, and its reason apart`() {
        val req = request(reason = WHY)
        val work = ThreadRequest.BotWorkRequest(
            BotWorkRequestEntry(
                id = "w1",
                workSessionTitle = "Work session",
                toolTitle = TITLE,
                toolKind = ToolEntry.Kind.EXECUTE,
                rawInput = MULTI,
                permission = req.permission,
                reason = WORDS,
            ),
        )
        val shown = buildPermissionRequestPresentation(botWorkPermission(work.entry)!!)
        assertEquals(MULTI, shown.targetText)
        assertEquals(listOf(WORDS, WHY), shown.agentWords)
        assertEquals("pnpm build ↵ rm -r out", requestHeadline(work))
    }

    @Test
    fun `a command of several lines says so on one line and keeps its whole text`() {
        val req = request(input = MULTI, description = WORDS)
        assertEquals(MULTI, buildPermissionRequestPresentation(req).targetText)
        assertEquals("pnpm build ↵ rm -r out", rowTitle(req))
        assertEquals("pnpm build ↵ rm -r out", requestHeadline(req))
    }

    @Test
    fun `a first line that is a comment does not hide the lines after it`() {
        val req = request(input = "\n# list files\nrm -r out")
        assertEquals("# list files ↵ rm -r out", rowTitle(req))
        assertFalse(buildPermissionRequestPresentation(req).fitsOneLine)
    }

    @Test
    fun `a long command keeps all of its text`() {
        val long = "echo " + "a".repeat(5_000) + " end"
        val shown = buildPermissionRequestPresentation(request(input = long, reason = WHY))
        assertEquals(long, shown.targetText)
        assertTrue(shown.line.length < 400 && shown.line.endsWith("…"))
        assertFalse(shown.fitsOneLine)
    }

    @Test
    fun `with no command text the title is not shown as the command`() {
        val none = request(input = null, title = "pnpm test", description = WORDS)
        val shown = buildPermissionRequestPresentation(none)
        assertNull(shown.targetText)
        assertEquals(listOf(WORDS, "pnpm test"), shown.agentWords)
        assertEquals("The computer didn’t send the command itself.", permissionTextNotSent(shown))
        assertEquals("The computer didn’t send the command", requestHeadline(none))
        assertEquals("The computer didn’t send the command", rowTitle(none))
        assertFalse(shown.offersAllowOnce)
        assertFalse(isInboxEntryBatchEligible(entry(none)))

        val sized = request(input = null, title = "pnpm test", digest = ToolInputDigest(size = 4096, lines = 80))
        assertEquals(
            "The computer didn’t send the command itself, only its size: 80 lines, 4 KB.",
            permissionTextNotSent(buildPermissionRequestPresentation(sized)),
        )
    }

    @Test
    fun `a request with no text is allowed only in its own session, after a second question`() {
        for (kind in listOf(
            ToolEntry.Kind.EXECUTE, ToolEntry.Kind.READ, ToolEntry.Kind.EDIT,
            ToolEntry.Kind.DELETE, ToolEntry.Kind.MOVE, ToolEntry.Kind.FETCH,
        )) {
            val none = request(input = null, kind = kind)
            val shown = buildPermissionRequestPresentation(none)
            assertEquals(AllowStep.CONFIRM, allowStep(shown, inOwnSession = true), "$kind")
            assertEquals(AllowStep.OPEN, allowStep(shown, inOwnSession = false), "$kind")
            assertFalse(isInboxEntryBatchEligible(entry(none)), "$kind")
            assertNull(widget(null, listOf(none)).allowOptionId, "$kind")
            val approval = permissionApproval(none, "e1", "tester", "s1", 0L)
            assertNull(approval.approveOptionId, "$kind")
            assertEquals("deny-r1", approval.rejectOptionId, "$kind")
        }
        assertEquals("allow-r1", permissionApproval(request(), "e1", "tester", "s1", 0L).approveOptionId)
        assertEquals(AllowStep.ANSWER, allowStep(buildPermissionRequestPresentation(request()), inOwnSession = false))
    }

    @Test
    fun `a tool called without input shows its name and is allowed as usual`() {
        val call = request(input = null, title = "tracker: list", kind = ToolEntry.Kind.OTHER)
        val shown = buildPermissionRequestPresentation(call)
        assertFalse(shown.textMissing)
        assertEquals("tracker: list", requestHeadline(call))
        assertEquals("", shown.detail)
        for (own in listOf(true, false)) assertEquals(AllowStep.ANSWER, allowStep(shown, own))
        assertTrue(isInboxEntryBatchEligible(entry(call)))
        assertEquals("allow-r1", widget(null, listOf(call)).allowOptionId)
        assertEquals("allow-r1", permissionApproval(call, "e1", "tester", "s1", 0L).approveOptionId)
    }

    @Test
    fun `an edit shows its files, a fetch its address and a tool call its name and input`() {
        val edit = buildPermissionRequestPresentation(
            request(input = "{}", title = "Fix a typo", kind = ToolEntry.Kind.EDIT, paths = listOf("a.txt", "b.txt")),
        )
        assertEquals("a.txt\nb.txt", edit.targetText)
        assertEquals("{}", edit.inputText)
        assertFalse(edit.fitsOneLine)

        val diffOnly = request(
            input = null,
            title = "Fix a typo",
            kind = ToolEntry.Kind.EDIT,
            content = listOf(ToolContent.Diff(path = "c.txt", oldText = "a", newText = "b")),
        )
        assertEquals("Edit file · c.txt", requestHeadline(diffOnly))

        val fetch = request(input = "https://example.com/a", title = "Read the docs", kind = ToolEntry.Kind.FETCH)
        assertEquals("https://example.com/a", rowTitle(fetch))

        val call = request(input = """{"id":7}""", title = "tracker: close", kind = ToolEntry.Kind.OTHER, label = "Look")
        assertEquals("""tracker: close · {"id":7}""", requestHeadline(call))
        assertEquals(listOf("Look"), buildPermissionRequestPresentation(call).agentWords)
        assertFalse(isInboxEntryBatchEligible(entry(call)))
    }

    @Test
    fun `only a request its row shows whole can be allowed with others`() {
        assertTrue(isInboxEntryBatchEligible(entry(request(description = WORDS))))
        for (input in listOf(MULTI, "a && b", "a || b", "a; b", "a | b", "a\rb", "x".repeat(61))) {
            assertFalse(isInboxEntryBatchEligible(entry(request(input = input))), input)
            assertFalse(buildPermissionRequestPresentation(request(input = input)).offersAllowOnce, input)
        }
    }

    private fun widget(
        live: LivePendingApproval?,
        waiting: List<ThreadRequest>,
        cached: CachedPendingApproval? = null,
    ) = resolveWidgetRequest(live, waiting, cached, fallbackSummary = "session text")

    @Test
    fun `the widget shows the command and offers Allow once only for a whole one`() {
        val short = widget(null, listOf(request(label = "Tidy up", description = WORDS)))
        assertEquals(SHORT, short.summary)
        assertEquals("allow-r1", short.allowOptionId)

        for (input in listOf(MULTI, "x".repeat(61), null)) {
            val shown = widget(null, listOf(request(input = input, label = "Tidy up")))
            assertEquals("r1", shown.requestId)
            assertNull(shown.allowOptionId)
            assertFalse("Tidy up" in shown.summary)
        }
        assertNull(widget(null, listOf(request(risk = PermissionRisk.DESTRUCTIVE))).allowOptionId)
        assertNull(widget(null, listOf(request(input = "https://a.b", kind = ToolEntry.Kind.FETCH))).allowOptionId)
    }

    @Test
    fun `the widget never pairs one request's text with another's option`() {
        val live = LivePendingApproval(summary = "Wants to run a script", denyRequestId = "r2")
        val shown = widget(live, listOf(request()), CachedPendingApproval("h1", "s1", "r1", "allow-r1", SHORT))
        assertEquals("r2", shown.requestId)
        assertNull(shown.allowOptionId)
    }

    @Test
    fun `a widget row does not take back an option its own request withholds`() {
        PendingWidgetApprovalCache.put(CachedPendingApproval("h1", "s1", "r1", "allow-r1", SHORT))
        fun row(summary: String, option: String?) = resolveWidgetSessionApproval(
            WidgetSessionItem(
                title = "S",
                hostName = "H",
                waiting = true,
                hostId = "h1",
                sessionId = "s1",
                summary = summary,
                requestId = "r1",
                allowOptionId = option,
            ),
        )
        assertFalse(row("pnpm build ↵ rm -r out", null).canQuickAllowOnce)
        assertFalse(row("x".repeat(41), "allow-r1").canQuickAllowOnce)
        assertFalse(row("", "allow-r1").canQuickAllowOnce)
        assertFalse(row("ls\u202E", "allow-r1").canQuickAllowOnce)
        assertEquals("ls[U+202E]", row("ls\u202E", "allow-r1").summary)
        assertTrue(row(SHORT, "allow-r1").canQuickAllowOnce)
    }

    @Test
    fun `a notice is held to the request once it is loaded`() {
        val notice = LivePendingApproval(
            allowOnce = HostAttention.AllowOnce("r1", "allow-r1"),
            summary = "Wants to run pnpm test",
        )
        assertEquals(notice, notice.heldTo(emptyList()))
        assertEquals(notice.copy(summary = SHORT), notice.heldTo(listOf(request())))
        assertEquals(notice, notice.heldTo(listOf(request(input = MULTI, id = "r2"))))

        val several = notice.heldTo(listOf(request(input = MULTI)))
        assertNull(several.allowOnce)
        assertEquals("pnpm build ↵ rm -r out", several.summary)
        assertEquals("r1", several.denyRequestId)

        val none = notice.heldTo(listOf(request(input = null, title = "pnpm test")))
        assertNull(none.allowOnce)
        assertEquals("The computer didn’t send the command", none.summary)
    }

    @Test
    fun `a Bot's work request in a Live Update or widget shows its command, not its title`() {
        fun work(input: String?) = ThreadRequest.BotWorkRequest(
            BotWorkRequestEntry(
                id = "w1",
                workSessionTitle = "Work session",
                toolTitle = TITLE,
                toolKind = ToolEntry.Kind.EXECUTE,
                rawInput = input,
                permission = request().permission,
            ),
        )
        val notice = LivePendingApproval(allowOnce = HostAttention.AllowOnce("r1", "allow-r1"), summary = TITLE)
        val held = notice.heldTo(listOf(work(SHORT)))
        assertEquals(SHORT, held.summary)
        assertEquals(notice.allowOnce, held.allowOnce)
        val shown = widget(notice, listOf(work(SHORT)))
        assertEquals(SHORT, shown.summary)
        assertEquals("allow-r1", shown.allowOptionId)

        for (input in listOf(null, MULTI)) {
            assertNull(notice.heldTo(listOf(work(input))).allowOnce)
            assertNull(widget(notice, listOf(work(input))).allowOptionId)
            assertFalse(TITLE in widget(notice, listOf(work(input))).summary)
        }
        // The widget offers nothing for a work session that the computer did not offer.
        assertNull(widget(null, listOf(work(SHORT))).allowOptionId)
    }

    private companion object {
        const val SHORT = "pnpm test"
        const val MULTI = "pnpm build\nrm -r out"
        const val TITLE = "Check the project"
        const val WORDS = "Runs the checks"
        const val WHY = "Needs your permission level"
    }
}
