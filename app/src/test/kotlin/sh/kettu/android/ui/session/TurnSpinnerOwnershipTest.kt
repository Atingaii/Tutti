package cn.sparkon.tutti.ui.session

import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test
import sh.kettu.kit.model.AgentEntry
import sh.kettu.kit.model.MemoryWriteEntry
import sh.kettu.kit.model.PlanEntry
import sh.kettu.kit.model.SubagentEntry
import sh.kettu.kit.model.ThoughtEntry
import sh.kettu.kit.model.ThreadEntry
import sh.kettu.kit.model.ToolEntry
import sh.kettu.kit.model.TurnRunState
import sh.kettu.kit.model.UserContent
import sh.kettu.kit.model.UserEntry
import sh.kettu.kit.model.Workflow
import sh.kettu.kit.model.WorkflowSuggestion

class TurnSpinnerOwnershipTest {

    private fun user(id: String, text: String = "hello"): ThreadEntry.User =
        ThreadEntry.User(UserEntry(id = id, content = listOf(UserContent.Text(text))))

    private fun agent(
        id: String,
        markdown: String = "Working on it",
        streaming: Boolean = true,
    ): ThreadEntry.Agent = ThreadEntry.Agent(
        AgentEntry(id = id, markdown = markdown, streaming = streaming),
    )

    private fun thought(
        id: String,
        streaming: Boolean,
        markdown: String = "Analyzing…",
    ): ThreadEntry.Thought = ThreadEntry.Thought(
        ThoughtEntry(id = id, markdown = markdown, streaming = streaming),
    )

    private fun tool(
        id: String,
        status: ToolEntry.Status,
        title: String = "run_shell",
    ): ThreadEntry.Tool = ThreadEntry.Tool(
        ToolEntry(id = id, title = title, status = status),
    )

    private fun memory(id: String): ThreadEntry.Memory = ThreadEntry.Memory(
        MemoryWriteEntry(
            id = id,
            layer = MemoryWriteEntry.Layer.PROJECT,
            action = MemoryWriteEntry.Action.REMEMBER,
            title = "Saved note",
            status = MemoryWriteEntry.Status.WRITTEN,
        ),
    )

    private fun startedWorkflowSuggestion(id: String): WorkflowSuggestion = WorkflowSuggestion(
        id = id,
        sessionId = "sess-1",
        workflow = Workflow(name = "Ship fix"),
        task = "Run checks",
        answer = WorkflowSuggestion.Answer.Started(taskId = "task-1", items = emptyList()),
    )

    // ------------------------------------------------------------------------
    // 1. Running with no entries yet / user prompt only -> WorkingFooter (1)
    // ------------------------------------------------------------------------

    @Test
    fun `running with no entries yet assigns spinner to working footer`() {
        val owner = resolveActiveTurnSpinnerOwner(
            timelineItems = emptyList(),
            isRunning = true,
            hasPendingRequests = false,
        )

        assertEquals(TurnSpinnerOwner.WorkingFooter, owner)
        assertTrue(owner.showsWorkingFooter())
        assertEquals(1, countRenderedTurnSpinners(emptyList(), owner))
    }

    @Test
    fun `running right after user prompt assigns spinner to working footer`() {
        val entries = listOf(user("u1", "Fix issue 308"))
        val items = groupSessionTimeline(entries, emptyList(), TurnRunState.RUNNING)

        val owner = resolveActiveTurnSpinnerOwner(
            timelineItems = items,
            isRunning = true,
            hasPendingRequests = false,
            entries = entries,
        )

        assertEquals(TurnSpinnerOwner.WorkingFooter, owner)
        assertTrue(owner.showsWorkingFooter())
        assertEquals(1, countRenderedTurnSpinners(items, owner))
    }

    // ------------------------------------------------------------------------
    // 2. Actively streaming trailing AgentEntry -> AgentReply owns spinner (1)
    // ------------------------------------------------------------------------

    @Test
    fun `actively streaming trailing agent reply owns spinner and suppresses working footer`() {
        val entries = listOf(
            user("u1"),
            agent("a1", markdown = "Streaming prose...", streaming = true),
        )
        val items = groupSessionTimeline(entries, emptyList(), TurnRunState.RUNNING)

        val owner = resolveActiveTurnSpinnerOwner(
            timelineItems = items,
            isRunning = true,
            hasPendingRequests = false,
            entries = entries,
        )

        assertEquals(TurnSpinnerOwner.AgentReply("a1"), owner)
        assertTrue(owner.showsAgentReplySpinner("a1"))
        assertFalse(owner.showsWorkingFooter())
        assertEquals(1, countRenderedTurnSpinners(items, owner))
    }

    // ------------------------------------------------------------------------
    // 3. Streaming AgentEntry followed by active Tool / Thought / WorkGroup (1)
    // ------------------------------------------------------------------------

    @Test
    fun `streaming agent reply followed by lone active tool assigns spinner only to tool`() {
        val entries = listOf(
            user("u1"),
            agent("a1", markdown = "Running command...", streaming = true),
            tool("t1", status = ToolEntry.Status.IN_PROGRESS),
        )
        val items = groupSessionTimeline(entries, emptyList(), TurnRunState.RUNNING)

        val owner = resolveActiveTurnSpinnerOwner(
            timelineItems = items,
            isRunning = true,
            hasPendingRequests = false,
            entries = entries,
        )

        assertEquals(TurnSpinnerOwner.WorkGroupStep(groupId = "t1", stepEntryId = "t1"), owner)
        assertFalse(owner.showsAgentReplySpinner("a1"))
        assertFalse(owner.showsWorkingFooter())
        assertEquals("t1", owner.activeWorkGroupSpinnerStepId("t1"))
        assertEquals(1, countRenderedTurnSpinners(items, owner))
    }

    @Test
    fun `streaming agent reply followed by pending tool assigns spinner only to tool`() {
        val entries = listOf(
            user("u1"),
            agent("a1", markdown = "Preparing tool...", streaming = true),
            tool("t1", status = ToolEntry.Status.PENDING),
        )
        val items = groupSessionTimeline(entries, emptyList(), TurnRunState.RUNNING)

        val owner = resolveActiveTurnSpinnerOwner(
            timelineItems = items,
            isRunning = true,
            hasPendingRequests = false,
            entries = entries,
        )

        assertEquals(TurnSpinnerOwner.WorkGroupStep(groupId = "t1", stepEntryId = "t1"), owner)
        assertFalse(owner.showsAgentReplySpinner("a1"))
        assertFalse(owner.showsWorkingFooter())
        assertEquals(1, countRenderedTurnSpinners(items, owner))
    }

    @Test
    fun `streaming agent reply followed by active thought assigns spinner only to thought`() {
        val entries = listOf(
            user("u1"),
            agent("a1", markdown = "Let me check", streaming = true),
            thought("th1", streaming = true),
        )
        val items = groupSessionTimeline(entries, emptyList(), TurnRunState.RUNNING)

        val owner = resolveActiveTurnSpinnerOwner(
            timelineItems = items,
            isRunning = true,
            hasPendingRequests = false,
            entries = entries,
        )

        assertEquals(TurnSpinnerOwner.WorkGroupStep(groupId = "th1", stepEntryId = "th1"), owner)
        assertFalse(owner.showsAgentReplySpinner("a1"))
        assertFalse(owner.showsWorkingFooter())
        assertEquals(1, countRenderedTurnSpinners(items, owner))
    }

    @Test
    fun `streaming agent reply followed by multi-step work group renders exactly one spinner collapsed and expanded`() {
        val entries = listOf(
            user("u1"),
            agent("a1", markdown = "Inspecting files", streaming = true),
            thought("th1", streaming = false),
            tool("t1", status = ToolEntry.Status.COMPLETED),
            tool("t2", status = ToolEntry.Status.IN_PROGRESS),
            tool("t3", status = ToolEntry.Status.PENDING),
        )
        val items = groupSessionTimeline(entries, emptyList(), TurnRunState.RUNNING)
        val group = items.filterIsInstance<SessionTimelineItem.WorkGroup>().single()

        val owner = resolveActiveTurnSpinnerOwner(
            timelineItems = items,
            isRunning = true,
            hasPendingRequests = false,
            entries = entries,
        )

        assertEquals(TurnSpinnerOwner.WorkGroupStep(groupId = group.id, stepEntryId = "t3"), owner)
        assertFalse(owner.showsAgentReplySpinner("a1"))
        assertFalse(owner.showsWorkingFooter())

        // Collapsed multi-step work group: only header shows spinner.
        val collapsedPlacement = resolveWorkGroupSpinnerPlacement(
            steps = group.steps,
            activeSpinnerStepId = owner.activeWorkGroupSpinnerStepId(group.id),
            expanded = false,
        )
        assertEquals(WorkGroupSpinnerPlacement(showHeaderSpinner = true, activeStepIndex = -1), collapsedPlacement)
        assertEquals(1, countRenderedTurnSpinners(items, owner, expandedGroupIds = emptySet()))

        // Expanded multi-step work group: header hides spinner and only the trailing active step (t3) shows it.
        val expandedPlacement = resolveWorkGroupSpinnerPlacement(
            steps = group.steps,
            activeSpinnerStepId = owner.activeWorkGroupSpinnerStepId(group.id),
            expanded = true,
        )
        assertEquals(WorkGroupSpinnerPlacement(showHeaderSpinner = false, activeStepIndex = 3), expandedPlacement)
        assertEquals(1, countRenderedTurnSpinners(items, owner, expandedGroupIds = setOf(group.id)))
    }

    @Test
    fun `acp multi-step turn with multiple streaming intermediate replies renders only one spinner`() {
        // Reproduces issue #308 follow-up: ACP keeps streaming=true on every intermediate agent entry
        // until turn end, previously causing N + 2 simultaneous DotMatrix spinners.
        val entries = listOf(
            user("u1"),
            agent("a1", markdown = "First progress update", streaming = true),
            tool("t1", status = ToolEntry.Status.COMPLETED),
            agent("a2", markdown = "Second progress update", streaming = true),
            tool("t2", status = ToolEntry.Status.COMPLETED),
            tool("t3", status = ToolEntry.Status.IN_PROGRESS),
        )
        val items = groupSessionTimeline(entries, emptyList(), TurnRunState.RUNNING)
        val trailingGroup = items.filterIsInstance<SessionTimelineItem.WorkGroup>().last()

        val owner = resolveActiveTurnSpinnerOwner(
            timelineItems = items,
            isRunning = true,
            hasPendingRequests = false,
            entries = entries,
        )

        assertEquals(TurnSpinnerOwner.WorkGroupStep(groupId = trailingGroup.id, stepEntryId = "t3"), owner)
        assertFalse(owner.showsAgentReplySpinner("a1"))
        assertFalse(owner.showsAgentReplySpinner("a2"))
        assertNull(owner.activeWorkGroupSpinnerStepId("t1"))
        assertFalse(owner.showsWorkingFooter())
        assertEquals(1, countRenderedTurnSpinners(items, owner, expandedGroupIds = emptySet()))
        assertEquals(1, countRenderedTurnSpinners(items, owner, expandedGroupIds = setOf(trailingGroup.id)))
    }

    // ------------------------------------------------------------------------
    // 4. Completed trailing step while session is still running -> footer (1)
    // ------------------------------------------------------------------------

    @Test
    fun `completed trailing tool while running assigns spinner to working footer and never earlier streaming reply`() {
        val entries = listOf(
            user("u1"),
            agent("a1", markdown = "Checking status", streaming = true),
            tool("t1", status = ToolEntry.Status.COMPLETED),
        )
        val items = groupSessionTimeline(entries, emptyList(), TurnRunState.RUNNING)

        val owner = resolveActiveTurnSpinnerOwner(
            timelineItems = items,
            isRunning = true,
            hasPendingRequests = false,
            entries = entries,
        )

        assertEquals(TurnSpinnerOwner.WorkingFooter, owner)
        assertTrue(owner.showsWorkingFooter())
        assertFalse(owner.showsAgentReplySpinner("a1"))
        assertNull(owner.activeWorkGroupSpinnerStepId("t1"))
        assertEquals(1, countRenderedTurnSpinners(items, owner))
    }

    @Test
    fun `completed trailing thought and memory steps while running assign spinner to working footer`() {
        val entries = listOf(
            user("u1"),
            agent("a1", markdown = "Done thinking", streaming = true),
            thought("th1", streaming = false),
            memory("m1"),
        )
        val items = groupSessionTimeline(entries, emptyList(), TurnRunState.RUNNING)

        val owner = resolveActiveTurnSpinnerOwner(
            timelineItems = items,
            isRunning = true,
            hasPendingRequests = false,
            entries = entries,
        )

        assertEquals(TurnSpinnerOwner.WorkingFooter, owner)
        assertEquals(1, countRenderedTurnSpinners(items, owner))
    }

    @Test
    fun `non-streaming trailing agent reply while still running assigns spinner to working footer`() {
        val entries = listOf(
            user("u1"),
            agent("a1", markdown = "Finished text", streaming = false),
        )
        val items = groupSessionTimeline(entries, emptyList(), TurnRunState.RUNNING)

        val owner = resolveActiveTurnSpinnerOwner(
            timelineItems = items,
            isRunning = true,
            hasPendingRequests = false,
            entries = entries,
        )

        assertEquals(TurnSpinnerOwner.WorkingFooter, owner)
        assertFalse(owner.showsAgentReplySpinner("a1"))
        assertEquals(1, countRenderedTurnSpinners(items, owner))
    }

    // ------------------------------------------------------------------------
    // 5. Pending approval request or idle session -> zero running spinners (0)
    // ------------------------------------------------------------------------

    @Test
    fun `pending approval request suppresses all running spinners`() {
        val entries = listOf(
            user("u1"),
            agent("a1", markdown = "Need permission", streaming = true),
            tool("t1", status = ToolEntry.Status.IN_PROGRESS),
        )
        val items = groupSessionTimeline(entries, emptyList(), TurnRunState.RUNNING)

        val owner = resolveActiveTurnSpinnerOwner(
            timelineItems = items,
            isRunning = true,
            hasPendingRequests = true,
            entries = entries,
        )

        assertEquals(TurnSpinnerOwner.None, owner)
        assertFalse(owner.showsWorkingFooter())
        assertFalse(owner.showsAgentReplySpinner("a1"))
        assertNull(owner.activeWorkGroupSpinnerStepId("t1"))
        assertEquals(0, countRenderedTurnSpinners(items, owner))
    }

    @Test
    fun `idle session suppresses all spinners even when stale entries report streaming or in-progress`() {
        val entries = listOf(
            user("u1"),
            agent("a1", markdown = "Partial output", streaming = true),
            thought("th1", streaming = true),
            tool("t1", status = ToolEntry.Status.IN_PROGRESS),
        )
        val items = groupSessionTimeline(entries, emptyList(), TurnRunState.IDLE)
        val group = items.filterIsInstance<SessionTimelineItem.WorkGroup>().single()

        val owner = resolveActiveTurnSpinnerOwner(
            timelineItems = items,
            isRunning = false,
            hasPendingRequests = false,
            entries = entries,
        )

        assertEquals(TurnSpinnerOwner.None, owner)
        assertFalse(owner.showsWorkingFooter())
        assertFalse(owner.showsAgentReplySpinner("a1"))
        assertNull(owner.activeWorkGroupSpinnerStepId(group.id))
        assertEquals(0, countRenderedTurnSpinners(items, owner, expandedGroupIds = emptySet()))
        assertEquals(0, countRenderedTurnSpinners(items, owner, expandedGroupIds = setOf(group.id)))
    }

    // ------------------------------------------------------------------------
    // 6. Stall yield, Plan updates, out-of-band / invisible items, and boundaries
    // ------------------------------------------------------------------------

    @Test
    fun `writingStalled yields streaming agent reply spinner back to working footer`() {
        val entries = listOf(
            user("u1"),
            agent("a1", markdown = "Generating large tool args...", streaming = true),
        )
        val items = groupSessionTimeline(entries, emptyList(), TurnRunState.RUNNING)

        val owner = resolveActiveTurnSpinnerOwner(
            timelineItems = items,
            isRunning = true,
            hasPendingRequests = false,
            entries = entries,
            writingStalled = true,
        )

        assertEquals(TurnSpinnerOwner.WorkingFooter, owner)
        assertFalse(owner.showsAgentReplySpinner("a1"))
        assertTrue(owner.showsWorkingFooter())
        assertEquals(1, countRenderedTurnSpinners(items, owner))
    }

    @Test
    fun `plan entry added after streaming agent reply yields spinner to working footer`() {
        val entries = listOf(
            user("u1"),
            agent("a1", markdown = "Here is my plan", streaming = true),
            ThreadEntry.Plan(PlanEntry(id = "p1")),
        )
        val items = groupSessionTimeline(entries, emptyList(), TurnRunState.RUNNING)

        val owner = resolveActiveTurnSpinnerOwner(
            timelineItems = items,
            isRunning = true,
            hasPendingRequests = false,
            entries = entries,
        )

        assertEquals(TurnSpinnerOwner.WorkingFooter, owner)
        assertFalse(owner.showsAgentReplySpinner("a1"))
        assertEquals(1, countRenderedTurnSpinners(items, owner))
    }

    @Test
    fun `earlier plan entry before streaming agent reply does not suppress agent reply spinner`() {
        val entries = listOf(
            user("u1"),
            ThreadEntry.Plan(PlanEntry(id = "p1")),
            agent("a1", markdown = "Working through step 1", streaming = true),
        )
        val items = groupSessionTimeline(entries, emptyList(), TurnRunState.RUNNING)

        val owner = resolveActiveTurnSpinnerOwner(
            timelineItems = items,
            isRunning = true,
            hasPendingRequests = false,
            entries = entries,
        )

        assertEquals(TurnSpinnerOwner.AgentReply("a1"), owner)
        assertEquals(1, countRenderedTurnSpinners(items, owner))
    }

    @Test
    fun `invisible SwarmReceipt and appended started WorkflowCard do not mask active tail owner`() {
        val entries = listOf(
            user("u1"),
            agent("a1", markdown = "Still writing...", streaming = true),
            ThreadEntry.SwarmReceipt(id = "sr1"),
        )
        val items = groupSessionTimeline(
            entries = entries,
            suggestions = listOf(startedWorkflowSuggestion("wf1")),
            lastTurnRunState = TurnRunState.RUNNING,
        )

        val owner = resolveActiveTurnSpinnerOwner(
            timelineItems = items,
            isRunning = true,
            hasPendingRequests = false,
            entries = entries,
        )

        assertEquals(TurnSpinnerOwner.AgentReply("a1"), owner)
        assertFalse(owner.showsWorkingFooter())
        assertEquals(1, countRenderedTurnSpinners(items, owner))
    }

    @Test
    fun `subagent card after streaming agent reply yields spinner to working footer`() {
        val entries = listOf(
            user("u1"),
            agent("a1", markdown = "Delegating to helper", streaming = true),
            ThreadEntry.Subagent(SubagentEntry(id = "sub1", sessionId = "child-1")),
        )
        val items = groupSessionTimeline(entries, emptyList(), TurnRunState.RUNNING)

        val owner = resolveActiveTurnSpinnerOwner(
            timelineItems = items,
            isRunning = true,
            hasPendingRequests = false,
            entries = entries,
        )

        assertEquals(TurnSpinnerOwner.WorkingFooter, owner)
        assertFalse(owner.showsAgentReplySpinner("a1"))
        assertEquals(1, countRenderedTurnSpinners(items, owner))
    }

    @Test
    fun `stale earlier in-progress work group does not duplicate spinner when trailing agent reply streams`() {
        val entries = listOf(
            user("u1"),
            tool("t1", status = ToolEntry.Status.IN_PROGRESS),
            agent("a1", markdown = "Replying now", streaming = true),
        )
        val items = groupSessionTimeline(entries, emptyList(), TurnRunState.RUNNING)

        val owner = resolveActiveTurnSpinnerOwner(
            timelineItems = items,
            isRunning = true,
            hasPendingRequests = false,
            entries = entries,
        )

        assertEquals(TurnSpinnerOwner.AgentReply("a1"), owner)
        assertNull(owner.activeWorkGroupSpinnerStepId("t1"))
        assertFalse(owner.showsWorkingFooter())
        assertEquals(1, countRenderedTurnSpinners(items, owner))
    }

    // ------------------------------------------------------------------------
    // 7. Working footer transition hysteresis across rapid inter-step handoffs
    // ------------------------------------------------------------------------

    @Test
    fun `fresh turn start shows working footer immediately without delay`() {
        assertFalse(
            shouldDelayWorkingFooterTransition(
                previousOwner = TurnSpinnerOwner.None,
                nextOwner = TurnSpinnerOwner.WorkingFooter,
                writingStalled = false,
            ),
        )
    }

    @Test
    fun `stall yield shows working footer immediately without additional delay`() {
        assertFalse(
            shouldDelayWorkingFooterTransition(
                previousOwner = TurnSpinnerOwner.AgentReply("a1"),
                nextOwner = TurnSpinnerOwner.WorkingFooter,
                writingStalled = true,
            ),
        )
    }

    @Test
    fun `transient handoff from active work step or streaming reply delays working footer mount`() {
        assertTrue(
            shouldDelayWorkingFooterTransition(
                previousOwner = TurnSpinnerOwner.WorkGroupStep(groupId = "g1", stepEntryId = "t1"),
                nextOwner = TurnSpinnerOwner.WorkingFooter,
                writingStalled = false,
            ),
        )
        assertTrue(
            shouldDelayWorkingFooterTransition(
                previousOwner = TurnSpinnerOwner.AgentReply("a1"),
                nextOwner = TurnSpinnerOwner.WorkingFooter,
                writingStalled = false,
            ),
        )
    }

    @Test
    fun `exiting working footer to inline owner or none is always immediate`() {
        assertFalse(
            shouldDelayWorkingFooterTransition(
                previousOwner = TurnSpinnerOwner.WorkingFooter,
                nextOwner = TurnSpinnerOwner.WorkGroupStep(groupId = "g1", stepEntryId = "t1"),
                writingStalled = false,
            ),
        )
        assertFalse(
            shouldDelayWorkingFooterTransition(
                previousOwner = TurnSpinnerOwner.WorkingFooter,
                nextOwner = TurnSpinnerOwner.AgentReply("a1"),
                writingStalled = false,
            ),
        )
        assertFalse(
            shouldDelayWorkingFooterTransition(
                previousOwner = TurnSpinnerOwner.WorkingFooter,
                nextOwner = TurnSpinnerOwner.None,
                writingStalled = false,
            ),
        )
    }
}
