package cn.sparkon.tutti.ui.session

import org.junit.jupiter.api.AfterEach
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.BeforeEach
import org.junit.jupiter.api.Test
import cn.sparkon.tutti.app.KettuStrings
import sh.kettu.kit.model.AgentEntry
import sh.kettu.kit.model.BotWorkRequestEntry
import sh.kettu.kit.model.DecisionCompareMode
import sh.kettu.kit.model.DecisionEntry
import sh.kettu.kit.model.DecisionOption
import sh.kettu.kit.model.DecisionStatus
import sh.kettu.kit.model.DeviceAccessEntry
import sh.kettu.kit.model.PendingPermission
import sh.kettu.kit.model.PendingQuestion
import sh.kettu.kit.model.PermissionKind
import sh.kettu.kit.model.PermissionResult
import sh.kettu.kit.model.StopReason
import sh.kettu.kit.model.ThreadEntry
import sh.kettu.kit.model.ThreadRequest
import sh.kettu.kit.model.ToolEntry
import sh.kettu.kit.model.TurnEndEntry
import sh.kettu.kit.model.UserContent
import sh.kettu.kit.model.UserEntry
import sh.kettu.kit.model.Workflow
import sh.kettu.kit.model.WorkflowSuggestion

class WaitingCardJumpTest {

    private lateinit var prevLocale: String

    @BeforeEach
    fun setUp() {
        prevLocale = KettuStrings.currentLocale
        KettuStrings.currentLocale = "en"
    }

    @AfterEach
    fun tearDown() {
        KettuStrings.currentLocale = prevLocale
    }

    private fun pendingQuestionsTool(id: String): ThreadEntry.Tool = ThreadEntry.Tool(
        ToolEntry(
            id = id,
            title = "ask_user_question",
            permission = PendingPermission(
                requestId = "req-$id",
                questions = listOf(
                    PendingQuestion(
                        question = "Which approach?",
                        header = "Approach",
                    ),
                ),
            ),
        ),
    )

    private fun pendingPermissionTool(id: String): ThreadEntry.Tool = ThreadEntry.Tool(
        ToolEntry(
            id = id,
            title = "run_shell",
            permission = PendingPermission(
                requestId = "req-$id",
                options = listOf(
                    PendingPermission.Option(id = "allow", name = "Allow", kind = PermissionKind.ALLOW_ONCE),
                    PendingPermission.Option(id = "deny", name = "Deny", kind = PermissionKind.REJECT_ONCE),
                ),
            ),
        ),
    )

    private fun pendingPlanTool(id: String): ThreadEntry.Tool = ThreadEntry.Tool(
        ToolEntry(
            id = id,
            title = "plan_approval",
            permission = PendingPermission(
                requestId = "req-$id",
                plan = PendingPermission.Plan(
                    markdown = "# Plan\n1. Fix jump target",
                ),
            ),
        ),
    )

    private fun resolvedTool(id: String): ThreadEntry.Tool = ThreadEntry.Tool(
        ToolEntry(
            id = id,
            title = "run_shell",
            permission = null,
            permissionResult = PermissionResult.Answered(
                optionId = "allow",
                kind = PermissionKind.ALLOW_ONCE,
            ),
        ),
    )

    private fun pendingWorkflowSuggestion(id: String): WorkflowSuggestion = WorkflowSuggestion(
        id = id,
        sessionId = "sess-1",
        workflow = Workflow(name = "Ship fix"),
        task = "Run checks",
        answer = WorkflowSuggestion.Answer.Waiting,
    )

    // ------------------------------------------------------------------------
    // 1. Target lookup: firstWaiting semantics, buried mid-thread, resolved skipped
    // ------------------------------------------------------------------------

    @Test
    fun `findFirstWaitingCardTarget picks first unresolved waiting card among multiple and applies header offset`() {
        val permEntry = pendingPermissionTool("perm-1")
        val questionEntry = pendingQuestionsTool("ask-2")
        val planEntry = pendingPlanTool("plan-3")
        val suggestion = pendingWorkflowSuggestion("wf-4")

        val entries = listOf(
            ThreadEntry.User(UserEntry(id = "u-1", content = listOf(UserContent.Text("Help me")))),
            ThreadEntry.Agent(AgentEntry(id = "a-1", markdown = "Sure, checking files.")),
            permEntry,
            ThreadEntry.Agent(AgentEntry(id = "a-2", markdown = "Intermediate output")),
            questionEntry,
            planEntry,
            ThreadEntry.Agent(AgentEntry(id = "a-3", markdown = "Long trailing output\n".repeat(40))),
        )
        val timeline = groupSessionTimeline(entries = entries, suggestions = listOf(suggestion))
        val pending = entries.mapNotNull { it.toPendingRequest() } + ThreadRequest.WorkflowProposal(suggestion)

        // Without top header.
        val targetNoHeader = findFirstWaitingCardTarget(
            items = timeline,
            pendingRequests = pending,
            headerCount = 0,
        )
        assertEquals("perm-1", targetNoHeader?.entryId)
        assertTrue(targetNoHeader?.request is ThreadRequest.Permission)
        assertEquals(2, targetNoHeader?.timelineIndex)
        assertEquals(2, targetNoHeader?.lazyListIndex)

        // With load-older header present (headerCount = 1).
        val targetWithHeader = findFirstWaitingCardTarget(
            items = timeline,
            pendingRequests = pending,
            headerCount = 1,
        )
        assertEquals("perm-1", targetWithHeader?.entryId)
        assertEquals(2, targetWithHeader?.timelineIndex)
        assertEquals(3, targetWithHeader?.lazyListIndex)

        // Even if pendingRequests is passed out of order (suggestion first), transcript order wins.
        val reorderedTarget = findFirstWaitingCardTarget(
            items = timeline,
            pendingRequests = pending.reversed(),
            headerCount = 1,
        )
        assertEquals("perm-1", reorderedTarget?.entryId)
        assertEquals(3, reorderedTarget?.lazyListIndex)
    }

    @Test
    fun `findFirstWaitingCardTarget locates waiting card buried mid-thread with long trailing items`() {
        val questionEntry = pendingQuestionsTool("ask-mid")
        val entries = listOf(
            ThreadEntry.User(UserEntry(id = "u-1", content = listOf(UserContent.Text("Start")))),
            ThreadEntry.Agent(AgentEntry(id = "a-1", markdown = "Intro")),
            questionEntry,
            ThreadEntry.Tool(ToolEntry(id = "t-after-1", title = "read_file")),
            ThreadEntry.Tool(ToolEntry(id = "t-after-2", title = "search_code")),
            ThreadEntry.Agent(AgentEntry(id = "a-2", markdown = "Trailing paragraph 1")),
            ThreadEntry.Agent(AgentEntry(id = "a-3", markdown = "Trailing paragraph 2")),
            ThreadEntry.TurnEnd(TurnEndEntry(id = "end-1", stopReason = StopReason.END_TURN, durationMs = 1500.0)),
        )
        val timeline = groupSessionTimeline(entries = entries, suggestions = emptyList())
        val pending = entries.mapNotNull { it.toPendingRequest() }

        val target = findFirstWaitingCardTarget(
            items = timeline,
            pendingRequests = pending,
            headerCount = 0,
        )
        assertEquals("ask-mid", target?.entryId)
        assertEquals(2, target?.timelineIndex)
        assertTrue(target!!.timelineIndex < timeline.lastIndex)
    }

    @Test
    fun `findFirstWaitingCardTarget skips resolved cards and non-blocking decisions`() {
        val resolvedPerm = resolvedTool("tool-resolved")
        val resolvedDevice = ThreadEntry.DeviceAccess(
            DeviceAccessEntry(
                id = "dev-resolved",
                deviceId = "dev-1",
                deviceName = "Pixel",
                decision = DeviceAccessEntry.Answer.SESSION,
            ),
        )
        val resolvedDecision = ThreadEntry.Decision(
            DecisionEntry(
                id = "dec-resolved",
                title = "Old decision",
                compare = DecisionCompareMode.SWIPE,
                options = listOf(DecisionOption(id = "a", label = "A")),
                status = DecisionStatus.ANSWERED,
            ),
        )
        val nonBlockingDecision = ThreadEntry.Decision(
            DecisionEntry(
                id = "dec-nonblocking",
                title = "Optional note",
                compare = DecisionCompareMode.SWIPE,
                options = listOf(DecisionOption(id = "a", label = "A")),
                status = DecisionStatus.WAITING,
                blocking = false,
            ),
        )
        val waitingBotWork = ThreadEntry.BotWorkRequest(
            BotWorkRequestEntry(
                id = "bot-work-waiting",
                workSessionId = "work-1",
                toolTitle = "run_shell",
                permission = PendingPermission(requestId = "req-bot-work"),
                permissionResult = null,
            ),
        )
        val entries = listOf(
            resolvedPerm,
            resolvedDevice,
            resolvedDecision,
            nonBlockingDecision,
            waitingBotWork,
            ThreadEntry.Agent(AgentEntry(id = "a-tail", markdown = "Trailing")),
        )
        val timeline = groupSessionTimeline(entries = entries, suggestions = emptyList())
        val pending = entries.mapNotNull { it.toPendingRequest() }

        assertEquals(1, pending.size)
        val target = findFirstWaitingCardTarget(
            items = timeline,
            pendingRequests = pending,
            headerCount = 0,
        )
        assertEquals("bot-work-waiting", target?.entryId)
        assertTrue(target?.request is ThreadRequest.BotWorkRequest)
        assertEquals(4, target?.timelineIndex)
    }

    @Test
    fun `findFirstWaitingCardTarget targets trailing workflow suggestion when no earlier entry waits`() {
        val suggestion = pendingWorkflowSuggestion("wf-only")
        val entries = listOf(
            ThreadEntry.User(UserEntry(id = "u-1", content = listOf(UserContent.Text("Run flow")))),
            resolvedTool("t-done"),
            ThreadEntry.Agent(AgentEntry(id = "a-1", markdown = "Ready to run workflow.")),
        )
        val timeline = groupSessionTimeline(entries = entries, suggestions = listOf(suggestion))
        val pending = listOf(ThreadRequest.WorkflowProposal(suggestion))

        val target = findFirstWaitingCardTarget(
            items = timeline,
            pendingRequests = pending,
            headerCount = 1,
        )
        assertEquals("wf-only", target?.entryId)
        assertEquals(timeline.lastIndex, target?.timelineIndex)
        assertEquals(timeline.lastIndex + 1, target?.lazyListIndex)
    }

    @Test
    fun `findFirstWaitingCardTarget returns null when no waiting items exist or target is absent from timeline`() {
        val entries = listOf(
            ThreadEntry.User(UserEntry(id = "u-1", content = listOf(UserContent.Text("Hello")))),
            resolvedTool("t-done"),
            ThreadEntry.Agent(AgentEntry(id = "a-1", markdown = "All done")),
        )
        val timeline = groupSessionTimeline(entries = entries, suggestions = emptyList())

        assertNull(
            findFirstWaitingCardTarget(
                items = timeline,
                pendingRequests = emptyList(),
                headerCount = 0,
            ),
        )
        val absentRequest = pendingPermissionTool("missing-id").toPendingRequest()!!
        assertNull(
            findFirstWaitingCardTarget(
                items = timeline,
                pendingRequests = listOf(absentRequest),
                headerCount = 0,
            ),
        )
    }

    // ------------------------------------------------------------------------
    // 2. Viewport position & tall-card reveal delta
    // ------------------------------------------------------------------------

    @Test
    fun `resolveWaitingCardViewportPosition classifies above, below, clipped behind composer, and visible cards`() {
        val visible = listOf(
            VisibleTimelineItemBounds(index = 4, offsetPx = -60, sizePx = 200),
            VisibleTimelineItemBounds(index = 5, offsetPx = 140, sizePx = 220),
            VisibleTimelineItemBounds(index = 6, offsetPx = 360, sizePx = 200),
            // Item 7 sits inside afterContentPadding behind the translucent bottom composer tray.
            VisibleTimelineItemBounds(index = 7, offsetPx = 620, sizePx = 240),
        )
        val visibleBottomPx = 600

        assertEquals(
            WaitingCardViewportPosition.ABOVE,
            resolveWaitingCardViewportPosition(targetLazyIndex = 2, visibleItems = visible, visibleBottomPx = visibleBottomPx),
        )
        assertEquals(
            WaitingCardViewportPosition.BELOW,
            resolveWaitingCardViewportPosition(targetLazyIndex = 9, visibleItems = visible, visibleBottomPx = visibleBottomPx),
        )
        assertEquals(
            WaitingCardViewportPosition.VISIBLE,
            resolveWaitingCardViewportPosition(targetLazyIndex = 5, visibleItems = visible, visibleBottomPx = visibleBottomPx),
        )
        // Hidden behind bottom composer tray -> BELOW, not VISIBLE.
        assertEquals(
            WaitingCardViewportPosition.BELOW,
            resolveWaitingCardViewportPosition(targetLazyIndex = 7, visibleItems = visible, visibleBottomPx = visibleBottomPx),
        )
        // Partially clipped behind bottom composer (bottom 680 > 600 + 24) -> BELOW so tapping reveals actions.
        val clippedBottom = listOf(VisibleTimelineItemBounds(index = 6, offsetPx = 430, sizePx = 250))
        assertEquals(
            WaitingCardViewportPosition.BELOW,
            resolveWaitingCardViewportPosition(targetLazyIndex = 6, visibleItems = clippedBottom, visibleBottomPx = visibleBottomPx),
        )
        // Mostly scrolled off the top edge (only 80px of 240px visible) -> ABOVE.
        val mostlyOffTop = listOf(VisibleTimelineItemBounds(index = 4, offsetPx = -160, sizePx = 240))
        assertEquals(
            WaitingCardViewportPosition.ABOVE,
            resolveWaitingCardViewportPosition(targetLazyIndex = 4, visibleItems = mostlyOffTop, visibleBottomPx = visibleBottomPx),
        )
    }

    @Test
    fun `resolveWaitingCardViewportPosition handles over-tall cards cleanly without flicker after jump`() {
        val visibleBottomPx = 600
        // Tall card settled with bottom right above composer (offset -200, size 800, bottom 600) -> VISIBLE.
        assertEquals(
            WaitingCardViewportPosition.VISIBLE,
            resolveWaitingCardViewportPosition(
                targetLazyIndex = 5,
                visibleItems = listOf(VisibleTimelineItemBounds(index = 5, offsetPx = -200, sizePx = 800)),
                visibleBottomPx = visibleBottomPx,
            ),
        )
        // Tall card barely peeking in from the bottom -> BELOW.
        assertEquals(
            WaitingCardViewportPosition.BELOW,
            resolveWaitingCardViewportPosition(
                targetLazyIndex = 5,
                visibleItems = listOf(VisibleTimelineItemBounds(index = 5, offsetPx = 480, sizePx = 800)),
                visibleBottomPx = visibleBottomPx,
            ),
        )
        // Tall card mostly scrolled off above -> ABOVE.
        assertEquals(
            WaitingCardViewportPosition.ABOVE,
            resolveWaitingCardViewportPosition(
                targetLazyIndex = 5,
                visibleItems = listOf(VisibleTimelineItemBounds(index = 5, offsetPx = -650, sizePx = 800)),
                visibleBottomPx = visibleBottomPx,
            ),
        )
    }

    @Test
    fun `computeWaitingCardRevealDeltaPx reveals bottom-clipped and tall cards above bottom tray`() {
        // Fully visible card needs no extra scroll.
        assertEquals(0, computeWaitingCardRevealDeltaPx(itemOffsetPx = 0, itemSizePx = 280, visibleBottomPx = 600))
        // Card whose bottom sits behind composer shifts down by exact overflow.
        assertEquals(120, computeWaitingCardRevealDeltaPx(itemOffsetPx = 470, itemSizePx = 250, visibleBottomPx = 600))
        // Over-tall card scrolled to top (offset 0, size 840) shifts down so action buttons sit right above composer.
        assertEquals(240, computeWaitingCardRevealDeltaPx(itemOffsetPx = 0, itemSizePx = 840, visibleBottomPx = 600))
        // Guard non-positive measurements.
        assertEquals(0, computeWaitingCardRevealDeltaPx(itemOffsetPx = 100, itemSizePx = 0, visibleBottomPx = 600))
        assertEquals(0, computeWaitingCardRevealDeltaPx(itemOffsetPx = 100, itemSizePx = 250, visibleBottomPx = 0))
    }

    // ------------------------------------------------------------------------
    // 3. Jump control resolution & fallback to bottom when no waiting cards
    // ------------------------------------------------------------------------

    @Test
    fun `resolveThreadJumpControl preserves normal scroll-to-bottom when no waiting cards exist`() {
        assertEquals(
            ThreadJumpControl.ScrollToLatest(JumpButtonState.NewBelow),
            resolveThreadJumpControl(
                hasTimelineItems = true,
                isNearBottom = false,
                replyInsteadMode = false,
                hasPendingRequests = false,
                firstWaitingTarget = null,
                targetViewportPosition = null,
                isFirstWaitingDockedAtBottom = false,
                lastTurnFailed = false,
                isRunning = false,
                hasNewBelow = true,
            ),
        )
        assertEquals(
            ThreadJumpControl.Hidden,
            resolveThreadJumpControl(
                hasTimelineItems = true,
                isNearBottom = true,
                replyInsteadMode = false,
                hasPendingRequests = false,
                firstWaitingTarget = null,
                targetViewportPosition = null,
                isFirstWaitingDockedAtBottom = false,
                lastTurnFailed = false,
                isRunning = false,
                hasNewBelow = false,
            ),
        )
    }

    @Test
    fun `resolveThreadJumpControl handles inline Questions card below, visible, and above viewport`() {
        val questionReq = pendingQuestionsTool("ask-1").toPendingRequest()!!
        val target = WaitingCardJumpTarget(
            request = questionReq,
            entryId = "ask-1",
            timelineIndex = 5,
            lazyListIndex = 5,
        )

        // Scrolled up above the inline question card -> WaitingPill BELOW targeting index 5.
        assertEquals(
            ThreadJumpControl.WaitingPill(target = target, direction = WaitingPillDirection.BELOW),
            resolveThreadJumpControl(
                hasTimelineItems = true,
                isNearBottom = false,
                replyInsteadMode = false,
                hasPendingRequests = true,
                firstWaitingTarget = target,
                targetViewportPosition = WaitingCardViewportPosition.BELOW,
                isFirstWaitingDockedAtBottom = false,
                lastTurnFailed = false,
                isRunning = false,
                hasNewBelow = false,
            ),
        )

        // Inline question card is ALREADY VISIBLE mid-thread with trailing output below ->
        // hide misleading waiting pill and fall back to normal jump-to-latest button.
        assertEquals(
            ThreadJumpControl.ScrollToLatest(JumpButtonState.Idle),
            resolveThreadJumpControl(
                hasTimelineItems = true,
                isNearBottom = false,
                replyInsteadMode = false,
                hasPendingRequests = true,
                firstWaitingTarget = target,
                targetViewportPosition = WaitingCardViewportPosition.VISIBLE,
                isFirstWaitingDockedAtBottom = false,
                lastTurnFailed = false,
                isRunning = false,
                hasNewBelow = false,
            ),
        )

        // Inline question card is ABOVE viewport while user is at the bottom (isNearBottom = true) ->
        // still surface WaitingPill ABOVE so the unanswered inline card isn't lost!
        assertEquals(
            ThreadJumpControl.WaitingPill(target = target, direction = WaitingPillDirection.ABOVE),
            resolveThreadJumpControl(
                hasTimelineItems = true,
                isNearBottom = true,
                replyInsteadMode = false,
                hasPendingRequests = true,
                firstWaitingTarget = target,
                targetViewportPosition = WaitingCardViewportPosition.ABOVE,
                isFirstWaitingDockedAtBottom = false,
                lastTurnFailed = false,
                isRunning = false,
                hasNewBelow = false,
            ),
        )
    }

    @Test
    fun `resolveThreadJumpControl avoids hovering over RequestDock at bottom while targeting docked card when scrolled away`() {
        val permReq = pendingPermissionTool("perm-1").toPendingRequest()!!
        val target = WaitingCardJumpTarget(
            request = permReq,
            entryId = "perm-1",
            timelineIndex = 4,
            lazyListIndex = 4,
        )

        // Scrolled up above the permission card -> WaitingPill BELOW targeting index 4.
        assertEquals(
            ThreadJumpControl.WaitingPill(target = target, direction = WaitingPillDirection.BELOW),
            resolveThreadJumpControl(
                hasTimelineItems = true,
                isNearBottom = false,
                replyInsteadMode = false,
                hasPendingRequests = true,
                firstWaitingTarget = target,
                targetViewportPosition = WaitingCardViewportPosition.BELOW,
                isFirstWaitingDockedAtBottom = true,
                lastTurnFailed = false,
                isRunning = false,
                hasNewBelow = false,
            ),
        )

        // At the bottom with RequestDock already visible -> Hidden (do not hover above RequestDock).
        assertEquals(
            ThreadJumpControl.Hidden,
            resolveThreadJumpControl(
                hasTimelineItems = true,
                isNearBottom = true,
                replyInsteadMode = false,
                hasPendingRequests = true,
                firstWaitingTarget = target,
                targetViewportPosition = WaitingCardViewportPosition.ABOVE,
                isFirstWaitingDockedAtBottom = true,
                lastTurnFailed = false,
                isRunning = false,
                hasNewBelow = false,
            ),
        )

        // In replyInsteadMode -> fall back to circular SessionJumpButton(Waiting) when not near bottom.
        assertEquals(
            ThreadJumpControl.ScrollToLatest(JumpButtonState.Waiting),
            resolveThreadJumpControl(
                hasTimelineItems = true,
                isNearBottom = false,
                replyInsteadMode = true,
                hasPendingRequests = true,
                firstWaitingTarget = target,
                targetViewportPosition = WaitingCardViewportPosition.BELOW,
                isFirstWaitingDockedAtBottom = true,
                lastTurnFailed = false,
                isRunning = false,
                hasNewBelow = false,
            ),
        )

        // Pending request missing from timeline items -> fallback WaitingPill(target = null, BELOW).
        assertEquals(
            ThreadJumpControl.WaitingPill(target = null, direction = WaitingPillDirection.BELOW),
            resolveThreadJumpControl(
                hasTimelineItems = true,
                isNearBottom = false,
                replyInsteadMode = false,
                hasPendingRequests = true,
                firstWaitingTarget = null,
                targetViewportPosition = null,
                isFirstWaitingDockedAtBottom = true,
                lastTurnFailed = false,
                isRunning = false,
                hasNewBelow = false,
            ),
        )
    }

    @Test
    fun `waiting pill labels localize cleanly in English and Simplified Chinese`() {
        KettuStrings.currentLocale = "en"
        assertEquals("Waiting below", KettuStrings.t("Waiting below"))
        assertEquals("Waiting above", KettuStrings.t("Waiting above"))

        KettuStrings.currentLocale = "zh-CN"
        assertEquals("请在下方确认", KettuStrings.t("Waiting below"))
        assertEquals("请在上方确认", KettuStrings.t("Waiting above"))
    }
}
