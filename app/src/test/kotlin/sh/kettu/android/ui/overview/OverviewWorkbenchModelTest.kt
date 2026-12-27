package cn.sparkon.tutti.ui.overview

import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.runBlocking
import kotlinx.serialization.json.buildJsonArray
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import org.junit.jupiter.api.AfterEach
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.BeforeEach
import org.junit.jupiter.api.Test
import cn.sparkon.tutti.app.AgentInboxStore
import cn.sparkon.tutti.app.HostModel
import cn.sparkon.tutti.app.HostUiState
import cn.sparkon.tutti.app.KettuStrings
import cn.sparkon.tutti.app.NeedItem
import cn.sparkon.tutti.app.WaitingRequestEntry
import cn.sparkon.tutti.ui.common.HostLinkVisual
import sh.kettu.kit.client.FixtureChannel
import sh.kettu.kit.core.HostRpcException
import sh.kettu.kit.model.AgentInboxAnswer
import sh.kettu.kit.model.AgentInboxChangedPayload
import sh.kettu.kit.model.AgentInboxItem
import sh.kettu.kit.model.AgentInboxKind
import sh.kettu.kit.model.AgentInboxRenderKind
import sh.kettu.kit.model.AgentInboxStatus
import sh.kettu.kit.model.AgentInboxStoreState
import sh.kettu.kit.model.AgentStatus
import sh.kettu.kit.model.BotDelivery
import sh.kettu.kit.model.BotDeliveryChoice
import sh.kettu.kit.model.BotDeliveryEntry
import sh.kettu.kit.model.BotDeliveryStep
import sh.kettu.kit.model.BotDeliveryStepKind
import sh.kettu.kit.model.BotDeliveryStepState
import sh.kettu.kit.model.BotRequest
import sh.kettu.kit.model.BotRequestStatus
import sh.kettu.kit.model.PendingPermission
import sh.kettu.kit.model.PermissionKind
import sh.kettu.kit.model.PlanLimit
import sh.kettu.kit.model.Routine
import sh.kettu.kit.model.RoutineRun
import sh.kettu.kit.model.RoutineTrigger
import sh.kettu.kit.model.RunStatus
import sh.kettu.kit.model.RunTrigger
import sh.kettu.kit.model.Schedule
import sh.kettu.kit.core.KettuJson
import sh.kettu.kit.model.SessionAttention
import sh.kettu.kit.model.SessionInterrupted
import sh.kettu.kit.model.SessionOrigin
import sh.kettu.kit.model.SessionPullRequest
import sh.kettu.kit.model.SessionStatus
import sh.kettu.kit.model.SessionSummary
import sh.kettu.kit.model.StepState
import sh.kettu.kit.model.TaskStatus
import sh.kettu.kit.model.TaskStepSummary
import sh.kettu.kit.model.TaskSummary
import sh.kettu.kit.model.ThreadRequest
import sh.kettu.kit.model.ToolEntry
import sh.kettu.kit.model.applyAgentInboxList
import sh.kettu.kit.remote.KnownHost

class OverviewWorkbenchModelTest {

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

    private fun testHost(
        name: String,
        keyByte: Byte,
        channel: FixtureChannel = FixtureChannel(),
    ): HostModel = HostModel(
        knownHost = KnownHost(
            name = name,
            publicKey = ByteArray(32) { keyByte },
        ),
        channel = channel,
        deviceCache = null,
        dispatcher = Dispatchers.Unconfined,
        nowMs = { BASE_NOW_MS },
    )

    private fun session(
        id: String,
        status: SessionStatus = SessionStatus.READY,
        updatedAt: Double = (BASE_NOW_MS - 60_000L).toDouble(),
        interrupted: SessionInterrupted? = null,
        prs: List<SessionPullRequest>? = null,
    ): SessionSummary = SessionSummary(
        id = id,
        agentId = "codex",
        projectPath = "/work/app",
        title = "Session $id",
        status = status,
        permissionCount = if (status == SessionStatus.AWAITING_PERMISSION) 1 else 0,
        attention = if (status == SessionStatus.AWAITING_PERMISSION) SessionAttention.PERMISSION else SessionAttention.NONE,
        createdAt = updatedAt - 10_000.0,
        updatedAt = updatedAt,
        origin = SessionOrigin.USER,
        interrupted = interrupted,
        prs = prs,
    )

    private fun permissionWaitingEntry(
        entryId: String,
        host: HostModel,
        state: HostUiState,
        sess: SessionSummary,
    ): WaitingRequestEntry {
        val tool = ToolEntry(
            id = "tool-$entryId",
            title = "Read file",
            toolKind = ToolEntry.Kind.READ,
            status = ToolEntry.Status.PENDING,
        )
        val perm = PendingPermission(
            requestId = entryId,
            options = listOf(
                PendingPermission.Option(
                    id = "allow",
                    name = "Allow",
                    kind = PermissionKind.ALLOW_ONCE,
                ),
            ),
        )
        return WaitingRequestEntry(
            id = entryId,
            needItem = NeedItem(
                host = host,
                hostState = state,
                node = null,
                kind = NeedItem.Kind.Session(sess),
                parentTitle = null,
                askedAt = sess.updatedAt,
            ),
            request = ThreadRequest.Permission(tool = tool, permission = perm),
            askedAt = sess.updatedAt,
        )
    }

    private fun botDeliveryWaitingEntry(
        entryId: String,
        requestId: String,
        host: HostModel,
        state: HostUiState,
        sess: SessionSummary,
    ): WaitingRequestEntry = WaitingRequestEntry(
        id = entryId,
        needItem = NeedItem(
            host = host,
            hostState = state,
            node = null,
            kind = NeedItem.Kind.Session(sess),
            parentTitle = null,
            askedAt = sess.updatedAt,
        ),
        request = ThreadRequest.BotDelivery(
            BotDeliveryEntry(
                id = entryId,
                botId = "bot-1",
                requestId = requestId,
                title = "Worktree ready",
                projectPath = "/work/app",
                delivery = BotDelivery(summary = "Ready to ship"),
            ),
        ),
        askedAt = sess.updatedAt,
    )

    // ------------------------------------------------------------------------
    // 1. Strictly blocking-only orange badge + 3-tier Review queue parity
    // ------------------------------------------------------------------------

    @Test
    fun `orange entry badge counts strictly blocking items and ignores deliveries, inbox notices, and failures`() {
        val host = testHost("Studio", 10)
        val blockingSession = session("s-block", status = SessionStatus.AWAITING_PERMISSION)
        val deliverySession = session("s-bot", status = SessionStatus.READY)
        val botDeliveryReq = BotRequest(
            id = "req-del-1",
            botId = "bot-1",
            projectPath = "/work/app",
            status = BotRequestStatus.Delivered,
            delivery = BotDelivery(summary = "PR ready", reportedAt = BASE_NOW_MS.toDouble()),
        )
        val state = HostUiState(
            id = host.id,
            name = host.knownHost.name,
            linkVisual = HostLinkVisual.Online,
            sessions = listOf(blockingSession, deliverySession),
            botRequests = listOf(botDeliveryReq),
            loaded = true,
        )
        val waitingEntries = listOf(
            permissionWaitingEntry("perm-1", host, state, blockingSession),
            // Thread BotDelivery for the same requestId should deduplicate & never count as blocking.
            botDeliveryWaitingEntry("bot-del-entry", "req-del-1", host, state, deliverySession),
            // Standalone Thread BotDelivery (without BotRequest) also belongs in delivery, not blocking.
            botDeliveryWaitingEntry("bot-del-orphan", "req-del-orphan", host, state, deliverySession),
        )
        val inboxState = applyAgentInboxList(
            AgentInboxStoreState(),
            host.id,
            listOf(
                AgentInboxItem(id = "inb-hand", sessionId = "s1", kind = AgentInboxKind.HAND_OFF, renderKind = AgentInboxRenderKind.QUESTION, title = "Review copy", createdAt = 1_000.0),
                AgentInboxItem(id = "inb-rep", sessionId = "s2", kind = AgentInboxKind.REPORT, renderKind = AgentInboxRenderKind.REPORT, title = "Build log", createdAt = 2_000.0),
                AgentInboxItem(id = "inb-fail", sessionId = "s3", kind = AgentInboxKind.FAILED, renderKind = AgentInboxRenderKind.QUESTION, title = "Nightly crashed", createdAt = 3_000.0),
            ),
        )

        val groups = buildOverviewReviewGroups(
            scopedWaitingEntries = waitingEntries,
            scopedHosts = listOf(host to state),
            inboxState = inboxState,
            effectiveHostFilter = null,
            deferredBlocking = emptyMap(),
            nowMs = BASE_NOW_MS,
        )

        // Blocking tier has strictly 1 item (perm-1).
        assertEquals(1, groups.counts.blocking)
        // Delivery tier has: req-del-1 (rich BotWorktreeDelivery, deduped), bot-del-orphan, inb-hand, inb-rep = 4.
        assertEquals(4, groups.counts.delivery)
        // Failure tier has: inb-fail = 1.
        assertEquals(1, groups.counts.failure)

        // Entry orange badge strictly matches blocking count = 1, never inflated by the 5 non-blocking items.
        val blockingCount = countOverviewBlockingEntries(waitingEntries)
        assertEquals(groups.counts.blocking, blockingCount)
        assertEquals(
            OverviewBadgeState(count = 1, tone = OverviewBadgeTone.Waiting),
            computeOverviewBlockingBadgeState(blockingCount),
        )

        // When only non-blocking deliveries/inbox/failures exist, orange badge stays hidden (0 / None).
        val nonBlockingOnlyCount = countOverviewBlockingEntries(waitingEntries.drop(1))
        assertEquals(0, nonBlockingOnlyCount)
        val hiddenBadge = computeOverviewBlockingBadgeState(nonBlockingOnlyCount)
        assertFalse(hiddenBadge.visible)
        assertEquals(OverviewBadgeTone.None, hiddenBadge.tone)

        // Compact filter counts match all 6 review items (> OVERVIEW_FILTER_MIN_ITEMS).
        val filterCounts = countOverviewReviewFilters(groups.allOrdered)
        assertEquals(6, filterCounts.all)
        assertEquals(1, filterCounts.permission)
        assertEquals(4, filterCounts.delivery)
        assertEquals(1, filterCounts.failure)
        assertTrue(filterCounts.all > OVERVIEW_FILTER_MIN_ITEMS)

        host.stop()
    }

    // ------------------------------------------------------------------------
    // 2. System Alert Strip (0dp when healthy, prioritized actionable alerts)
    // ------------------------------------------------------------------------

    @Test
    fun `a limit alert names the pool that is used up, and the plan only when all are`() {
        val host = testHost("Mac", 15)
        fun alert(claude: Double, gemini: Double?): String {
            fun weekly(id: String, group: String, used: Double?) = PlanLimit(
                window = "seven_day_$id",
                label = "Weekly · $group",
                usedPercent = used,
                resetsAt = (BASE_NOW_MS + 86_400_000L).toDouble(),
            )
            val agent = AgentStatus(
                id = "antigravity",
                name = "Antigravity",
                state = "ready",
                limits = listOf(
                    weekly("gemini_models", "Gemini Models", gemini),
                    weekly("claude_and_gpt_models", "Claude and GPT models", claude),
                ),
            )
            val state = HostUiState(
                id = host.id,
                name = "Mac",
                linkVisual = HostLinkVisual.Online,
                agents = listOf(agent),
                loaded = true,
            )
            return computeOverviewSystemAlerts(
                scopedHosts = listOf(host to state),
                routinesByHost = emptyMap(),
                dismissedAlertIds = emptySet(),
                nowMs = BASE_NOW_MS,
            ).single { it.action is OverviewAlertAction.OpenUsage }.text
        }

        assertEquals("Antigravity · Claude/GPT weekly limit used up", alert(claude = 100.0, gemini = 40.0))
        assertEquals("Antigravity · Gemini weekly limit used up", alert(claude = 40.0, gemini = 100.0))
        assertEquals("Antigravity · Claude/GPT weekly limit used up", alert(claude = 100.0, gemini = null))
        assertEquals("Antigravity plan limit reached", alert(claude = 100.0, gemini = 100.0))
        assertEquals("Antigravity · Claude/GPT plan limit at 90%", alert(claude = 90.0, gemini = 40.0))
        host.stop()
    }

    @Test
    fun `computeOverviewSystemAlerts stays empty when healthy and surfaces prioritized anomalies`() {
        val healthyHost = testHost("HealthyMac", 11)
        val healthyState = HostUiState(
            id = healthyHost.id,
            name = "HealthyMac",
            linkVisual = HostLinkVisual.Online,
            agents = listOf(
                AgentStatus(
                    id = "claude",
                    name = "Claude",
                    state = "ready",
                    limits = listOf(
                        PlanLimit(
                            window = "5h",
                            label = "5-hour",
                            usedPercent = 84.0,
                            resetsAt = (BASE_NOW_MS + 3_600_000L).toDouble(),
                            observedAt = BASE_NOW_MS.toDouble(),
                        ),
                    ),
                ),
            ),
            loaded = true,
        )
        assertTrue(
            computeOverviewSystemAlerts(
                scopedHosts = listOf(healthyHost to healthyState),
                routinesByHost = emptyMap(),
                dismissedAlertIds = emptySet(),
                nowMs = BASE_NOW_MS,
                appUpdateReadyVersion = null,
            ).isEmpty(),
        )

        val offlineHost = testHost("OfflineBox", 12)
        val offlineState = HostUiState(
            id = offlineHost.id,
            name = "OfflineBox",
            linkVisual = HostLinkVisual.Offline,
            sessions = listOf(session("s-running", status = SessionStatus.RUNNING)),
            loaded = true,
        )
        val alertHost = testHost("WorkMac", 13)
        val alertState = HostUiState(
            id = alertHost.id,
            name = "WorkMac",
            linkVisual = HostLinkVisual.Online,
            agents = listOf(
                AgentStatus(
                    id = "codex",
                    name = "Codex",
                    state = "ready",
                    signIn = "required",
                ),
                AgentStatus(
                    id = "claude",
                    name = "Claude",
                    state = "ready",
                    limits = listOf(
                        PlanLimit(
                            window = "5h",
                            label = "5-hour",
                            usedPercent = 96.0,
                            resetsAt = (BASE_NOW_MS + 3_600_000L).toDouble(),
                            state = PlanLimit.State.WARNING,
                            observedAt = BASE_NOW_MS.toDouble(),
                        ),
                    ),
                ),
            ),
            updateReadyVersion = "0.2.0",
            loaded = true,
        )

        val alerts = computeOverviewSystemAlerts(
            scopedHosts = listOf(alertHost to alertState, offlineHost to offlineState),
            routinesByHost = emptyMap(),
            dismissedAlertIds = emptySet(),
            nowMs = BASE_NOW_MS,
            appUpdateReadyVersion = "0.0.35",
        )
        // Alerts: sign-in, offline-with-work, quota >= 85%, app update ready (or host update ready).
        assertEquals(4, alerts.size)
        assertTrue(alerts.any { it.action is OverviewAlertAction.OpenAgents })
        assertTrue(alerts.any { it.action is OverviewAlertAction.ReconnectHosts })
        assertTrue(alerts.any { it.action is OverviewAlertAction.OpenUsage && it.tone == OverviewAlertTone.Danger })
        assertTrue(alerts.any { it.action is OverviewAlertAction.OpenAppUpdate })

        // Dismissing alerts removes them cleanly.
        val afterDismiss = computeOverviewSystemAlerts(
            scopedHosts = listOf(alertHost to alertState, offlineHost to offlineState),
            routinesByHost = emptyMap(),
            dismissedAlertIds = alerts.map { it.id }.toSet(),
            nowMs = BASE_NOW_MS,
            appUpdateReadyVersion = "0.0.35",
        )
        assertTrue(afterDismiss.isEmpty())

        healthyHost.stop()
        offlineHost.stop()
        alertHost.stop()
    }

    // ------------------------------------------------------------------------
    // 3. Panorama live jobs & 24-hour recent deliveries
    // ------------------------------------------------------------------------

    @Test
    fun `buildOverviewLiveJobs classifies workflow states, deduplicates step sessions, and includes interrupted sessions`() {
        val host = testHost("Mini", 14)
        val stepSession = session("s-step", status = SessionStatus.RUNNING)
        val standaloneRunning = session("s-free", status = SessionStatus.RUNNING)
        val interruptedSession = session(
            "s-int",
            status = SessionStatus.READY,
            interrupted = SessionInterrupted(
                at = BASE_NOW_MS - 30_000L,
                reason = "restart",
                waitingForUser = true,
            ),
        )
        val runningTask = TaskSummary(
            id = "task-1",
            projectPath = "/work/app",
            title = "Ship release",
            workflowId = "wf-rel",
            workflowName = "Release",
            status = TaskStatus.RUNNING,
            steps = listOf(
                TaskStepSummary(id = "st1", name = "Build", state = StepState.DONE, sessionId = "s-done"),
                TaskStepSummary(id = "st2", name = "Test", state = StepState.RUNNING, sessionId = "s-step"),
            ),
            updatedAt = BASE_NOW_MS.toDouble(),
        )
        val pausedTask = runningTask.copy(id = "task-err", title = "Broken flow", error = true, steps = emptyList())
        val state = HostUiState(
            id = host.id,
            name = "Mini",
            linkVisual = HostLinkVisual.Online,
            sessions = listOf(stepSession, standaloneRunning, interruptedSession),
            tasks = listOf(runningTask, pausedTask),
            loaded = true,
        )
        val routines = mapOf(
            host.id to listOf(
                Routine(
                    id = "rt-1",
                    name = "Nightly audit",
                    prompt = "Audit open PRs",
                    agentId = "codex",
                    trigger = RoutineTrigger(schedule = Schedule.CronExpr("0 9 * * *")),
                    enabled = true,
                    activeRun = RoutineRun(
                        id = "run-1",
                        routineId = "rt-1",
                        trigger = RunTrigger.ScheduleTrigger,
                        status = RunStatus.Running,
                        startedAt = (BASE_NOW_MS - 30_000L).toDouble(),
                    ),
                ),
            ),
        )

        val jobs = buildOverviewLiveJobs(
            scopedHosts = listOf(host to state),
            routinesByHost = routines,
        )
        // s-step must be deduplicated because it belongs to task-1.
        assertFalse(jobs.any { it.id == "session:${host.id}/s-step" })
        assertEquals(OverviewLiveJobState.Running, jobs.first { it.id == "task:${host.id}/task-1" }.state)
        assertEquals(OverviewLiveJobState.Paused, jobs.first { it.id == "task:${host.id}/task-err" }.state)
        assertTrue(jobs.first { it.id == "session:${host.id}/s-int" }.canResume)
        assertTrue(jobs.any { it.id == "routine:${host.id}/rt-1:run-1" })
        host.stop()
    }

    @Test
    fun `OverviewInboxModel recognizes decoded SessionInterrupted objects and legacy boolean for live jobs and offline alerts`() {
        val onlineHost = testHost("OnlineMac", 17)
        val offlineHost = testHost("OfflineMac", 18)

        val decodedObjectInterrupted = KettuJson.decodeFromString<SessionSummary>(
            """
            {
              "id": "s-obj",
              "agentId": "codex",
              "projectPath": "/work/app",
              "title": "Interrupted by update",
              "status": "ready",
              "createdAt": 1764999900000,
              "updatedAt": 1764999940000,
              "interrupted": {
                "at": 1764999950000,
                "reason": "update",
                "waitingForUser": true,
                "fromVersion": "0.1.84",
                "futureField": "tolerated"
              }
            }
            """.trimIndent(),
        )
        val decodedLegacyTrue = KettuJson.decodeFromString<SessionSummary>(
            """
            {
              "id": "s-legacy-true",
              "agentId": "codex",
              "projectPath": "/work/app",
              "title": "Legacy cached interrupted",
              "status": "ready",
              "createdAt": 1764999900000,
              "updatedAt": 1764999940000,
              "interrupted": true
            }
            """.trimIndent(),
        )
        val decodedLegacyFalse = KettuJson.decodeFromString<SessionSummary>(
            """
            {
              "id": "s-legacy-false",
              "agentId": "codex",
              "projectPath": "/work/app",
              "title": "Not interrupted",
              "status": "ready",
              "createdAt": 1764999900000,
              "updatedAt": 1764999940000,
              "interrupted": false
            }
            """.trimIndent(),
        )

        assertTrue(decodedObjectInterrupted.isInterrupted)
        assertTrue(decodedLegacyTrue.isInterrupted)
        assertFalse(decodedLegacyFalse.isInterrupted)

        val onlineState = HostUiState(
            id = onlineHost.id,
            name = "OnlineMac",
            linkVisual = HostLinkVisual.Online,
            sessions = listOf(decodedObjectInterrupted, decodedLegacyTrue, decodedLegacyFalse),
            loaded = true,
        )
        val jobs = buildOverviewLiveJobs(
            scopedHosts = listOf(onlineHost to onlineState),
            routinesByHost = emptyMap(),
        )
        assertEquals(2, jobs.size)
        val objJob = jobs.first { it.id == "session:${onlineHost.id}/s-obj" }
        assertEquals(OverviewLiveJobState.Paused, objJob.state)
        assertTrue(objJob.canResume)
        val legacyJob = jobs.first { it.id == "session:${onlineHost.id}/s-legacy-true" }
        assertEquals(OverviewLiveJobState.Paused, legacyJob.state)
        assertTrue(legacyJob.canResume)
        assertFalse(jobs.any { it.id == "session:${onlineHost.id}/s-legacy-false" })

        val offlineState = HostUiState(
            id = offlineHost.id,
            name = "OfflineMac",
            linkVisual = HostLinkVisual.Offline,
            sessions = listOf(decodedObjectInterrupted),
            loaded = true,
        )
        val alerts = computeOverviewSystemAlerts(
            scopedHosts = listOf(offlineHost to offlineState),
            routinesByHost = emptyMap(),
            dismissedAlertIds = emptySet(),
            nowMs = BASE_NOW_MS,
            appUpdateReadyVersion = null,
        )
        assertTrue(alerts.any { it.action is OverviewAlertAction.ReconnectHosts })

        onlineHost.stop()
        offlineHost.stop()
    }

    @Test
    fun `buildRecentDeliveries24h includes only last-24h PRs, done tasks, and completed Bot deliveries`() {
        val host = testHost("Studio", 15)
        val recentPr = SessionPullRequest(
            url = "https://github.com/KettuAI/android/pull/294",
            owner = "KettuAI",
            repo = "android",
            number = 294,
            state = "open",
        )
        val s1 = session("s-1", updatedAt = (BASE_NOW_MS - 60_000L).toDouble(), prs = listOf(recentPr))
        val s2 = session("s-2", updatedAt = (BASE_NOW_MS - 120_000L).toDouble(), prs = listOf(recentPr))
        val sOld = session(
            "s-old",
            updatedAt = (BASE_NOW_MS - OVERVIEW_RECENTLY_ACTIVE_WINDOW_MS - 60_000L).toDouble(),
            prs = listOf(recentPr.copy(number = 100, url = "https://github.com/KettuAI/android/pull/100")),
        )
        val doneTask = TaskSummary(
            id = "t-done",
            projectPath = "/work/app",
            title = "Release checklist",
            workflowId = "wf-1",
            workflowName = "Release",
            status = TaskStatus.DONE,
            updatedAt = (BASE_NOW_MS - 90_000L).toDouble(),
        )
        val pendingBotDelivery = BotRequest(
            id = "bot-pending",
            botId = "bot-1",
            projectPath = "/work/app",
            status = BotRequestStatus.Delivered,
            delivery = BotDelivery(summary = "Still waiting in review", reportedAt = BASE_NOW_MS.toDouble()),
        )
        val completedBotDelivery = BotRequest(
            id = "bot-merged",
            botId = "bot-1",
            projectPath = "/work/app",
            status = BotRequestStatus.Delivered,
            delivery = BotDelivery(
                summary = "Merged PR #294",
                reportedAt = (BASE_NOW_MS - 30_000L).toDouble(),
                choice = BotDeliveryChoice.MERGE,
                cleanedAt = (BASE_NOW_MS - 20_000L).toDouble(),
                steps = listOf(BotDeliveryStep(kind = BotDeliveryStepKind.MERGE, state = BotDeliveryStepState.DONE)),
            ),
        )
        val state = HostUiState(
            id = host.id,
            name = "Studio",
            linkVisual = HostLinkVisual.Online,
            sessions = listOf(s1, s2, sOld),
            tasks = listOf(doneTask),
            botRequests = listOf(pendingBotDelivery, completedBotDelivery),
            loaded = true,
        )

        val deliveries = buildRecentDeliveries24h(
            scopedHosts = listOf(host to state),
            nowMs = BASE_NOW_MS,
        )
        // Expected: 1 deduped recent PR + 1 done task + 1 completed Bot delivery (pending Bot delivery & old PR excluded).
        assertEquals(3, deliveries.size)
        assertEquals(1, deliveries.count { it.kind == OverviewDeliveryRow.Kind.PR })
        assertEquals(1, deliveries.count { it.kind == OverviewDeliveryRow.Kind.TASK })
        assertEquals(1, deliveries.count { it.kind == OverviewDeliveryRow.Kind.BOT })
        assertEquals(OverviewDeliveryRow.State.MERGED, deliveries.first { it.kind == OverviewDeliveryRow.Kind.BOT }.state)
        host.stop()
    }

    // ------------------------------------------------------------------------
    // 4. AgentInboxStore optimistic update + rollback + live events
    // ------------------------------------------------------------------------

    @Test
    fun `AgentInboxStore handles load, live events, optimistic answer rollback, and host removal`() = runBlocking {
        var failAnswer = false
        val channel = FixtureChannel()
            .handle("agentInbox.list") {
                buildJsonObject {
                    put(
                        "items",
                        buildJsonArray {
                            add(
                                buildJsonObject {
                                    put("id", "inb-1")
                                    put("sessionId", "s-1")
                                    put("kind", "hand_off")
                                    put("renderKind", "question")
                                    put("title", "Pick API shape")
                                    put("status", "open")
                                    put("unread", true)
                                    put("createdAt", 1000.0)
                                    put("updatedAt", 1000.0)
                                },
                            )
                        },
                    )
                }
            }
            .handle("agentInbox.answer") {
                if (failAnswer) throw HostRpcException("internal_error", "Host offline")
                buildJsonObject {
                    put(
                        "item",
                        buildJsonObject {
                            put("id", "inb-1")
                            put("sessionId", "s-1")
                            put("kind", "hand_off")
                            put("renderKind", "question")
                            put("title", "Pick API shape")
                            put("status", "done")
                            put("unread", false)
                            put("createdAt", 1000.0)
                            put("updatedAt", 2000.0)
                        },
                    )
                }
            }

        val host = testHost("Lab", 16, channel)
        val scope = CoroutineScope(SupervisorJob() + Dispatchers.Unconfined)
        val store = AgentInboxStore(scope = scope, nowMs = { BASE_NOW_MS })

        store.load(host)
        assertEquals(1, store.state.value.hostItems(host.id).size)
        assertEquals(AgentInboxStatus.OPEN, store.state.value.itemFor(host.id, "inb-1")?.status)

        // When answer RPC fails, optimistic DONE state rolls back to OPEN.
        failAnswer = true
        val failed = store.answer(host, "inb-1", AgentInboxAnswer.Response(text = "Use REST"))
        assertTrue(failed.isFailure)
        assertEquals(AgentInboxStatus.OPEN, store.state.value.itemFor(host.id, "inb-1")?.status)

        // When answer RPC succeeds, item settles in DONE.
        failAnswer = false
        val ok = store.answer(host, "inb-1", AgentInboxAnswer.Response(text = "Use REST"))
        assertTrue(ok.isSuccess)
        assertEquals(AgentInboxStatus.DONE, store.state.value.itemFor(host.id, "inb-1")?.status)

        // Live event insertion + host removal clears state cleanly.
        val liveItem = AgentInboxItem(
            id = "inb-2",
            sessionId = "s-2",
            kind = AgentInboxKind.REPORT,
            renderKind = AgentInboxRenderKind.REPORT,
            title = "Done",
            createdAt = 2000.0,
        )
        store.receive(host.id, AgentInboxChangedPayload(item = liveItem))
        assertEquals(2, store.state.value.hostItems(host.id).size)

        store.removeHost(host.id)
        assertEquals(0, store.state.value.hostItems(host.id).size)

        scope.cancel()
        host.stop()
    }

    companion object {
        private const val BASE_NOW_MS = 1_765_000_000_000L
    }
}
