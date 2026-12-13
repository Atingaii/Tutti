package cn.sparkon.tutti.ui.session

import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.runBlocking
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.put
import org.junit.jupiter.api.AfterEach
import org.junit.jupiter.api.Assertions.assertArrayEquals
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNotNull
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.BeforeEach
import org.junit.jupiter.api.Test
import cn.sparkon.tutti.app.KettuStrings
import cn.sparkon.tutti.app.RequestAnswerer
import cn.sparkon.tutti.theme.KettuIcon
import cn.sparkon.tutti.ui.tasks.activeTaskNeeds
import cn.sparkon.tutti.ui.tasks.taskNeedTitle
import cn.sparkon.tutti.ui.tasks.taskNextStepAfter
import sh.kettu.kit.client.FixtureChannel
import sh.kettu.kit.client.HostClient
import sh.kettu.kit.model.AgentEntry
import sh.kettu.kit.model.Attachment
import sh.kettu.kit.model.ContentRef
import sh.kettu.kit.model.DecisionAnswer
import sh.kettu.kit.model.DecisionAnswerKind
import sh.kettu.kit.model.DecisionCompareMode
import sh.kettu.kit.model.DecisionEntry
import sh.kettu.kit.model.DecisionOption
import sh.kettu.kit.model.DecisionStatus
import sh.kettu.kit.model.FromKettuEvent
import sh.kettu.kit.model.Pace
import sh.kettu.kit.model.RoundView
import sh.kettu.kit.model.TaskNeed
import sh.kettu.kit.model.TaskStatus
import sh.kettu.kit.model.TaskSummary
import sh.kettu.kit.model.TaskView
import sh.kettu.kit.model.ThreadEntry
import sh.kettu.kit.model.ThreadRequest
import sh.kettu.kit.model.ToolEntry
import sh.kettu.kit.model.UserContent
import sh.kettu.kit.model.UserEntry
import sh.kettu.kit.model.Workflow
import sh.kettu.kit.model.WorkflowOutcome
import sh.kettu.kit.model.WorkflowStep
import java.util.Base64

class WorkstreamA2SessionAndRequestsTest {

    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Unconfined)
    private lateinit var prevLocale: String

    @BeforeEach
    fun setUp() {
        prevLocale = KettuStrings.currentLocale
        KettuStrings.currentLocale = "en"
    }

    @AfterEach
    fun tearDown() {
        KettuStrings.currentLocale = prevLocale
        scope.cancel()
    }

    // ------------------------------------------------------------------------
    // 1. Decision RPC answering via RequestAnswerer (`g5-requests`)
    // ------------------------------------------------------------------------

    @Test
    fun `decision pick sends decisions answer RPC with optionId and optional note`() = runBlocking {
        val channel = FixtureChannel().handle("decisions.answer") {
            buildJsonObject {
                put("answeredAt", 1_700_000_000_000.0)
                put("undoUntil", 1_700_000_030_000.0)
            }
        }
        val answeredSessions = mutableListOf<String>()
        val answerer = RequestAnswerer(
            client = HostClient(channel),
            scope = scope,
            mayAllow = { error("decisions should not trigger biometric allow gate") },
            computerName = { "Studio" },
            answered = { answeredSessions += it },
            changed = { _, _ -> },
        )

        val decision = DecisionEntry(
            id = "dec-42",
            title = "Pick a card layout",
            compare = DecisionCompareMode.SWIPE,
            options = listOf(
                DecisionOption(id = "opt-a", label = "Compact"),
                DecisionOption(id = "opt-b", label = "Spacious", recommended = true),
            ),
            status = DecisionStatus.WAITING,
        )
        val req = ThreadRequest.Decision(decision)

        var succeeded = false
        val started = answerer.answer(
            sessionId = "sess-1",
            request = req,
            decision = "pick",
            payload = mapOf("optionId" to "opt-b", "note" to "Clean hierarchy"),
            onAnswered = { succeeded = true },
        )

        assertTrue(started)
        assertTrue(succeeded)
        assertEquals(listOf("sess-1"), answeredSessions)
        val sent = channel.lastRequest!!
        assertEquals("decisions.answer", sent.method)
        assertEquals("sess-1", sent.params["sessionId"]!!.jsonPrimitive.content)
        assertEquals("dec-42", sent.params["entryId"]!!.jsonPrimitive.content)
        assertEquals("pick", sent.params["kind"]!!.jsonPrimitive.content)
        assertEquals("opt-b", sent.params["optionId"]!!.jsonPrimitive.content)
        assertEquals("Clean hierarchy", sent.params["note"]!!.jsonPrimitive.content)
    }

    @Test
    fun `decision revise requires non-blank note and sends kind revise`() = runBlocking {
        val channel = FixtureChannel().handle("decisions.answer") {
            buildJsonObject { put("answeredAt", 1_700_000_000_000.0) }
        }
        val failures = mutableListOf<String>()
        val answerer = RequestAnswerer(
            client = HostClient(channel),
            scope = scope,
            mayAllow = { true },
            computerName = { "Studio" },
            answered = {},
            changed = { _, _ -> },
        )
        val req = ThreadRequest.Decision(DecisionEntry(id = "dec-2", title = "Header"))

        // Missing note returns false without dispatching RPC
        val rejected = answerer.answer(
            sessionId = "sess-1",
            request = req,
            decision = "revise",
            payload = mapOf("note" to "   "),
            onFailed = { failures += it },
        )
        assertFalse(rejected)
        assertTrue(channel.recorded.isEmpty())

        // Valid revise note dispatches RPC
        val accepted = answerer.answer(
            sessionId = "sess-1",
            request = req,
            decision = "revise",
            payload = mapOf("optionId" to "opt-a", "note" to "Tighten top padding"),
        )
        assertTrue(accepted)
        assertEquals(1, channel.recorded.size)
        val params = channel.lastRequest!!.params
        assertEquals("revise", params["kind"]!!.jsonPrimitive.content)
        assertEquals("Tighten top padding", params["note"]!!.jsonPrimitive.content)
    }

    // ------------------------------------------------------------------------
    // 2. Chat image loading regression (`android#173`)
    // ------------------------------------------------------------------------

    @Test
    fun `sent image attachment without blob hash can still open via attachments read`() {
        val sentWithoutBlob = Attachment(
            id = "att-99",
            type = "image",
            name = "screenshot.png",
            mimeType = "image/png",
            size = 42_000,
            sent = "2026-12-12T00:00:00Z",
            blob = null,
            thumb = null,
        )
        assertTrue(sentWithoutBlob.canOpenInImageViewer())

        val nonImage = Attachment(
            id = "att-100",
            type = "file",
            name = "report.pdf",
            mimeType = "application/pdf",
            size = 10_000,
        )
        assertFalse(nonImage.canOpenInImageViewer())
    }

    @Test
    fun `decodeInlineImagePayload supports both raw base64 and data urls and treats blank as null`() {
        val rawBytes = byteArrayOf(0x89.toByte(), 0x50, 0x4E, 0x47, 0x0D, 0x0A)
        val b64 = Base64.getEncoder().encodeToString(rawBytes)

        assertArrayEquals(rawBytes, decodeInlineImagePayload(b64))
        assertArrayEquals(rawBytes, decodeInlineImagePayload("data:image/png;base64,$b64"))
        assertNull(decodeInlineImagePayload(""))
        assertNull(decodeInlineImagePayload("   "))
        assertNull(decodeInlineImagePayload(null))
    }

    // ------------------------------------------------------------------------
    // 3. Tool short names & step check detection (`g4-thread` & `g7-flow`)
    // ------------------------------------------------------------------------

    @Test
    fun `tool names parse Kettu MCP, colon syntax, third-party MCP, and step checks`() {
        val navTool = ToolEntry(
            id = "t-1",
            title = "mcp__kettu__browser_navigate",
            rawInput = """{"url":"https://kettu.sh"}""",
        )
        val resolvedNav = ToolNames.resolve(navTool, done = true, projectPath = "/work/repo")
        assertNotNull(resolvedNav)
        assertEquals("Open page", resolvedNav.name)
        assertEquals("https://kettu.sh", resolvedNav.target)
        assertEquals(KettuIcon.Globe, resolvedNav.icon)

        val colonTool = ToolEntry(
            id = "t-2",
            title = "kettu: terminal_run",
            rawInput = """{"command":"./gradlew test"}""",
        )
        val resolvedTerm = ToolNames.resolve(colonTool, done = true, projectPath = "/work/repo")
        assertNotNull(resolvedTerm)
        assertEquals("Run in terminal", resolvedTerm.name)
        assertEquals("./gradlew test", resolvedTerm.target)
        assertTrue(resolvedTerm.mono)

        val thirdParty = ToolEntry(id = "t-3", title = "mcp__github__list_pull_requests")
        val resolvedGithub = ToolNames.resolve(thirdParty, done = true, projectPath = null)
        assertNotNull(resolvedGithub)
        assertEquals("github:", resolvedGithub.name)
        assertEquals("list_pull_requests", resolvedGithub.target)
        assertEquals(KettuIcon.Github, resolvedGithub.icon)

        assertTrue(ToolNames.isStepCheckTool(ToolEntry(id = "t-4", title = "mcp__kettu__report_step")))
        assertTrue(ToolNames.isStepCheckTool(ToolEntry(id = "t-5", title = "kettu: pick_step_agents")))
        assertFalse(ToolNames.isStepCheckTool(navTool))
    }

    // ------------------------------------------------------------------------
    // 4. Conversation export (`g3-session`)
    // ------------------------------------------------------------------------

    @Test
    fun `export markdown and json skip kettu divider messages and include decisions`() {
        val entries = listOf<ThreadEntry>(
            ThreadEntry.User(
                UserEntry(
                    id = "u-1",
                    at = 1_000.0,
                    content = listOf(UserContent.Text("Please align Android with iOS.")),
                ),
            ),
            ThreadEntry.User(
                UserEntry(
                    id = "u-kettu",
                    at = 1_500.0,
                    content = listOf(UserContent.Text("Resuming after disconnect")),
                    kettuEvent = FromKettuEvent.Resumed(reason = "restart"),
                ),
            ),
            ThreadEntry.Agent(
                AgentEntry(
                    id = "a-1",
                    at = 2_000.0,
                    markdown = "Done aligning all screens.",
                ),
            ),
            ThreadEntry.Decision(
                DecisionEntry(
                    id = "d-1",
                    title = "Compare layout",
                    options = listOf(DecisionOption(id = "a", label = "Option A")),
                    status = DecisionStatus.ANSWERED,
                    answer = DecisionAnswer(kind = DecisionAnswerKind.PICK, optionId = "a"),
                ),
            ),
        )

        val md = buildSessionExportMarkdown(
            title = "Android Alignment",
            hostName = "Studio",
            agentName = "Claude Code",
            entries = entries,
        )
        assertTrue(md.contains("# Android Alignment"))
        assertTrue(md.contains("Please align Android with iOS."))
        assertFalse(md.contains("Resuming after disconnect"))
        assertTrue(md.contains("Done aligning all screens."))
        assertTrue(md.contains("Picked A (Option A)"))

        val jsonText = buildSessionExportJson(
            sessionId = "s-1",
            title = "Android Alignment",
            hostName = "Studio",
            agentId = "claude",
            agentName = "Claude Code",
            entries = entries,
        )
        val parsed = Json.parseToJsonElement(jsonText).jsonObject
        assertEquals("s-1", parsed["sessionId"]!!.jsonPrimitive.content)
        assertEquals(4, parsed["messages"]!!.jsonArray.size)
    }

    // ------------------------------------------------------------------------
    // 5. Workflow task review dock helpers (`g7-flow`)
    // ------------------------------------------------------------------------

    @Test
    fun `taskNextStepAfter resolves next step label and activeTaskNeeds filters non-running`() {
        val workflow = Workflow(
            name = "Feature development",
            steps = listOf(
                WorkflowStep(
                    id = "design",
                    name = "Design",
                    outcomes = listOf(WorkflowOutcome(name = "Done", to = listOf("plan"))),
                ),
                WorkflowStep(id = "plan", name = "Plan"),
            ),
        )
        val round = RoundView(id = "r-1", stepId = "design", n = 1, outcome = "Done")
        val reviewNeed = TaskNeed.Review(stepId = "design", roundId = "r-1")
        val runningView = TaskView(
            summary = TaskSummary(
                id = "task-1",
                projectPath = "/work/repo",
                title = "Export shortcut",
                workflowId = "wf-1",
                workflowName = "Feature development",
                status = TaskStatus.RUNNING,
            ),
            text = "Add export shortcut",
            pace = Pace.BALANCED,
            workflow = workflow,
            workflowHash = "hash-1",
            rounds = listOf(round),
            needs = listOf(reviewNeed, TaskNeed.Unknown),
        )

        assertEquals("Plan", taskNextStepAfter(runningView, round, "en"))
        assertEquals(listOf(reviewNeed), activeTaskNeeds(runningView))
        assertEquals("Design is waiting for your review", taskNeedTitle(reviewNeed, runningView, emptyList(), "en"))

        val doneView = runningView.copy(summary = runningView.summary.copy(status = TaskStatus.DONE))
        assertTrue(activeTaskNeeds(doneView).isEmpty())
    }
}
