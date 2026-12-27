package cn.sparkon.tutti.ui.tasks

import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNotNull
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test
import cn.sparkon.tutti.app.TaskRef
import sh.kettu.kit.model.HandedDocument
import sh.kettu.kit.model.Pace
import sh.kettu.kit.model.RoundState
import sh.kettu.kit.model.RoundView
import sh.kettu.kit.model.StepState
import sh.kettu.kit.model.StuckReason
import sh.kettu.kit.model.TaskDeliveryEntry
import sh.kettu.kit.model.TaskKeptWorktree
import sh.kettu.kit.model.TaskEnd
import sh.kettu.kit.model.TaskNeed
import sh.kettu.kit.model.TaskNote
import sh.kettu.kit.model.TaskStatus
import sh.kettu.kit.model.TaskStepSummary
import sh.kettu.kit.model.TaskSummary
import sh.kettu.kit.model.TaskView
import sh.kettu.kit.model.Workflow
import sh.kettu.kit.model.WorkflowStep

class TaskScreenStateTest {

    private class FakeBackend(
        var defaultViewMode: String? = null,
        initialTaskModes: Map<String, String> = emptyMap(),
    ) : TaskScreenStateBackend {
        var taskModes: LinkedHashMap<String, String> = LinkedHashMap(initialTaskModes)

        override fun readDefaultViewMode(): String? = defaultViewMode

        override fun writeDefaultViewMode(rawValue: String) {
            defaultViewMode = rawValue
        }

        override fun readTaskViewModes(): Map<String, String> = LinkedHashMap(taskModes)

        override fun writeTaskViewModes(modes: Map<String, String>) {
            taskModes = LinkedHashMap(modes)
        }
    }

    private fun buildTaskView(
        id: String = "task-1",
        status: TaskStatus = TaskStatus.RUNNING,
        end: TaskEnd? = null,
        stepIds: List<String> = listOf("plan", "build", "test", "ship"),
        stepSummaries: List<TaskStepSummary> = emptyList(),
        at: Int? = null,
        rounds: List<RoundView> = emptyList(),
        needs: List<TaskNeed> = emptyList(),
        notes: List<TaskNote> = emptyList(),
        deliverables: List<TaskDeliveryEntry.Deliverable>? = null,
    ): TaskView = TaskView(
        summary = TaskSummary(
            id = id,
            projectPath = "/repo",
            title = "Workflow task",
            workflowId = "wf-1",
            workflowName = "Ship feature",
            status = status,
            end = end,
            steps = stepSummaries,
            at = at,
        ),
        text = "Implement feature",
        pace = Pace.BALANCED,
        workflow = Workflow(
            name = "Ship feature",
            steps = stepIds.map { WorkflowStep(id = it, name = it) },
        ),
        workflowHash = "hash",
        notes = notes,
        rounds = rounds,
        needs = needs,
        deliverables = deliverables,
    )

    // ------------------------------------------------------------------------
    // TaskScreenStateStore persistence & cache tests
    // ------------------------------------------------------------------------

    @Test
    fun `defaults to Timeline and persists both per-task and global view mode across restarts`() {
        val backend = FakeBackend()
        val store = TaskScreenStateStore(backend)
        val taskA = TaskRef("host-1", "task-a")
        val taskB = TaskRef("host-1", "task-b")
        val taskC = TaskRef("host-1", "task-c")

        assertEquals(TaskViewMode.Timeline, store.resolveInitialViewMode(taskA))

        store.setViewMode(taskA, TaskViewMode.Flowchart)
        assertEquals(TaskViewMode.Flowchart, store.resolveInitialViewMode(taskA))
        assertEquals(TaskViewMode.Flowchart, store.resolveInitialViewMode(taskB))

        // Switching taskB back to Timeline updates global default while keeping taskA on Flowchart.
        store.setViewMode(taskB, TaskViewMode.Timeline)
        assertEquals(TaskViewMode.Flowchart, store.resolveInitialViewMode(taskA))
        assertEquals(TaskViewMode.Timeline, store.resolveInitialViewMode(taskB))
        assertEquals(TaskViewMode.Timeline, store.resolveInitialViewMode(taskC))

        // Simulate process restart with the same backend.
        val restarted = TaskScreenStateStore(backend)
        assertEquals(TaskViewMode.Flowchart, restarted.resolveInitialViewMode(taskA))
        assertEquals(TaskViewMode.Timeline, restarted.resolveInitialViewMode(taskB))
        assertEquals(TaskViewMode.Timeline, restarted.resolveInitialViewMode(taskC))
        // In-memory scroll/viewport state starts empty after cold restart so Timeline re-anchors.
        assertNull(restarted.stateFor(taskA))
    }

    @Test
    fun `ignores invalid raw values read from backend`() {
        val backend = FakeBackend(
            defaultViewMode = "corrupted",
            initialTaskModes = mapOf(
                "host-1/task-bad" to "unknown_mode",
                "host-1/task-good" to "flowchart",
            ),
        )
        val store = TaskScreenStateStore(backend)
        assertEquals(TaskViewMode.Timeline, store.resolveInitialViewMode(TaskRef("host-1", "task-bad")))
        assertEquals(TaskViewMode.Flowchart, store.resolveInitialViewMode(TaskRef("host-1", "task-good")))
    }

    @Test
    fun `preserves timeline scroll, initial-applied flag, flowchart viewport, and snapshot per task`() {
        val store = TaskScreenStateStore(FakeBackend())
        val ref = TaskRef("host-1", "task-1")
        val view = buildTaskView(id = "task-1")

        store.saveTimelineScroll(ref, index = 5, offset = 128)
        store.saveFlowchartViewport(ref, FlowchartViewportState(scale = 1.4f, panX = -40f, panY = 82f))
        store.saveSnapshot(ref, view, emptyList())

        val restored = store.stateFor(ref)
        assertNotNull(restored)
        assertEquals(TimelineScrollPosition(5, 128), restored!!.timelineScroll)
        assertTrue(restored.initialTimelineScrollApplied)
        assertEquals(FlowchartViewportState(1.4f, -40f, 82f), restored.flowchartViewport)
        assertEquals(view, restored.cachedView)

        // Negative scroll indices/offsets clamp to 0; non-finite flowchart values are rejected.
        store.saveTimelineScroll(ref, index = -3, offset = -12)
        store.saveFlowchartViewport(ref, FlowchartViewportState(scale = Float.NaN, panX = 0f, panY = 0f))
        store.saveFlowchartViewport(ref, FlowchartViewportState(scale = 0f, panX = 10f, panY = 10f))
        val updated = store.stateFor(ref)!!
        assertEquals(TimelineScrollPosition(0, 0), updated.timelineScroll)
        assertEquals(FlowchartViewportState(1.4f, -40f, 82f), updated.flowchartViewport)
    }

    @Test
    fun `markInitialTimelineScrollApplied records completion without inventing a manual scroll anchor`() {
        val store = TaskScreenStateStore(FakeBackend())
        val ref = TaskRef("host-1", "task-done")

        store.markInitialTimelineScrollApplied(ref)
        val state = store.stateFor(ref)!!
        assertTrue(state.initialTimelineScrollApplied)
        assertNull(state.timelineScroll)
    }

    @Test
    fun `enforces LRU bounds on persisted view modes and cached snapshots`() {
        val backend = FakeBackend()
        val store = TaskScreenStateStore(
            backend = backend,
            maxPersistedViewModes = 2,
            maxInMemoryStates = 3,
            maxCachedSnapshots = 1,
        )
        val t1 = TaskRef("h", "1")
        val t2 = TaskRef("h", "2")
        val t3 = TaskRef("h", "3")

        store.setViewMode(t1, TaskViewMode.Flowchart)
        store.setViewMode(t2, TaskViewMode.Timeline)
        store.setViewMode(t3, TaskViewMode.Timeline)

        // Only t2 and t3 remain persisted (LRU cap = 2).
        assertEquals(setOf("h/2", "h/3"), backend.taskModes.keys)

        // Snapshot cap evicts cachedView from older entries while keeping lightweight scroll state.
        store.saveTimelineScroll(t1, 3, 20)
        store.saveSnapshot(t1, buildTaskView(id = "1"), emptyList())
        store.saveSnapshot(t2, buildTaskView(id = "2"), emptyList())

        assertNull(store.stateFor(t1)!!.cachedView)
        assertEquals(TimelineScrollPosition(3, 20), store.stateFor(t1)!!.timelineScroll)
        assertNotNull(store.stateFor(t2)!!.cachedView)
    }

    @Test
    fun `removeTask, clearInMemoryForHost, and removeHost prune entries cleanly`() {
        val backend = FakeBackend()
        val store = TaskScreenStateStore(backend)
        val h1a = TaskRef("host-1", "a")
        val h1b = TaskRef("host-1", "b")
        val h2a = TaskRef("host-2", "a")

        store.setViewMode(h1a, TaskViewMode.Flowchart)
        store.setViewMode(h1b, TaskViewMode.Flowchart)
        store.setViewMode(h2a, TaskViewMode.Flowchart)
        store.saveTimelineScroll(h1a, 4, 10)
        store.saveTimelineScroll(h1b, 2, 0)
        store.saveTimelineScroll(h2a, 1, 5)

        store.removeTask(h1a)
        assertNull(store.stateFor(h1a))
        assertFalse("host-1/a" in backend.taskModes)
        assertTrue("host-1/b" in backend.taskModes)

        // clearInMemoryForHost clears volatile cache only (keeps persisted mode for account switch).
        store.clearInMemoryForHost("host-1")
        assertNull(store.stateFor(h1b))
        assertTrue("host-1/b" in backend.taskModes)
        assertEquals(TaskViewMode.Flowchart, store.resolveInitialViewMode(h1b))

        // removeHost clears both in-memory and persisted entries for that host only.
        store.removeHost("host-1")
        assertFalse("host-1/b" in backend.taskModes)
        assertTrue("host-2/a" in backend.taskModes)
        assertNotNull(store.stateFor(h2a))
    }

    // ------------------------------------------------------------------------
    // resolveInitialTimelineScrollTarget tests
    // ------------------------------------------------------------------------

    @Test
    fun `finished tasks stay at top so summary and deliverables appear first`() {
        val doneView = buildTaskView(
            status = TaskStatus.DONE,
            end = TaskEnd.DONE,
            stepSummaries = listOf(
                TaskStepSummary("plan", "plan", StepState.DONE, rounds = 1),
                TaskStepSummary("build", "build", StepState.DONE, rounds = 1),
            ),
            rounds = listOf(RoundView(id = "r1", stepId = "build", n = 1, state = RoundState.DONE)),
            deliverables = listOf(TaskDeliveryEntry.Deliverable.PullRequest("https://example.com/pr/1")),
        )
        assertEquals(TimelineInitialScrollTarget.Top, resolveInitialTimelineScrollTarget(doneView))

        val cancelledView = doneView.copy(summary = doneView.summary.copy(status = TaskStatus.CANCELLED))
        assertEquals(TimelineInitialScrollTarget.Top, resolveInitialTimelineScrollTarget(cancelledView))
    }

    @Test
    fun `running task prioritizes active needs over running and error steps and accounts for deliverables`() {
        val viewWithoutDeliverables = buildTaskView(
            status = TaskStatus.RUNNING,
            stepSummaries = listOf(
                TaskStepSummary("plan", "plan", StepState.DONE, rounds = 1),
                TaskStepSummary("build", "build", StepState.RUNNING, rounds = 1),
                TaskStepSummary("test", "test", StepState.NEEDS_YOU, rounds = 1),
                TaskStepSummary("ship", "ship", StepState.ERROR, rounds = 1),
            ),
            needs = listOf(
                TaskNeed.Unknown,
                TaskNeed.Review(stepId = "test", roundId = "r-test"),
            ),
        )
        // brief (0), steps_head (1), plan (2), build (3), test (4)
        assertEquals(
            TimelineInitialScrollTarget.Item(4),
            resolveInitialTimelineScrollTarget(viewWithoutDeliverables),
        )

        val viewWithDeliverables = viewWithoutDeliverables.copy(
            deliverables = listOf(TaskDeliveryEntry.Deliverable.File(title = "Spec", path = "spec.md")),
        )
        // brief (0), deliverables (1), steps_head (2), plan (3), build (4), test (5)
        assertEquals(
            TimelineInitialScrollTarget.Item(5),
            resolveInitialTimelineScrollTarget(viewWithDeliverables),
        )
    }

    @Test
    fun `running task falls back from NEEDS_YOU to RUNNING to ERROR to last executed step`() {
        val needsYouOnly = buildTaskView(
            status = TaskStatus.RUNNING,
            stepSummaries = listOf(
                TaskStepSummary("plan", "plan", StepState.DONE, rounds = 1),
                TaskStepSummary("build", "build", StepState.RUNNING, rounds = 1),
                TaskStepSummary("test", "test", StepState.NEEDS_YOU, rounds = 1),
            ),
        )
        assertEquals(TimelineInitialScrollTarget.Item(4), resolveInitialTimelineScrollTarget(needsYouOnly))

        val runningOverError = buildTaskView(
            status = TaskStatus.RUNNING,
            stepSummaries = listOf(
                TaskStepSummary("plan", "plan", StepState.ERROR, rounds = 1),
                TaskStepSummary("build", "build", StepState.DONE, rounds = 1),
                TaskStepSummary("test", "test", StepState.RUNNING, rounds = 1),
            ),
        )
        assertEquals(TimelineInitialScrollTarget.Item(4), resolveInitialTimelineScrollTarget(runningOverError))

        val stuckRoundFallback = buildTaskView(
            status = TaskStatus.RUNNING,
            stepSummaries = listOf(
                TaskStepSummary("plan", "plan", StepState.DONE, rounds = 1),
                TaskStepSummary("build", "build", StepState.WAITING, rounds = 1),
            ),
            rounds = listOf(
                RoundView(id = "r1", stepId = "plan", n = 1, state = RoundState.DONE),
                RoundView(
                    id = "r2",
                    stepId = "build",
                    n = 1,
                    state = RoundState.STUCK,
                    stuck = RoundView.Stuck(StuckReason.NO_REPORT),
                ),
            ),
        )
        // build is index 1 -> 2 + 1 = 3
        assertEquals(TimelineInitialScrollTarget.Item(3), resolveInitialTimelineScrollTarget(stuckRoundFallback))

        val betweenStepsLastExecuted = buildTaskView(
            status = TaskStatus.RUNNING,
            stepSummaries = listOf(
                TaskStepSummary("plan", "plan", StepState.DONE, rounds = 1),
                TaskStepSummary("build", "build", StepState.DONE, rounds = 2),
                TaskStepSummary("test", "test", StepState.NOT_REACHED, rounds = 0),
                TaskStepSummary("ship", "ship", StepState.NOT_REACHED, rounds = 0),
            ),
            rounds = listOf(
                RoundView(id = "r1", stepId = "plan", n = 1, state = RoundState.DONE),
                RoundView(id = "r2", stepId = "build", n = 1, state = RoundState.DONE),
            ),
        )
        // Last executed step is build (index 1) -> 2 + 1 = 3
        assertEquals(TimelineInitialScrollTarget.Item(3), resolveInitialTimelineScrollTarget(betweenStepsLastExecuted))
    }

    @Test
    fun `running task with no rounds uses waiting step, summary at, notes bottom, or top`() {
        val waitingStep = buildTaskView(
            status = TaskStatus.RUNNING,
            stepSummaries = listOf(
                TaskStepSummary("plan", "plan", StepState.NOT_REACHED),
                TaskStepSummary("build", "build", StepState.WAITING),
            ),
        )
        assertEquals(TimelineInitialScrollTarget.Item(3), resolveInitialTimelineScrollTarget(waitingStep))

        val atFallback = buildTaskView(
            status = TaskStatus.RUNNING,
            at = 2,
        )
        assertEquals(TimelineInitialScrollTarget.Item(4), resolveInitialTimelineScrollTarget(atFallback))

        val notesOnly = buildTaskView(
            status = TaskStatus.RUNNING,
            notes = listOf(TaskNote(at = 1.0, text = "Added context")),
        )
        assertEquals(TimelineInitialScrollTarget.Bottom, resolveInitialTimelineScrollTarget(notesOnly))

        val brandNewNoProgress = buildTaskView(status = TaskStatus.RUNNING)
        assertEquals(TimelineInitialScrollTarget.Top, resolveInitialTimelineScrollTarget(brandNewNoProgress))

        val emptyStepsWithNotes = buildTaskView(
            status = TaskStatus.RUNNING,
            stepIds = emptyList(),
            notes = listOf(TaskNote(at = 1.0, text = "Note")),
        )
        assertEquals(TimelineInitialScrollTarget.Bottom, resolveInitialTimelineScrollTarget(emptyStepsWithNotes))
    }

    // ------------------------------------------------------------------------
    // computeTimelineTargetRevealDeltaPx tests
    // ------------------------------------------------------------------------

    @Test
    fun `computeTimelineTargetRevealDeltaPx reveals bottom-clipped and tall cards above dock`() {
        // Normal card completely visible above dock -> 0 delta.
        assertEquals(
            0,
            computeTimelineTargetRevealDeltaPx(itemOffsetPx = 0, itemSizePx = 280, visibleBottomPx = 560),
        )

        // Bottom-clamped card whose tail sits behind the bottom dock -> exact overflow.
        assertEquals(
            174,
            computeTimelineTargetRevealDeltaPx(itemOffsetPx = 484, itemSizePx = 250, visibleBottomPx = 560),
        )

        // Single tall multi-round step card taller than viewport -> scrolls down to show latest round.
        assertEquals(
            240,
            computeTimelineTargetRevealDeltaPx(itemOffsetPx = 0, itemSizePx = 800, visibleBottomPx = 560),
        )

        // Non-positive dimensions never return negative or bogus deltas.
        assertEquals(0, computeTimelineTargetRevealDeltaPx(itemOffsetPx = 100, itemSizePx = 0, visibleBottomPx = 560))
        assertEquals(0, computeTimelineTargetRevealDeltaPx(itemOffsetPx = 100, itemSizePx = 250, visibleBottomPx = 0))
    }

    // ------------------------------------------------------------------------
    // TaskTimelineKeys uniqueness & index alignment tests (#377)
    // ------------------------------------------------------------------------

    @Test
    fun `TaskTimelineKeys keeps LazyColumn keys strictly unique when steps reuse static names like brief`() {
        val view = buildTaskView(
            status = TaskStatus.RUNNING,
            stepIds = listOf(
                "brief",
                "deliverables",
                "steps_head",
                "notes_head",
                "note_0",
                "section:brief",
                "note:0",
                "brief",
                "",
            ),
            deliverables = listOf(TaskDeliveryEntry.Deliverable.File(title = "Spec", path = "spec.md")),
            notes = listOf(
                TaskNote(at = 1.0, text = "First note"),
                TaskNote(at = 2.0, text = "Second note"),
            ),
        )

        val keys = TaskTimelineKeys.allKeysFor(view)
        // brief + deliverables + steps_head + 9 steps + notes_head + 2 notes + bottom_spacer = 16
        assertEquals(16, keys.size)
        assertEquals(keys.size, keys.toSet().size)
        assertEquals(TaskTimelineKeys.BRIEF, keys[0])
        assertEquals(TaskTimelineKeys.DELIVERABLES, keys[1])
        assertEquals(TaskTimelineKeys.STEPS_HEAD, keys[2])
        assertEquals("step:brief", keys[3])
        assertEquals("step:brief#2", keys[10])
        assertEquals(TaskTimelineKeys.NOTES_HEAD, keys[12])
        assertEquals("note:0", keys[13])
        assertEquals("note:1", keys[14])
        assertEquals(TaskTimelineKeys.BOTTOM_SPACER, keys[15])
    }

    @Test
    fun `TaskTimelineKeys item indices stay aligned with resolveInitialTimelineScrollTarget`() {
        val withoutDeliverables = buildTaskView(
            status = TaskStatus.RUNNING,
            stepIds = listOf("brief", "design", "build"),
            stepSummaries = listOf(
                TaskStepSummary("brief", "Brief", StepState.DONE, rounds = 1),
                TaskStepSummary("design", "Design", StepState.RUNNING, rounds = 1),
                TaskStepSummary("build", "Build", StepState.NOT_REACHED, rounds = 0),
            ),
        )
        val targetNoDeliv = resolveInitialTimelineScrollTarget(withoutDeliverables) as TimelineInitialScrollTarget.Item
        val keysNoDeliv = TaskTimelineKeys.allKeysFor(withoutDeliverables)
        assertEquals("step:design", keysNoDeliv[targetNoDeliv.index])

        val withDeliverables = withoutDeliverables.copy(
            deliverables = listOf(TaskDeliveryEntry.Deliverable.PullRequest("https://example.com/pr/377")),
        )
        val targetWithDeliv = resolveInitialTimelineScrollTarget(withDeliverables) as TimelineInitialScrollTarget.Item
        val keysWithDeliv = TaskTimelineKeys.allKeysFor(withDeliverables)
        assertEquals("step:design", keysWithDeliv[targetWithDeliv.index])

        val withKept = withDeliverables.copy(
            keptWorktrees = listOf(TaskKeptWorktree(lane = "l2", path = "/w/2", branch = "kettu/x-2")),
        )
        val targetWithKept = resolveInitialTimelineScrollTarget(withKept) as TimelineInitialScrollTarget.Item
        assertEquals("step:design", TaskTimelineKeys.allKeysFor(withKept)[targetWithKept.index])

        val briefRunning = buildTaskView(
            status = TaskStatus.RUNNING,
            stepIds = listOf("brief", "build"),
            stepSummaries = listOf(
                TaskStepSummary("brief", "Brief", StepState.RUNNING, rounds = 1),
                TaskStepSummary("build", "Build", StepState.NOT_REACHED, rounds = 0),
            ),
        )
        val targetBrief = resolveInitialTimelineScrollTarget(briefRunning) as TimelineInitialScrollTarget.Item
        val keysBrief = TaskTimelineKeys.allKeysFor(briefRunning)
        assertEquals("step:brief", keysBrief[targetBrief.index])
    }

    // ------------------------------------------------------------------------
    // Review dock: which waiting step it shows, and whether a document opens
    // ------------------------------------------------------------------------

    @Test
    fun `dock stays on its step while other steps are answered or start waiting`() {
        val build = TaskNeed.Review("build", "r-build-1")
        val guide = TaskNeed.Review("guide", "r-guide-1")
        val ship = TaskNeed.Person("ship", "r-ship-1")

        // Nothing shown yet: the first one that waits.
        assertEquals(build, shownTaskNeed(listOf(build, guide), null))
        // An earlier step answered elsewhere, or a new one ahead of it, does not move the dock.
        assertEquals(guide, shownTaskNeed(listOf(build, guide), taskNeedKey(guide)))
        assertEquals(guide, shownTaskNeed(listOf(guide, ship), taskNeedKey(guide)))
        assertEquals(guide, shownTaskNeed(listOf(build, guide, ship), taskNeedKey(guide)))
        // Once the shown step is answered: the first one that still waits, or none.
        assertEquals(build, shownTaskNeed(listOf(build, ship), taskNeedKey(guide)))
        assertNull(shownTaskNeed(emptyList(), taskNeedKey(guide)))
        // A later round of the same step is a new review, not the one that was shown.
        val guideAgain = TaskNeed.Review("guide", "r-guide-2")
        assertEquals(build, shownTaskNeed(listOf(build, guideAgain), taskNeedKey(guide)))
    }

    @Test
    fun `review offers a document only when its own round handed one in`() {
        val noteOnly = RoundView(id = "r-1", stepId = "plan", n = 1, state = RoundState.REVIEWING, note = "Done")
        val withDocument = RoundView(
            id = "r-2",
            stepId = "plan",
            n = 2,
            state = RoundState.REVIEWING,
            document = HandedDocument(artifactId = "doc-1", version = 1, title = "Plan"),
        )
        val rounds = listOf(noteOnly, withDocument)

        assertFalse(taskReviewHasDocument(TaskNeed.Review("plan", "r-1"), rounds))
        assertTrue(taskReviewHasDocument(TaskNeed.Review("plan", "r-2"), rounds))
        assertFalse(taskReviewHasDocument(TaskNeed.Review("plan", "r-gone"), rounds))
    }
}
