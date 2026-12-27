package cn.sparkon.tutti.system

import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test
import sh.kettu.kit.model.LastTurn
import sh.kettu.kit.model.PlanItem
import sh.kettu.kit.model.PlanProgress
import sh.kettu.kit.model.SessionStatus
import sh.kettu.kit.push.HostAttention
import sh.kettu.kit.push.NotificationChoices

class LiveUpdateReducerTest {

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
        updatedAtMs: Long = 1_500L,
        plan: PlanProgress? = null,
        lastTurn: LastTurn? = null,
        isShowingInForeground: Boolean = false,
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
        updatedAtMs = updatedAtMs,
        plan = plan,
        lastTurn = lastTurn,
        isShowingInForeground = isShowingInForeground,
        choices = choices,
        pendingApproval = pendingApproval,
    )

    @Test
    fun `a running turn counts from when it began by the phone's clock`() {
        val reducer = LiveUpdateReducer()
        fun reduce(offsetMs: Long, nowMs: Long) = reducer.reduce(
            sessions = listOf(snapshot(sessionId = "s-1", turnStartedAtMs = 500_000L).copy(clockOffsetMs = offsetMs)),
            appInForeground = false,
            showLockScreenDetails = true,
            nowMs = nowMs,
        )
        // Before the difference is known, then once it is.
        val before = reduce(offsetMs = 0L, nowMs = 460_000L)
        val after = reduce(offsetMs = -45_000L, nowMs = 461_000L)
        assertEquals(500_000L, before.startedAtMs)
        assertEquals(455_000L, after.startedAtMs)
        assertEquals(455_000L, after.activeItems.single().startedAtMs)
        // It is still the same turn.
        assertEquals(before.digestTurnKey, after.digestTurnKey)
    }

    @Test
    fun `active sessions viewed in foreground stay counted so multi-session shade matches Overview`() {
        val reducer = LiveUpdateReducer()
        val viewed = snapshot(
            sessionId = "s-1",
            title = "Fix OAuth race",
            turnStartedAtMs = 1_000L,
            plan = PlanProgress(done = 0, total = 3),
            isShowingInForeground = true,
        )
        val background = snapshot(
            sessionId = "s-2",
            title = "Refactor parser",
            turnStartedAtMs = 2_000L,
            plan = PlanProgress(done = 1, total = 3),
            isShowingInForeground = false,
        )

        val multiForeground = reducer.reduce(
            sessions = listOf(viewed, background),
            appInForeground = true,
            showLockScreenDetails = true,
            nowMs = 3_000L,
        )
        assertEquals(LiveUpdatePhase.RUNNING, multiForeground.phase)
        assertTrue(multiForeground.isMultiAgent)
        assertEquals(2, multiForeground.runningSessionCount)
        assertEquals(2, multiForeground.totalActiveCount)
        assertEquals(listOf("host-1:s-1", "host-1:s-2"), multiForeground.activeItems.map { it.key })

        // Single active session viewed in foreground also remains active rather than disappearing.
        val singleForeground = reducer.reduce(
            sessions = listOf(viewed),
            appInForeground = true,
            showLockScreenDetails = true,
            nowMs = 4_000L,
        )
        assertEquals(LiveUpdatePhase.RUNNING, singleForeground.phase)
        assertFalse(singleForeground.isMultiAgent)
        assertEquals(1, singleForeground.totalActiveCount)
        assertEquals("host-1:s-1", singleForeground.leadKey)

        // Waiting session viewed in foreground stays counted alongside running sessions.
        val waitingViewed = viewed.copy(
            status = SessionStatus.AWAITING_PERMISSION,
            permissionCount = 1,
            pendingApproval = LivePendingApproval(
                allowOnce = HostAttention.AllowOnce(requestId = "req-1", optionId = "allow"),
                summary = "pnpm test",
            ),
        )
        val mixedForeground = reducer.reduce(
            sessions = listOf(waitingViewed, background),
            appInForeground = true,
            showLockScreenDetails = true,
            nowMs = 5_000L,
        )
        assertEquals(LiveUpdatePhase.WAITING, mixedForeground.phase)
        assertEquals(1, mixedForeground.waitingSessionCount)
        assertEquals(1, mixedForeground.runningSessionCount)
        assertEquals(2, mixedForeground.totalActiveCount)
        assertEquals(listOf("host-1:s-1", "host-1:s-2"), mixedForeground.activeItems.map { it.key })
    }

    @Test
    fun `foreground suppression still suppresses transient DONE cards when session is viewed`() {
        val reducer = LiveUpdateReducer()
        val runningViewed = snapshot(
            sessionId = "s-1",
            title = "Auth fix",
            turnStartedAtMs = 1_000L,
            isShowingInForeground = true,
        )
        val active = reducer.reduce(
            sessions = listOf(runningViewed),
            appInForeground = true,
            showLockScreenDetails = true,
            nowMs = 2_000L,
        )
        assertEquals(LiveUpdatePhase.RUNNING, active.phase)

        // Finishing while viewed in foreground must NOT pop a transient DONE celebration.
        val finishedViewed = runningViewed.copy(
            status = SessionStatus.READY,
            lastTurn = LastTurn(reason = LastTurn.Reason.END_TURN, endedAt = 3_000.0),
        )
        val afterFinish = reducer.reduce(
            sessions = listOf(finishedViewed),
            appInForeground = true,
            showLockScreenDetails = true,
            nowMs = 3_500L,
        )
        assertEquals(LiveUpdatePhase.IDLE, afterFinish.phase)

        // Finishing in background enters transient DONE, and opening the session in foreground clears it.
        val runningBg = snapshot(
            sessionId = "s-2",
            title = "Migrate DB",
            turnStartedAtMs = 4_000L,
            isShowingInForeground = false,
        )
        reducer.reduce(
            sessions = listOf(runningBg),
            appInForeground = false,
            showLockScreenDetails = true,
            nowMs = 5_000L,
        )
        val finishedBg = runningBg.copy(
            status = SessionStatus.READY,
            lastTurn = LastTurn(reason = LastTurn.Reason.END_TURN, endedAt = 6_000.0),
        )
        val doneState = reducer.reduce(
            sessions = listOf(finishedBg),
            appInForeground = false,
            showLockScreenDetails = true,
            nowMs = 6_500L,
        )
        assertEquals(LiveUpdatePhase.DONE, doneState.phase)

        val clearedOnOpen = reducer.reduce(
            sessions = listOf(finishedBg.copy(isShowingInForeground = true)),
            appInForeground = true,
            showLockScreenDetails = true,
            nowMs = 7_000L,
        )
        assertEquals(LiveUpdatePhase.IDLE, clearedOnOpen.phase)
    }

    @Test
    fun `multi-session aggregation preserves sticky lead, activeItems ordering, heterogeneous flag, and partial redaction`() {
        val reducer = LiveUpdateReducer()
        val s1 = snapshot(
            hostId = "h-pub",
            hostName = "Studio",
            sessionId = "s-1",
            agentId = "claude-code~main",
            title = "Public task",
            turnStartedAtMs = 1_000L,
            plan = PlanProgress(done = 0, total = 3),
            choices = NotificationChoices(details = true),
        )
        val s2 = snapshot(
            hostId = "h-priv",
            hostName = "Work Mac",
            sessionId = "s-2",
            agentId = "claude-code~work",
            title = "Confidential audit",
            turnStartedAtMs = 2_000L,
            plan = PlanProgress(done = 1, total = 4),
            choices = NotificationChoices(details = false),
        )
        val s3Waiting = snapshot(
            hostId = "h-pub",
            hostName = "Studio",
            sessionId = "s-3",
            agentId = "codex~main",
            agentName = "Codex",
            title = "Deploy script",
            status = SessionStatus.AWAITING_PERMISSION,
            permissionCount = 1,
            turnStartedAtMs = 3_000L,
            choices = NotificationChoices(details = true),
        )

        val runningTwo = reducer.reduce(
            sessions = listOf(s1, s2),
            appInForeground = false,
            showLockScreenDetails = true,
            nowMs = 4_000L,
        )
        assertTrue(runningTwo.isMultiAgent)
        assertTrue(runningTwo.isHeterogeneous)
        assertFalse(runningTwo.redacted)
        assertEquals(LiveTapTarget.Overview, runningTwo.tapTarget)
        val privItem = runningTwo.activeItems.first { it.key == "h-priv:s-2" }
        assertTrue(privItem.redacted)
        assertNull(privItem.title)
        assertNull(privItem.agentName)
        assertNull(privItem.plan)

        val mixedThree = reducer.reduce(
            sessions = listOf(s1, s2, s3Waiting),
            appInForeground = false,
            showLockScreenDetails = true,
            nowMs = 5_000L,
        )
        assertEquals(LiveUpdatePhase.WAITING, mixedThree.phase)
        assertEquals("h-pub:s-3", mixedThree.leadKey)
        assertEquals(1, mixedThree.waitingSessionCount)
        assertEquals(2, mixedThree.runningSessionCount)
        assertEquals(3, mixedThree.totalActiveCount)
        assertTrue(mixedThree.isHeterogeneous)
        assertEquals(LiveTapTarget.Session("h-pub", "s-3"), mixedThree.tapTarget)
        assertEquals(listOf("h-pub:s-3", "h-pub:s-1", "h-priv:s-2"), mixedThree.activeItems.map { it.key })
    }

    @Test
    fun `single session plan lifecycle propagates matching leadPlan, activeItems plan, and digest items`() {
        val reducer = LiveUpdateReducer()
        val midPlan = PlanProgress(
            done = 4,
            total = 6,
            current = PlanProgress.Step(index = 4, text = "Verify export path"),
        )
        val midItems = listOf(
            PlanItem(content = "Step 1", status = PlanItem.Status.COMPLETED),
            PlanItem(content = "Step 2", status = PlanItem.Status.COMPLETED),
            PlanItem(content = "Step 3", status = PlanItem.Status.COMPLETED),
            PlanItem(content = "Step 4", status = PlanItem.Status.COMPLETED),
            PlanItem(content = "Verify export path", status = PlanItem.Status.IN_PROGRESS),
            PlanItem(content = "Summary", status = PlanItem.Status.PENDING),
        )
        val runningMid = reducer.reduce(
            sessions = listOf(
                snapshot(
                    sessionId = "s-plan",
                    title = "Export check",
                    turnStartedAtMs = 1_000L,
                    plan = midPlan,
                ),
            ),
            digests = mapOf(
                "host-1:s-plan" to LiveSessionDigest(
                    planItems = midItems,
                    planSignature = LiveUpdateReducer.planSignature(midPlan),
                ),
            ),
            appInForeground = false,
            showLockScreenDetails = true,
            nowMs = 2_000L,
        )
        assertEquals(LiveUpdatePhase.RUNNING, runningMid.phase)
        assertEquals(midPlan, runningMid.leadPlan)
        assertEquals(midPlan, runningMid.activeItems.single().plan)
        assertEquals(midItems, runningMid.leadPlanItems)

        val finished = reducer.reduce(
            sessions = listOf(
                snapshot(
                    sessionId = "s-plan",
                    title = "Export check",
                    status = SessionStatus.READY,
                    turnStartedAtMs = 1_000L,
                    plan = PlanProgress(done = 6, total = 6),
                    lastTurn = LastTurn(reason = LastTurn.Reason.END_TURN, endedAt = 3_000.0),
                ),
            ),
            appInForeground = false,
            showLockScreenDetails = true,
            nowMs = 3_500L,
        )
        assertEquals(LiveUpdatePhase.DONE, finished.phase)
        assertEquals(PlanProgress(done = 6, total = 6), finished.leadPlan)
    }
}
