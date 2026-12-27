package cn.sparkon.tutti.system

import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test
import cn.sparkon.tutti.app.KettuStrings
import sh.kettu.kit.model.LastTurn
import sh.kettu.kit.model.PlanItem
import sh.kettu.kit.model.PlanProgress
import sh.kettu.kit.model.SessionStatus
import sh.kettu.kit.push.HostAttention
import sh.kettu.kit.push.NotificationChoices

class LiveUpdatesControllerTest {

    private inline fun withLocale(locale: String, block: () -> Unit) {
        val previous = KettuStrings.currentLocale
        KettuStrings.currentLocale = locale
        try {
            block()
        } finally {
            KettuStrings.currentLocale = previous
        }
    }

    private fun snapshot(
        hostId: String = "host-1",
        hostName: String = "MacBook Pro",
        sessionId: String,
        agentId: String = "claude-code~main",
        agentName: String? = "Claude Code",
        title: String? = "Session $sessionId",
        status: SessionStatus = SessionStatus.RUNNING,
        permissionCount: Int = 0,
        turnStartedAtMs: Long? = 1_000L,
        plan: PlanProgress? = null,
        choices: NotificationChoices = NotificationChoices(),
        pendingApproval: LivePendingApproval? = null,
    ) = LiveSessionSnapshot(
        hostId = hostId,
        hostName = hostName,
        sessionId = sessionId,
        agentId = agentId,
        agentName = agentName,
        title = title,
        status = status,
        permissionCount = permissionCount,
        turnStartedAtMs = turnStartedAtMs,
        plan = plan,
        choices = choices,
        pendingApproval = pendingApproval,
    )

    @Test
    fun `single active running session preserves ProgressStyle, lead plan chip, and Chronometer yield`() {
        val reducer = LiveUpdateReducer()
        withLocale("en") {
            val withPlan = reducer.reduce(
                sessions = listOf(
                    snapshot(
                        sessionId = "s-1",
                        title = "Fix OAuth callback race",
                        plan = PlanProgress(
                            done = 0,
                            total = 3,
                            current = PlanProgress.Step(index = 0, text = "Inspect callback state"),
                        ),
                    ),
                ),
                appInForeground = false,
                showLockScreenDetails = true,
                nowMs = 5_000L,
            )
            val content = buildLiveUpdateContent(withPlan, nowMs = 5_000L)
            assertEquals(LiveActiveNotificationStyle.PROGRESS, resolveLiveActiveNotificationStyle(withPlan))
            assertFalse(shouldUseBrandIconFallback(withPlan))
            assertEquals("Fix OAuth callback race", content.title)
            assertEquals("Step 1/3 · Inspect callback state", content.body)
            assertEquals("Step 1/3 · Inspect callback state", content.expandedBody)
            assertEquals("Claude Code · MacBook Pro", content.subText)
            assertEquals("1/3", content.chipText)
            assertEquals(LiveNotificationActionsSpec.None, resolveLiveNotificationActions(withPlan))

            val progressBar = resolveLiveProgressBarSpec(withPlan) as LiveProgressBarSpec.Segmented
            assertEquals(
                listOf(
                    LiveProgressSegmentKind.ACTIVE,
                    LiveProgressSegmentKind.PENDING,
                    LiveProgressSegmentKind.PENDING,
                ),
                progressBar.segments,
            )

            // Without a plan, single running session omits the progress bar and yields the capsule chip to native Chronometer.
            val noPlan = reducer.reduce(
                sessions = listOf(snapshot(sessionId = "s-2", title = "Audit logs", plan = null)),
                appInForeground = false,
                showLockScreenDetails = true,
                nowMs = 6_000L,
            )
            assertEquals(LiveActiveNotificationStyle.BIG_TEXT, resolveLiveActiveNotificationStyle(noPlan))
            assertNull(resolveLiveProgressBarSpec(noPlan))
            assertNull(buildLiveShortCriticalChip(noPlan, nowMs = 6_000L))
            assertEquals(LiveNotificationActionsSpec.None, resolveLiveNotificationActions(noPlan))
        }
    }

    @Test
    fun `two active running sessions switch to BigTextStyle, list both titles, and prioritize multi-run chip over lead plan`() {
        val reducer = LiveUpdateReducer()
        val sessions = listOf(
            snapshot(
                sessionId = "s-1",
                agentId = "claude-code~main",
                title = "Fix OAuth callback race",
                turnStartedAtMs = 1_000L,
                plan = PlanProgress(
                    done = 0,
                    total = 3,
                    current = PlanProgress.Step(index = 0, text = "Reproduce timeout"),
                ),
            ),
            snapshot(
                sessionId = "s-2",
                agentId = "claude-code~work",
                title = "Refactor SQLite parser",
                turnStartedAtMs = 2_000L,
                plan = PlanProgress(done = 1, total = 3),
            ),
        )
        val state = reducer.reduce(
            sessions = sessions,
            appInForeground = false,
            showLockScreenDetails = true,
            nowMs = 5_000L,
        )

        assertEquals(LiveActiveNotificationStyle.BIG_TEXT, resolveLiveActiveNotificationStyle(state))
        assertFalse(shouldUseBrandIconFallback(state))
        assertEquals(LiveNotificationActionsSpec.OpenOverview, resolveLiveNotificationActions(state))

        withLocale("en") {
            val content = buildLiveUpdateContent(state, nowMs = 5_000L)
            assertEquals("2 sessions running", content.title)
            assertEquals("2 run", content.chipText)
            assertEquals("Fix OAuth callback race · Refactor SQLite parser", content.body)
            assertEquals(
                "• Fix OAuth callback race · 1/3 · Reproduce timeout\n• Refactor SQLite parser · 2/3",
                content.expandedBody,
            )
            assertEquals("Claude Code · MacBook Pro", content.subText)
            assertEquals("Open overview", resolveOverviewActionLabel(state))
        }

        withLocale("zh-CN") {
            val content = buildLiveUpdateContent(state, nowMs = 5_000L)
            assertEquals("2 个会话运行中", content.title)
            assertEquals("2运行中", content.chipText)
            assertEquals("Fix OAuth callback race · Refactor SQLite parser", content.body)
            assertEquals(
                "• Fix OAuth callback race · 1/3 · Reproduce timeout\n• Refactor SQLite parser · 2/3",
                content.expandedBody,
            )
            assertEquals("打开总览", resolveOverviewActionLabel(state))
        }
    }

    @Test
    fun `three and five active running sessions bound expanded list to 3 items plus overflow line`() {
        val reducer = LiveUpdateReducer()
        val fiveSessions = listOf(
            snapshot(
                hostId = "h1",
                hostName = "MacBook Pro",
                sessionId = "s-1",
                agentId = "claude-code",
                title = "Auth fix",
                turnStartedAtMs = 1_000L,
                plan = PlanProgress(done = 0, total = 3),
            ),
            snapshot(
                hostId = "h2",
                hostName = "build-box",
                sessionId = "s-2",
                agentId = "codex",
                agentName = "Codex",
                title = "Test cleanup",
                turnStartedAtMs = 2_000L,
                plan = PlanProgress(done = 1, total = 3),
            ),
            snapshot(
                hostId = "h1",
                hostName = "MacBook Pro",
                sessionId = "s-3",
                agentId = "claude-code",
                title = "Build docs",
                turnStartedAtMs = 3_000L,
            ),
            snapshot(
                hostId = "h2",
                hostName = "build-box",
                sessionId = "s-4",
                agentId = "codex",
                agentName = "Codex",
                title = "Lint check",
                turnStartedAtMs = 4_000L,
            ),
            snapshot(
                hostId = "h1",
                hostName = "MacBook Pro",
                sessionId = "s-5",
                agentId = "claude-code",
                title = "Release notes",
                turnStartedAtMs = 5_000L,
            ),
        )

        // Exactly 3 sessions: all 3 listed in expandedBody with no overflow line; collapsed previews 2 + overflow.
        val threeState = reducer.reduce(
            sessions = fiveSessions.take(3),
            appInForeground = false,
            showLockScreenDetails = true,
            nowMs = 6_000L,
        )
        assertTrue(shouldUseBrandIconFallback(threeState))
        withLocale("en") {
            val content = buildLiveUpdateContent(threeState, nowMs = 6_000L)
            assertEquals("3 sessions running", content.title)
            assertEquals("3 run", content.chipText)
            assertEquals("2 computers", content.subText)
            assertEquals("Auth fix · Test cleanup · +1 more", content.body)
            assertEquals(
                listOf(
                    "• Auth fix · 1/3",
                    "• Test cleanup · 2/3",
                    "• Build docs · Working…",
                ),
                content.expandedBody.lines(),
            )
        }

        // 5 sessions: expandedBody caps at 3 items and appends a "+2 more" / "另有 2 个" overflow line.
        val fiveState = reducer.reduce(
            sessions = fiveSessions,
            appInForeground = false,
            showLockScreenDetails = true,
            nowMs = 7_000L,
        )
        withLocale("en") {
            val content = buildLiveUpdateContent(fiveState, nowMs = 7_000L)
            assertEquals("5 sessions running", content.title)
            assertEquals("5 run", content.chipText)
            assertEquals("Auth fix · Test cleanup · +3 more", content.body)
            assertEquals(
                listOf(
                    "• Auth fix · 1/3",
                    "• Test cleanup · 2/3",
                    "• Build docs · Working…",
                    "+2 more",
                ),
                content.expandedBody.lines(),
            )
            assertFalse(content.expandedBody.contains("Lint check"))
            assertFalse(content.expandedBody.contains("Release notes"))
        }
        withLocale("zh-CN") {
            val content = buildLiveUpdateContent(fiveState, nowMs = 7_000L)
            assertEquals("5 个会话运行中", content.title)
            assertEquals("5运行中", content.chipText)
            assertEquals("2 台电脑", content.subText)
            assertEquals("Auth fix · Test cleanup · 另有 3 个", content.body)
            assertEquals(
                listOf(
                    "• Auth fix · 1/3",
                    "• Test cleanup · 2/3",
                    "• Build docs · 工作中…",
                    "另有 2 个",
                ),
                content.expandedBody.lines(),
            )
        }
    }

    @Test
    fun `mixed waiting and running sessions show combined title, prioritize approval chip, and list waiting first`() {
        val reducer = LiveUpdateReducer()
        val waitingSession = snapshot(
            sessionId = "s-wait",
            agentId = "codex",
            agentName = "Codex",
            title = "Deploy script",
            status = SessionStatus.AWAITING_PERMISSION,
            permissionCount = 1,
            turnStartedAtMs = 1_000L,
            pendingApproval = LivePendingApproval(
                allowOnce = HostAttention.AllowOnce(requestId = "req-1", optionId = "allow"),
                summary = "pnpm deploy",
            ),
        )
        val runningA = snapshot(
            sessionId = "s-r1",
            agentId = "claude-code",
            title = "Auth fix",
            turnStartedAtMs = 2_000L,
            plan = PlanProgress(done = 0, total = 3),
        )
        val runningB = snapshot(
            sessionId = "s-r2",
            agentId = "claude-code",
            title = "Test cleanup",
            turnStartedAtMs = 3_000L,
        )

        val oneWaitTwoRun = reducer.reduce(
            sessions = listOf(waitingSession, runningA, runningB),
            appInForeground = false,
            showLockScreenDetails = true,
            nowMs = 5_000L,
        )
        assertEquals(LiveActiveNotificationStyle.BIG_TEXT, resolveLiveActiveNotificationStyle(oneWaitTwoRun))
        assertTrue(shouldUseBrandIconFallback(oneWaitTwoRun))
        val actions = resolveLiveNotificationActions(oneWaitTwoRun) as LiveNotificationActionsSpec.Approval
        assertTrue(actions.allowOnceEnabled)
        assertFalse(actions.openOverviewEnabled)

        withLocale("zh-CN") {
            val content = buildLiveUpdateContent(oneWaitTwoRun, nowMs = 5_000L)
            assertEquals("1 个等你 · 2 运行中", content.title)
            assertEquals("待审批", content.chipText)
            assertEquals("Deploy script · pnpm deploy", content.body)
            assertEquals(
                listOf(
                    "• Deploy script · 待审批 · pnpm deploy",
                    "• Auth fix · 1/3",
                    "• Test cleanup · 工作中…",
                ),
                content.expandedBody.lines(),
            )
        }
        withLocale("en") {
            val content = buildLiveUpdateContent(oneWaitTwoRun, nowMs = 5_000L)
            assertEquals("1 needs you · 2 running", content.title)
            assertEquals("Needs OK", content.chipText)
            assertEquals(
                listOf(
                    "• Deploy script · Needs OK · pnpm deploy",
                    "• Auth fix · 1/3",
                    "• Test cleanup · Working…",
                ),
                content.expandedBody.lines(),
            )
        }

        // A longer request is not cut in the list, where Allow once stands beside it.
        val longer = oneWaitTwoRun.copy(leadApprovalSummary = "Wants to run " + "x".repeat(60))
        assertTrue(longer.leadApprovalSummary!! in buildLiveUpdateContent(longer, nowMs = 5_000L).expandedBody)
        assertTrue((resolveLiveNotificationActions(longer) as LiveNotificationActionsSpec.Approval).allowOnceEnabled)

        // 2 waiting requests + 1 running -> chip escalates to "2待批" / "2 wait" and includes View all requests.
        val twoWaitOneRun = reducer.reduce(
            sessions = listOf(waitingSession.copy(permissionCount = 2), runningA),
            appInForeground = false,
            showLockScreenDetails = true,
            nowMs = 6_000L,
        )
        val multiWaitActions = resolveLiveNotificationActions(twoWaitOneRun) as LiveNotificationActionsSpec.Approval
        assertTrue(multiWaitActions.openOverviewEnabled)
        withLocale("zh-CN") {
            val content = buildLiveUpdateContent(twoWaitOneRun, nowMs = 6_000L)
            assertEquals("2 个等你 · 1 运行中", content.title)
            assertEquals("2待批", content.chipText)
            assertEquals("打开总览", resolveOverviewActionLabel(twoWaitOneRun))
        }
        withLocale("en") {
            val content = buildLiveUpdateContent(twoWaitOneRun, nowMs = 6_000L)
            assertEquals("2 need you · 1 running", content.title)
            assertEquals("2 wait", content.chipText)
            assertEquals("View all requests", resolveOverviewActionLabel(twoWaitOneRun))
        }
    }

    @Test
    fun `redacted notifications use the installed app label without exposing the private session`() {
        val reducer = LiveUpdateReducer()
        val sessions = listOf(
            snapshot(sessionId = "one", title = "Hidden name", turnStartedAtMs = 1_000L),
            snapshot(sessionId = "two", title = "Other project", turnStartedAtMs = 2_000L),
        )
        fun render(items: List<LiveSessionSnapshot>): LiveUpdateRenderedContent {
            val state = reducer.reduce(items, appInForeground = false, showLockScreenDetails = false, nowMs = 5_000L)
            assertTrue(state.redacted)
            assertEquals(LiveNotificationActionsSpec.None, resolveLiveNotificationActions(state))
            return buildLiveUpdateContent(state, nowMs = 5_000L, appName = "Tutti")
        }
        withLocale("en") {
            val running = render(sessions)
            assertEquals("Tap to view in Tutti", running.redactedBody)
            assertEquals(running.redactedBody, running.expandedBody)
            assertEquals("2 sessions running", running.title)
        }
        withLocale("zh-CN") {
            val waiting = render(listOf(sessions[0].copy(status = SessionStatus.AWAITING_PERMISSION, permissionCount = 1), sessions[1]))
            assertEquals("点击在 Tutti 中回复", waiting.redactedBody)
            assertEquals(waiting.redactedBody, waiting.body)
            assertEquals(waiting.redactedBody, waiting.expandedBody)
            assertNull(waiting.subText)
        }
    }

    @Test
    fun `lock screen privacy redaction hides titles and actions while preserving aggregate counts`() {
        val reducer = LiveUpdateReducer()
        val runningSessions = listOf(
            snapshot(sessionId = "s-1", title = "Secret refactor", turnStartedAtMs = 1_000L, plan = PlanProgress(1, 3)),
            snapshot(sessionId = "s-2", title = "Private key rotation", turnStartedAtMs = 2_000L),
        )
        val redactedRunning = reducer.reduce(
            sessions = runningSessions,
            appInForeground = false,
            showLockScreenDetails = false,
            nowMs = 5_000L,
        )
        assertTrue(redactedRunning.redacted)
        assertTrue(shouldUseBrandIconFallback(redactedRunning))
        assertEquals(LiveActiveNotificationStyle.BIG_TEXT, resolveLiveActiveNotificationStyle(redactedRunning))
        assertEquals(LiveNotificationActionsSpec.None, resolveLiveNotificationActions(redactedRunning))

        withLocale("zh-CN") {
            val content = buildLiveUpdateContent(redactedRunning, nowMs = 5_000L)
            assertEquals("2 个会话运行中", content.title)
            assertEquals("2 个会话运行中", content.redactedTitle)
            assertEquals("轻点在 Kettu 中查看", content.body)
            assertEquals("轻点在 Kettu 中查看", content.expandedBody)
            assertEquals("轻点在 Kettu 中查看", content.redactedBody)
            assertEquals("2运行中", content.chipText)
            assertNull(content.subText)
            assertFalse(content.expandedBody.contains("Secret"))
            assertFalse(content.expandedBody.contains("Private"))
        }
        withLocale("en") {
            val content = buildLiveUpdateContent(redactedRunning, nowMs = 5_000L)
            assertEquals("2 sessions running", content.title)
            assertEquals("Tap to view in Kettu", content.body)
            assertEquals("Tap to view in Kettu", content.expandedBody)
            assertEquals("2 run", content.chipText)
            assertNull(content.subText)
        }

        // Mixed waiting + running redacted.
        val redactedMixed = reducer.reduce(
            sessions = listOf(
                runningSessions[0].copy(
                    status = SessionStatus.AWAITING_PERMISSION,
                    permissionCount = 1,
                    pendingApproval = LivePendingApproval(
                        allowOnce = HostAttention.AllowOnce(requestId = "req-secret", optionId = "allow"),
                        summary = "cat /etc/shadow",
                    ),
                ),
                runningSessions[1],
            ),
            appInForeground = false,
            showLockScreenDetails = false,
            nowMs = 6_000L,
        )
        assertEquals(LiveNotificationActionsSpec.None, resolveLiveNotificationActions(redactedMixed))
        withLocale("zh-CN") {
            val content = buildLiveUpdateContent(redactedMixed, nowMs = 6_000L)
            assertEquals("1 个等你 · 1 运行中", content.title)
            assertEquals("点击在 Kettu 中回复", content.body)
            assertEquals("1待批", content.chipText)
            assertFalse(content.expandedBody.contains("shadow"))
            assertFalse(content.expandedBody.contains("Secret"))
        }
    }

    @Test
    fun `partial per-host redaction masks private host session without leaking title or plan`() {
        val reducer = LiveUpdateReducer()
        val state = reducer.reduce(
            sessions = listOf(
                snapshot(
                    hostId = "h-pub",
                    hostName = "Studio",
                    sessionId = "s-pub",
                    title = "Public task",
                    turnStartedAtMs = 1_000L,
                    plan = PlanProgress(done = 1, total = 3),
                    choices = NotificationChoices(details = true),
                ),
                snapshot(
                    hostId = "h-priv",
                    hostName = "Work Mac",
                    sessionId = "s-priv",
                    title = "Confidential audit",
                    turnStartedAtMs = 2_000L,
                    plan = PlanProgress(done = 2, total = 4),
                    choices = NotificationChoices(details = false),
                ),
            ),
            appInForeground = false,
            showLockScreenDetails = true,
            nowMs = 5_000L,
        )
        assertFalse(state.redacted)
        assertTrue(shouldUseBrandIconFallback(state))

        withLocale("en") {
            val content = buildLiveUpdateContent(state, nowMs = 5_000L)
            assertEquals("2 sessions running", content.title)
            assertEquals("Public task · Work Mac", content.body)
            assertEquals(
                listOf(
                    "• Public task · 2/3",
                    "• Work Mac · Session running",
                ),
                content.expandedBody.lines(),
            )
            assertFalse(content.body.contains("Confidential"))
            assertFalse(content.expandedBody.contains("Confidential"))
            assertFalse(content.expandedBody.contains("2/4"))
            assertFalse(content.expandedBody.contains("3/4"))
        }
    }

    @Test
    fun `multi-session state without activeItems falls back cleanly to non-blank lead summary`() {
        val synthetic = LiveUpdateState(
            phase = LiveUpdatePhase.RUNNING,
            leadHostName = "MacBook Pro",
            leadTitle = "Fix build",
            leadPlan = PlanProgress(done = 1, total = 4),
            runningSessionCount = 2,
            totalActiveCount = 2,
            activeItems = emptyList(),
        )
        withLocale("en") {
            val content = buildLiveUpdateContent(synthetic, nowMs = 5_000L)
            assertEquals("2 sessions running", content.title)
            assertEquals("2 run", content.chipText)
            assertTrue(content.body.contains("Fix build"))
            assertTrue(content.expandedBody.contains("Fix build"))
            assertTrue(content.body.contains("Step 2/4"))
        }
    }

    @Test
    fun `single session plan step stays consistent across collapsed chip and expanded body from 0 of 6 to 6 of 6`() {
        val reducer = LiveUpdateReducer()

        // 0/6 starting with step text -> both chip and body report step 1/6.
        val startingWithText = reducer.reduce(
            sessions = listOf(
                snapshot(
                    sessionId = "s-plan",
                    agentId = "codex~main",
                    agentName = "Codex",
                    title = "Export pipeline verification",
                    plan = PlanProgress(
                        done = 0,
                        total = 6,
                        current = PlanProgress.Step(index = 0, text = "Inspect schema"),
                    ),
                ),
            ),
            appInForeground = false,
            showLockScreenDetails = true,
            nowMs = 5_000L,
        )
        withLocale("en") {
            val content = buildLiveUpdateContent(startingWithText, nowMs = 5_000L)
            assertEquals("1/6", content.chipText)
            assertEquals("Step 1/6 · Inspect schema", content.body)
            assertEquals("Step 1/6 · Inspect schema", content.expandedBody)
        }
        withLocale("zh-CN") {
            val content = buildLiveUpdateContent(startingWithText, nowMs = 5_000L)
            assertEquals("1/6", content.chipText)
            assertEquals("第 1/6 步 · Inspect schema", content.body)
            assertEquals("第 1/6 步 · Inspect schema", content.expandedBody)
        }

        // 0/6 starting without step text -> both chip and fallback body report step 1/6.
        val startingNoText = reducer.reduce(
            sessions = listOf(
                snapshot(
                    sessionId = "s-plan",
                    agentId = "codex~main",
                    agentName = "Codex",
                    title = "Export pipeline verification",
                    plan = PlanProgress(done = 0, total = 6),
                ),
            ),
            appInForeground = false,
            showLockScreenDetails = true,
            nowMs = 6_000L,
        )
        withLocale("en") {
            val content = buildLiveUpdateContent(startingNoText, nowMs = 6_000L)
            assertEquals("1/6", content.chipText)
            assertEquals("Step 1/6", content.body)
            assertEquals("Step 1/6", content.expandedBody)
        }
        withLocale("zh-CN") {
            val content = buildLiveUpdateContent(startingNoText, nowMs = 6_000L)
            assertEquals("1/6", content.chipText)
            assertEquals("第 1/6 步", content.body)
            assertEquals("第 1/6 步", content.expandedBody)
        }

        // 4/6 running step 5 (reported android#325 case) -> both chip and body report 5/6.
        val midWithText = reducer.reduce(
            sessions = listOf(
                snapshot(
                    sessionId = "s-plan",
                    agentId = "codex~main",
                    agentName = "Codex",
                    title = "Export pipeline verification",
                    plan = PlanProgress(
                        done = 4,
                        total = 6,
                        current = PlanProgress.Step(index = 4, text = "写路径与导出核验"),
                    ),
                ),
            ),
            appInForeground = false,
            showLockScreenDetails = true,
            nowMs = 7_000L,
        )
        withLocale("zh-CN") {
            val content = buildLiveUpdateContent(midWithText, nowMs = 7_000L)
            assertEquals("5/6", content.chipText)
            assertEquals("第 5/6 步 · 写路径与导出核验", content.body)
            assertEquals("第 5/6 步 · 写路径与导出核验", content.expandedBody)
        }
        withLocale("en") {
            val content = buildLiveUpdateContent(midWithText, nowMs = 7_000L)
            assertEquals("5/6", content.chipText)
            assertEquals("Step 5/6 · 写路径与导出核验", content.body)
            assertEquals("Step 5/6 · 写路径与导出核验", content.expandedBody)
        }
        val midBar = resolveLiveProgressBarSpec(midWithText) as LiveProgressBarSpec.Segmented
        assertEquals(
            listOf(
                LiveProgressSegmentKind.COMPLETED,
                LiveProgressSegmentKind.COMPLETED,
                LiveProgressSegmentKind.COMPLETED,
                LiveProgressSegmentKind.COMPLETED,
                LiveProgressSegmentKind.ACTIVE,
                LiveProgressSegmentKind.PENDING,
            ),
            midBar.segments,
        )

        // 4/6 running step 5 without step text -> fallback body still reports Step 5/6 (not 4/6 steps).
        val midNoText = reducer.reduce(
            sessions = listOf(
                snapshot(
                    sessionId = "s-plan",
                    agentId = "codex~main",
                    agentName = "Codex",
                    title = "Export pipeline verification",
                    plan = PlanProgress(done = 4, total = 6),
                ),
            ),
            appInForeground = false,
            showLockScreenDetails = true,
            nowMs = 8_000L,
        )
        withLocale("zh-CN") {
            val content = buildLiveUpdateContent(midNoText, nowMs = 8_000L)
            assertEquals("5/6", content.chipText)
            assertEquals("第 5/6 步", content.body)
        }
        withLocale("en") {
            val content = buildLiveUpdateContent(midNoText, nowMs = 8_000L)
            assertEquals("5/6", content.chipText)
            assertEquals("Step 5/6", content.body)
        }

        // Redacted single-session RUNNING hides step ratio and step text completely.
        val midRedacted = reducer.reduce(
            sessions = listOf(
                snapshot(
                    sessionId = "s-plan",
                    agentId = "codex~main",
                    agentName = "Codex",
                    title = "Export pipeline verification",
                    plan = PlanProgress(
                        done = 4,
                        total = 6,
                        current = PlanProgress.Step(index = 4, text = "写路径与导出核验"),
                    ),
                ),
            ),
            appInForeground = false,
            showLockScreenDetails = false,
            nowMs = 8_500L,
        )
        withLocale("zh-CN") {
            val content = buildLiveUpdateContent(midRedacted, nowMs = 8_500L)
            assertNull(content.chipText)
            assertFalse(content.body.contains("5/6"))
            assertFalse(content.body.contains("写路径"))
        }

        // 5/6 running final step 6 -> both chip and body report 6/6.
        val lastStep = reducer.reduce(
            sessions = listOf(
                snapshot(
                    sessionId = "s-plan",
                    agentId = "codex~main",
                    agentName = "Codex",
                    title = "Export pipeline verification",
                    plan = PlanProgress(
                        done = 5,
                        total = 6,
                        current = PlanProgress.Step(index = 5, text = "Summarize results"),
                    ),
                ),
            ),
            appInForeground = false,
            showLockScreenDetails = true,
            nowMs = 9_000L,
        )
        withLocale("en") {
            val content = buildLiveUpdateContent(lastStep, nowMs = 9_000L)
            assertEquals("6/6", content.chipText)
            assertEquals("Step 6/6 · Summarize results", content.body)
        }

        // 6/6 finished while still RUNNING (wrapping up) -> omits progress bar, yields chip to Chronometer, and falls back cleanly.
        val wrappedRunning = reducer.reduce(
            sessions = listOf(
                snapshot(
                    sessionId = "s-plan",
                    agentId = "codex~main",
                    agentName = "Codex",
                    title = "Export pipeline verification",
                    plan = PlanProgress(done = 6, total = 6),
                ),
            ),
            appInForeground = false,
            showLockScreenDetails = true,
            nowMs = 10_000L,
        )
        assertNull(resolveLiveActivePlanStep(wrappedRunning.leadPlan, wrappedRunning.leadPlanItems))
        assertNull(resolveLiveProgressBarSpec(wrappedRunning))
        assertEquals(LiveActiveNotificationStyle.BIG_TEXT, resolveLiveActiveNotificationStyle(wrappedRunning))
        withLocale("en") {
            val content = buildLiveUpdateContent(wrappedRunning, nowMs = 10_000L)
            assertNull(content.chipText)
            assertEquals("Working…", content.body)
        }

        // 6/6 finished in DONE phase -> Done chip and explicit Completed 6/6 steps summary.
        val doneState = reducer.reduce(
            sessions = listOf(
                LiveSessionSnapshot(
                    hostId = "host-1",
                    hostName = "MacBook Pro",
                    sessionId = "s-plan",
                    agentId = "codex~main",
                    agentName = "Codex",
                    title = "Export pipeline verification",
                    status = SessionStatus.READY,
                    turnStartedAtMs = 1_000L,
                    plan = PlanProgress(done = 6, total = 6),
                    lastTurn = LastTurn(reason = LastTurn.Reason.END_TURN, endedAt = 11_000.0),
                ),
            ),
            appInForeground = false,
            showLockScreenDetails = true,
            nowMs = 11_500L,
        )
        assertEquals(LiveUpdatePhase.DONE, doneState.phase)
        assertEquals(LiveTerminalBarSpec.FullSuccess, resolveTerminalProgressBarSpec(doneState))
        withLocale("en") {
            val content = buildLiveUpdateContent(doneState, nowMs = 11_500L)
            assertEquals("Done", content.chipText)
            assertEquals("Completed 6/6 steps", content.body)
        }
        withLocale("zh-CN") {
            val content = buildLiveUpdateContent(doneState, nowMs = 11_500L)
            assertEquals("完成", content.chipText)
            assertEquals("已完成 6/6 步", content.body)
        }
    }

    @Test
    fun `resolveLiveActivePlanStep handles single-step, out-of-order, digest items fallback, and bounds`() {
        // Single-step plan (0 done of 1) -> step 1/1.
        val singleStep = resolveLiveActivePlanStep(
            PlanProgress(done = 0, total = 1, current = PlanProgress.Step(index = 0, text = "Apply hotfix")),
        )
        assertEquals(LiveActivePlanStep(stepNumber = 1, total = 1, stepText = "Apply hotfix"), singleStep)
        assertEquals("1/1", singleStep?.ratioLabel)

        // Out-of-order current step index (done = 1, current at index 3 of 6) -> aligns chip and body on 4/6.
        val outOfOrderState = LiveUpdateState(
            phase = LiveUpdatePhase.RUNNING,
            leadKey = "h1:s1",
            leadHostName = "MacBook Pro",
            leadTitle = "Non-sequential plan",
            leadPlan = PlanProgress(
                done = 1,
                total = 6,
                current = PlanProgress.Step(index = 3, text = "Verify exports"),
            ),
            runningSessionCount = 1,
            totalActiveCount = 1,
        )
        withLocale("en") {
            val content = buildLiveUpdateContent(outOfOrderState, nowMs = 5_000L)
            assertEquals("4/6", content.chipText)
            assertEquals("Step 4/6 · Verify exports", content.body)
        }

        // Missing plan.current falls back to matching leadPlanItems IN_PROGRESS index and text.
        val digestFallback = resolveLiveActivePlanStep(
            plan = PlanProgress(done = 1, total = 4, current = null),
            planItems = listOf(
                PlanItem(content = "One", status = PlanItem.Status.COMPLETED),
                PlanItem(content = "Two", status = PlanItem.Status.PENDING),
                PlanItem(content = "Three\nwith newline", status = PlanItem.Status.IN_PROGRESS),
                PlanItem(content = "Four", status = PlanItem.Status.PENDING),
            ),
        )
        assertEquals(LiveActivePlanStep(stepNumber = 3, total = 4, stepText = "Three with newline"), digestFallback)

        // Out-of-bounds current.index and negative done clamp safely to done + 1 within 1..total.
        assertEquals(
            LiveActivePlanStep(stepNumber = 1, total = 3, stepText = "Recover"),
            resolveLiveActivePlanStep(
                PlanProgress(done = -2, total = 3, current = PlanProgress.Step(index = 99, text = "Recover")),
            ),
        )
        assertNull(resolveLiveActivePlanStep(PlanProgress(done = 0, total = 0)))
        assertNull(resolveLiveActivePlanStep(PlanProgress(done = 3, total = 3)))
        assertNull(resolveLiveActivePlanStep(null))
    }

    @Test
    fun `notification title, subText, and step text sanitize multiline whitespace cleanly`() {
        val state = LiveUpdateState(
            phase = LiveUpdatePhase.RUNNING,
            leadKey = "h1:s1",
            leadHostName = "  MacBook\nPro\tM6  ",
            leadAgentName = "Codex\r\nCLI",
            leadTitle = "  Fix OAuth\r\ncallback\t  race\u2028now  ",
            leadPlan = PlanProgress(
                done = 4,
                total = 6,
                current = PlanProgress.Step(index = 4, text = "Write\npath\tand\u2028export check"),
            ),
            runningSessionCount = 1,
            totalActiveCount = 1,
        )
        withLocale("en") {
            val content = buildLiveUpdateContent(state, nowMs = 5_000L)
            assertEquals("Fix OAuth callback race now", content.title)
            assertEquals("Codex CLI · MacBook Pro M6", content.subText)
            assertEquals("5/6", content.chipText)
            assertEquals("Step 5/6 · Write path and export check", content.body)
            assertFalse(content.title.any { it == '\n' || it == '\r' || it == '\t' || it == '\u2028' })
            assertFalse(content.subText.orEmpty().any { it == '\n' || it == '\r' || it == '\t' || it == '\u2028' })
            assertFalse(content.body.any { it == '\n' || it == '\r' || it == '\t' || it == '\u2028' })
        }

        // Whitespace-only title falls back cleanly to Untitled session.
        val blankTitleState = state.copy(leadTitle = " \n\t\r ")
        withLocale("en") {
            assertEquals("Untitled session", buildLiveUpdateContent(blankTitleState, nowMs = 5_000L).title)
        }
        withLocale("zh-CN") {
            assertEquals("未命名会话", buildLiveUpdateContent(blankTitleState, nowMs = 5_000L).title)
        }
    }

    @Test
    fun `progress bar is omitted whenever there is no displayable step progress and restores when steps return`() {
        val reducer = LiveUpdateReducer()

        // 1. Running with no plan -> BigTextStyle, no progress bar.
        val noPlan = reducer.reduce(
            sessions = listOf(snapshot(sessionId = "s-cycle", title = "Run migration", plan = null)),
            appInForeground = false,
            showLockScreenDetails = true,
            nowMs = 1_000L,
        )
        assertNull(resolveLiveProgressBarSpec(noPlan))
        assertEquals(LiveActiveNotificationStyle.BIG_TEXT, resolveLiveActiveNotificationStyle(noPlan))

        // 2. Gains multi-step plan -> switches to ProgressStyle with segmented bar.
        val withPlan = reducer.reduce(
            sessions = listOf(
                snapshot(
                    sessionId = "s-cycle",
                    title = "Run migration",
                    plan = PlanProgress(
                        done = 1,
                        total = 3,
                        current = PlanProgress.Step(index = 1, text = "Apply schema"),
                    ),
                ),
            ),
            appInForeground = false,
            showLockScreenDetails = true,
            nowMs = 2_000L,
        )
        assertTrue(resolveLiveProgressBarSpec(withPlan) is LiveProgressBarSpec.Segmented)
        assertEquals(LiveActiveNotificationStyle.PROGRESS, resolveLiveActiveNotificationStyle(withPlan))

        // 3. Plan disappears while still running -> drops back to BigTextStyle with no progress bar.
        val lostPlan = reducer.reduce(
            sessions = listOf(snapshot(sessionId = "s-cycle", title = "Run migration", plan = null)),
            appInForeground = false,
            showLockScreenDetails = true,
            nowMs = 3_000L,
        )
        assertNull(resolveLiveProgressBarSpec(lostPlan))
        assertEquals(LiveActiveNotificationStyle.BIG_TEXT, resolveLiveActiveNotificationStyle(lostPlan))

        // 4. Plan returns -> restores ProgressStyle with segmented bar.
        val regainedPlan = reducer.reduce(
            sessions = listOf(
                snapshot(
                    sessionId = "s-cycle",
                    title = "Run migration",
                    plan = PlanProgress(
                        done = 0,
                        total = 4,
                        current = PlanProgress.Step(index = 0, text = "Verify rows"),
                    ),
                ),
            ),
            appInForeground = false,
            showLockScreenDetails = true,
            nowMs = 4_000L,
        )
        assertTrue(resolveLiveProgressBarSpec(regainedPlan) is LiveProgressBarSpec.Segmented)
        assertEquals(LiveActiveNotificationStyle.PROGRESS, resolveLiveActiveNotificationStyle(regainedPlan))

        // 5. All steps completed while still wrapping up -> no progress bar.
        val allDoneRunning = reducer.reduce(
            sessions = listOf(
                snapshot(
                    sessionId = "s-cycle",
                    title = "Run migration",
                    plan = PlanProgress(done = 4, total = 4),
                ),
            ),
            appInForeground = false,
            showLockScreenDetails = true,
            nowMs = 5_000L,
        )
        assertNull(resolveLiveProgressBarSpec(allDoneRunning))
        assertEquals(LiveActiveNotificationStyle.BIG_TEXT, resolveLiveActiveNotificationStyle(allDoneRunning))

        // 6. Redacted session with a plan -> no progress bar.
        val redactedWithPlan = reducer.reduce(
            sessions = listOf(
                snapshot(
                    sessionId = "s-cycle",
                    title = "Run migration",
                    plan = PlanProgress(done = 1, total = 4),
                ),
            ),
            appInForeground = false,
            showLockScreenDetails = false,
            nowMs = 6_000L,
        )
        assertNull(resolveLiveProgressBarSpec(redactedWithPlan))
        assertEquals(LiveActiveNotificationStyle.BIG_TEXT, resolveLiveActiveNotificationStyle(redactedWithPlan))

        // 7. Single-step plan -> no segmented/continuous progress bar.
        val oneStep = reducer.reduce(
            sessions = listOf(
                snapshot(
                    sessionId = "s-one",
                    title = "Quick check",
                    plan = PlanProgress(done = 0, total = 1),
                ),
            ),
            appInForeground = false,
            showLockScreenDetails = true,
            nowMs = 7_000L,
        )
        assertNull(resolveLiveProgressBarSpec(oneStep))
        assertEquals(LiveActiveNotificationStyle.BIG_TEXT, resolveLiveActiveNotificationStyle(oneStep))

        // 8. Large multi-step plan (> 12 steps) -> Continuous progress bar.
        val manySteps = reducer.reduce(
            sessions = listOf(
                snapshot(
                    sessionId = "s-many",
                    title = "Batch migrate",
                    plan = PlanProgress(done = 3, total = 15),
                ),
            ),
            appInForeground = false,
            showLockScreenDetails = true,
            nowMs = 8_000L,
        )
        assertEquals(LiveProgressBarSpec.Continuous(total = 15, done = 3), resolveLiveProgressBarSpec(manySteps))
        assertEquals(LiveActiveNotificationStyle.PROGRESS, resolveLiveActiveNotificationStyle(manySteps))

        // 9. Single WAITING without Allow once: omits bar when no plan, keeps bar when step plan exists.
        val waitingNoPlan = LiveUpdateState(
            phase = LiveUpdatePhase.WAITING,
            leadHostId = "h1",
            leadSessionId = "s-wait",
            leadTitle = "Clean workspace",
            leadDenyRequestId = "req-1",
            leadApprovalIsDestructive = true,
            waitingSessionCount = 1,
            waitingRequestCount = 1,
            totalActiveCount = 1,
        )
        assertNull(resolveLiveProgressBarSpec(waitingNoPlan))
        assertEquals(LiveActiveNotificationStyle.BIG_TEXT, resolveLiveActiveNotificationStyle(waitingNoPlan))

        val waitingWithPlan = waitingNoPlan.copy(leadPlan = PlanProgress(done = 1, total = 3))
        assertTrue(resolveLiveProgressBarSpec(waitingWithPlan) is LiveProgressBarSpec.Segmented)
        assertEquals(LiveActiveNotificationStyle.PROGRESS, resolveLiveActiveNotificationStyle(waitingWithPlan))

        // 10. Terminal DONE omits progress bar when no step plan or redacted, keeps FullSuccess for completed plan.
        val doneNoPlan = LiveUpdateState(phase = LiveUpdatePhase.DONE, leadTitle = "Quick question")
        assertNull(resolveTerminalProgressBarSpec(doneNoPlan))

        val doneWithPlanRedacted = LiveUpdateState(
            phase = LiveUpdatePhase.DONE,
            leadTitle = "Run migration",
            leadPlan = PlanProgress(done = 4, total = 4),
            redacted = true,
        )
        assertNull(resolveTerminalProgressBarSpec(doneWithPlanRedacted))

        val doneWithPlan = doneWithPlanRedacted.copy(redacted = false)
        assertEquals(LiveTerminalBarSpec.FullSuccess, resolveTerminalProgressBarSpec(doneWithPlan))

        // 11. Terminal ERROR (including limit reached) has no step progress, so no progress bar.
        val limitError = LiveUpdateState(
            phase = LiveUpdatePhase.ERROR,
            leadTitle = "Run migration",
            limitLabel = "5-hour",
            limitResetsAtMs = 99_000L,
        )
        assertNull(resolveTerminalProgressBarSpec(limitError))
    }
}
