package cn.sparkon.tutti.ui.tasks

import kotlinx.serialization.json.buildJsonArray
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import org.junit.jupiter.api.AfterEach
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test
import cn.sparkon.tutti.app.AppRoute
import cn.sparkon.tutti.app.KettuStrings
import cn.sparkon.tutti.app.SessionRef
import cn.sparkon.tutti.app.TaskRef
import cn.sparkon.tutti.app.resolveTaskQuestionSessionTarget
import cn.sparkon.tutti.ui.home.HomeChild
import cn.sparkon.tutti.ui.home.HomeNeedsYouAggregator
import cn.sparkon.tutti.ui.home.HomeNeedsYouHostData
import cn.sparkon.tutti.ui.requests.taskNeedSummaryLine
import cn.sparkon.tutti.ui.session.parseStepCheckCardModel
import sh.kettu.kit.model.AgentStatus
import sh.kettu.kit.model.Pace
import sh.kettu.kit.model.RoundState
import sh.kettu.kit.model.RoundView
import sh.kettu.kit.model.StepState
import sh.kettu.kit.model.TaskNeed
import sh.kettu.kit.model.TaskStatus
import sh.kettu.kit.model.TaskStepSummary
import sh.kettu.kit.model.TaskSummary
import sh.kettu.kit.model.TaskView
import sh.kettu.kit.model.ToolEntry
import sh.kettu.kit.model.Workflow
import sh.kettu.kit.model.WorkflowStep

class WorkflowStepQuestionUiTest {
    private val initialLocale = KettuStrings.currentLocale

    @AfterEach
    fun tearDown() {
        KettuStrings.currentLocale = initialLocale
    }

    private fun sampleTaskSummary(
        question: String? = "Should we keep the existing bottom bar height?",
        stepHostId: String? = null,
        sessionId: String? = "sess-step-1",
    ): TaskSummary = TaskSummary(
        id = "task-q1",
        projectPath = "/work/app",
        title = "Refine compact bottom bar layout",
        workflowId = "wf-ui",
        workflowName = "Design & Implement",
        status = TaskStatus.RUNNING,
        steps = listOf(
            TaskStepSummary(
                id = "design",
                name = "Design Review",
                state = StepState.NEEDS_YOU,
                question = question,
                rounds = 1,
                agentId = "claude-code",
                sessionId = sessionId,
                hostId = stepHostId,
                startedAt = 1_000.0,
            ),
        ),
        at = 1,
        needsYou = true,
        needKinds = if (question != null) listOf("question") else listOf("asking"),
        createdAt = 1_000.0,
        updatedAt = 2_000.0,
    )

    private fun sampleTaskView(
        question: String? = "Should we keep the existing bottom bar height?",
        stepHostId: String? = null,
        sessionId: String = "sess-step-1",
    ): TaskView {
        val summary = sampleTaskSummary(question = question, stepHostId = stepHostId, sessionId = sessionId)
        return TaskView(
            summary = summary,
            text = "Refine compact bottom bar layout",
            pace = Pace.BALANCED,
            workflow = Workflow(
                name = "Design & Implement",
                steps = listOf(WorkflowStep(id = "design", name = "Design Review")),
            ),
            workflowHash = "hash-1",
            rounds = listOf(
                RoundView(
                    id = "r1",
                    stepId = "design",
                    n = 1,
                    state = RoundState.WORKING,
                    sessionId = sessionId,
                    asking = true,
                    awaitingUser = question != null,
                    question = question,
                    startedAt = 1_000.0,
                ),
            ),
            needs = listOf(
                TaskNeed.Asking(
                    stepId = "design",
                    roundId = "r1",
                    sessionId = sessionId,
                    hostId = stepHostId,
                    question = question,
                ),
            ),
        )
    }

    @Test
    fun `HomeNeedsYou lists task waiting on step question with preview and opens step session`() {
        val task = sampleTaskSummary(
            question = "Should we keep the existing bottom bar height,\nor collapse labels above 1.5x?",
        )

        val items = HomeNeedsYouAggregator.aggregate(
            hosts = listOf(
                HomeNeedsYouHostData(
                    hostId = "host-local",
                    hostName = "Studio Mac",
                    tasks = listOf(task),
                ),
            ),
        )

        assertEquals(1, items.size)
        val item = items.single()
        assertEquals("Refine compact bottom bar layout", item.title)
        assertEquals(
            "Should we keep the existing bottom bar height, or collapse labels above 1.5x?",
            item.summary,
        )
        assertEquals(
            AppRoute.Session(SessionRef("host-local", "sess-step-1")),
            item.destination,
        )
    }

    @Test
    fun `resolveTaskQuestionSessionTarget routes paired remote step host and falls back when absent or unpaired`() {
        val localTask = sampleTaskSummary(question = "Pick option A or B?")
        val localView = sampleTaskView(question = "Pick option A or B?")
        assertEquals(
            SessionRef("host-a", "sess-step-1"),
            resolveTaskQuestionSessionTarget("host-a", localTask, localView, setOf("host-a")),
        )

        val remoteTask = sampleTaskSummary(question = "Pick option A or B?", stepHostId = "host-b")
        val remoteView = sampleTaskView(question = "Pick option A or B?", stepHostId = "host-b")
        assertEquals(
            SessionRef("host-b", "sess-step-1"),
            resolveTaskQuestionSessionTarget("host-a", remoteTask, remoteView, setOf("host-a", "host-b")),
        )
        assertNull(
            resolveTaskQuestionSessionTarget("host-a", remoteTask, remoteView, setOf("host-a")),
        )

        val legacyTask = sampleTaskSummary(question = null)
        val legacyView = sampleTaskView(question = null)
        assertNull(resolveTaskQuestionSessionTarget("host-a", legacyTask, legacyView, setOf("host-a")))

        // HomeNeedsYou falls back to Task route when question is absent (pre-0.1.103 / permission prompt)
        val legacyItems = HomeNeedsYouAggregator.aggregate(
            hosts = listOf(
                HomeNeedsYouHostData(
                    hostId = "host-a",
                    hostName = "Studio Mac",
                    tasks = listOf(legacyTask),
                ),
            ),
        )
        assertEquals(AppRoute.Task(TaskRef("host-a", "task-q1")), legacyItems.single().destination)
    }

    @Test
    fun `taskNeedTitle and taskNeedSummaryLine match desktop EN and ZH copy when question present and preserve legacy when absent`() {
        val viewWithQuestion = sampleTaskView(question = "Line one\nLine two")
        val needWithQuestion = viewWithQuestion.needs.single()
        val viewLegacy = sampleTaskView(question = null)
        val needLegacy = viewLegacy.needs.single()
        val agents = listOf(AgentStatus(id = "claude-code", name = "Claude Code", state = "ready"))

        KettuStrings.currentLocale = "en"
        assertEquals(
            "Waiting for you · Design Review",
            taskNeedTitle(needWithQuestion, viewWithQuestion, agents, "en"),
        )
        assertEquals(
            "Open session to reply",
            KettuStrings.t("Open session to reply"),
        )
        assertEquals(
            "Line one Line two",
            taskNeedSummaryLine(needWithQuestion, viewWithQuestion, viewWithQuestion.summary, connected = true),
        )
        assertEquals(
            "the agent in Design Review is asking you",
            taskNeedTitle(needLegacy, viewLegacy, agents, "en"),
        )
        assertEquals(
            "Reading what it waits for…",
            taskNeedSummaryLine(null, viewLegacy, viewLegacy.summary, connected = true),
        )
        assertEquals(
            "Waiting for you",
            taskNeedSummaryLine(null, viewLegacy, viewLegacy.summary, connected = false),
        )

        KettuStrings.currentLocale = "zh-Hans"
        assertEquals(
            "等你回复 · Design Review",
            taskNeedTitle(needWithQuestion, viewWithQuestion, agents, "zh-Hans"),
        )
        assertEquals(
            "打开会话回复",
            KettuStrings.t("Open session to reply"),
        )
    }

    @Test
    fun `parseStepCheckCardModel renders report_step waiting_for_user and next kind user in EN and ZH`() {
        val question = "Should we keep the existing height?"
        val askingTool = ToolEntry(
            id = "tool-1",
            title = "mcp__kettu__report_step",
            status = ToolEntry.Status.COMPLETED,
            rawInput = """{"waiting_for_user":"$question"}""",
            structured = buildJsonObject {
                put("accepted", true)
                put(
                    "checks",
                    buildJsonArray {
                        add(
                            buildJsonObject {
                                put("check", "step_open")
                                put("ok", true)
                            },
                        )
                    },
                )
                put(
                    "next",
                    buildJsonObject {
                        put("kind", "user")
                    },
                )
            },
        )

        KettuStrings.currentLocale = "en"
        val enModel = parseStepCheckCardModel(askingTool)
        assertEquals("Waiting for you", enModel.headerTitle)
        assertEquals(question, enModel.waitingForUserQuestion)
        assertFalse(enModel.showStatusTag)
        assertEquals("Reply here and the step goes on.", enModel.nextLineText)
        assertTrue(enModel.checkLines.isEmpty())

        KettuStrings.currentLocale = "zh-Hans"
        val zhModel = parseStepCheckCardModel(askingTool)
        assertEquals("等你回复", zhModel.headerTitle)
        assertEquals("在这里回复后，这一步会接着做。", zhModel.nextLineText)
        assertFalse(zhModel.showStatusTag)

        // Regular report_step with outcome remains unchanged.
        KettuStrings.currentLocale = "en"
        val normalTool = ToolEntry(
            id = "tool-2",
            title = "mcp__kettu__report_step",
            status = ToolEntry.Status.COMPLETED,
            rawInput = """{"outcome":"Done"}""",
            structured = buildJsonObject {
                put("accepted", true)
                put(
                    "next",
                    buildJsonObject {
                        put("kind", "review")
                    },
                )
            },
        )
        val normalModel = parseStepCheckCardModel(normalTool)
        assertEquals("Report step · Done", normalModel.headerTitle)
        assertNull(normalModel.waitingForUserQuestion)
        assertTrue(normalModel.showStatusTag)
        assertNull(normalModel.nextLineText)
    }

    @Test
    fun `HomeChild waits reflects step question on latest round only`() {
        val step = TaskStepSummary(
            id = "design",
            name = "Design Review",
            state = StepState.RUNNING,
            question = "Which variant?",
            rounds = 2,
            sessionId = "sess-2",
        )
        assertTrue(HomeChild(step = step, isLatestRound = true).waits)
        assertFalse(HomeChild(step = step, isLatestRound = false).waits)
    }
}
