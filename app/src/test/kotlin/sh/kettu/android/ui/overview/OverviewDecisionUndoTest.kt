package cn.sparkon.tutti.ui.overview

import androidx.compose.material3.SnackbarHostState
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.launch
import kotlinx.coroutines.test.StandardTestDispatcher
import kotlinx.coroutines.test.advanceUntilIdle
import kotlinx.coroutines.test.runTest
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.buildJsonArray
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.put
import org.junit.jupiter.api.AfterEach
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNotNull
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.BeforeEach
import org.junit.jupiter.api.Test
import cn.sparkon.tutti.app.AgentInboxStore
import cn.sparkon.tutti.app.HostModel
import cn.sparkon.tutti.app.KettuStrings
import sh.kettu.kit.client.FixtureChannel
import sh.kettu.kit.core.HostRpcException
import sh.kettu.kit.model.AgentInboxAnswer
import sh.kettu.kit.model.AgentInboxStatus
import sh.kettu.kit.remote.KnownHost
import java.util.concurrent.atomic.AtomicBoolean

@OptIn(ExperimentalCoroutinesApi::class)
class OverviewDecisionUndoTest {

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
        channel: FixtureChannel,
        keyByte: Byte = 42,
    ): HostModel = HostModel(
        knownHost = KnownHost(
            name = "Studio",
            publicKey = ByteArray(32) { keyByte },
        ),
        channel = channel,
        deviceCache = null,
        dispatcher = Dispatchers.Unconfined,
        nowMs = { BASE_NOW_MS },
    )

    private fun inboxItemJson(
        id: String,
        status: String,
        updatedAt: Double = 1000.0,
    ) = buildJsonObject {
        put("id", id)
        put("sessionId", "s-1")
        put("kind", "hand_off")
        put("renderKind", "question")
        put("title", "Pick API shape")
        put("status", status)
        put("unread", status == "open")
        put("createdAt", 1000.0)
        put("updatedAt", updatedAt)
    }

    @Test
    fun `agentInbox archive Undo still reopens item after mobile detail stage closes and cancels its scope`() = runTest {
        val dispatcher = StandardTestDispatcher(testScheduler)
        val channel = FixtureChannel()
            .handle("agentInbox.list") {
                buildJsonObject {
                    put("items", buildJsonArray { add(inboxItemJson("inb-1", "open")) })
                }
            }
            .handle("agentInbox.archive") {
                buildJsonObject { put("item", inboxItemJson("inb-1", "done", updatedAt = 2000.0)) }
            }
            .handle("agentInbox.reopen") {
                buildJsonObject { put("item", inboxItemJson("inb-1", "open", updatedAt = 3000.0)) }
            }

        val host = testHost(channel, keyByte = 1)
        val appActionScope = CoroutineScope(SupervisorJob() + dispatcher)
        val overviewUiScope = CoroutineScope(SupervisorJob() + dispatcher)
        val stageScope = CoroutineScope(SupervisorJob() + dispatcher)
        val store = AgentInboxStore(scope = appActionScope, nowMs = { BASE_NOW_MS })
        val snackbarHostState = SnackbarHostState()
        val controller = OverviewSnackbarController(
            snackbarHostState = snackbarHostState,
            uiScope = overviewUiScope,
            actionScope = appActionScope,
        )

        try {
            store.load(host)
            assertEquals(AgentInboxStatus.OPEN, store.state.value.itemFor(host.id, "inb-1")?.status)

            val stageActive = AtomicBoolean(true)
            var autoBackCount = 0
            var settledCount = 0
            var inlineError: String? = null

            launchOverviewInboxDecision(
                launchAction = { block -> appActionScope.launch { block() } },
                perform = { store.archive(host, "inb-1") },
                reopen = { store.reopen(host, "inb-1") },
                successMessage = KettuStrings.t("Archived"),
                shouldAutoBack = true,
                isStageStillActive = { stageActive.get() },
                onSettled = { settledCount++ },
                onAutoBack = {
                    autoBackCount++
                    // Mirror OverviewDecisionStage leaving composition when onBack() runs.
                    stageActive.set(false)
                    stageScope.cancel()
                },
                onInlineError = { inlineError = it },
                onShowToast = { msg, undoLabel, onUndo ->
                    controller.show(message = msg, actionLabel = undoLabel, onAction = onUndo)
                },
            )
            advanceUntilIdle()

            assertNull(inlineError)
            assertEquals(1, settledCount)
            assertEquals(1, autoBackCount)
            assertFalse(stageActive.get())
            assertEquals(AgentInboxStatus.DONE, store.state.value.itemFor(host.id, "inb-1")?.status)

            val undoSnackbar = snackbarHostState.currentSnackbarData
            assertNotNull(undoSnackbar)
            assertEquals("Archived", undoSnackbar?.visuals?.message)
            assertEquals("Undo", undoSnackbar?.visuals?.actionLabel)

            // User taps Undo AFTER the detail sheet closed and stageScope was cancelled.
            undoSnackbar!!.performAction()
            advanceUntilIdle()

            val reopenCalls = channel.recorded.filter { it.method == "agentInbox.reopen" }
            assertEquals(1, reopenCalls.size)
            assertEquals("inb-1", reopenCalls.single().params?.jsonObject?.get("id")?.jsonPrimitive?.content)
            assertEquals(AgentInboxStatus.OPEN, store.state.value.itemFor(host.id, "inb-1")?.status)
            assertEquals("Reopened in Needs review", snackbarHostState.currentSnackbarData?.visuals?.message)
            assertNull(snackbarHostState.currentSnackbarData?.visuals?.actionLabel)
        } finally {
            stageScope.cancel()
            overviewUiScope.cancel()
            appActionScope.cancel()
            host.stop()
        }
    }

    @Test
    fun `optimistic DONE unmount mid-RPC does not cancel agentInbox archive or drop its Undo Snackbar`() = runTest {
        val dispatcher = StandardTestDispatcher(testScheduler)
        val archiveGate = CompletableDeferred<Unit>()
        val channel = FixtureChannel()
            .handle("agentInbox.list") {
                buildJsonObject {
                    put("items", buildJsonArray { add(inboxItemJson("inb-1", "open")) })
                }
            }
            .handle("agentInbox.archive") {
                archiveGate.await()
                buildJsonObject { put("item", inboxItemJson("inb-1", "done", updatedAt = 2000.0)) }
            }
            .handle("agentInbox.reopen") {
                buildJsonObject { put("item", inboxItemJson("inb-1", "open", updatedAt = 3000.0)) }
            }

        val host = testHost(channel, keyByte = 2)
        val appActionScope = CoroutineScope(SupervisorJob() + dispatcher)
        val overviewUiScope = CoroutineScope(SupervisorJob() + dispatcher)
        val stageScope = CoroutineScope(SupervisorJob() + dispatcher)
        val store = AgentInboxStore(scope = appActionScope, nowMs = { BASE_NOW_MS })
        val snackbarHostState = SnackbarHostState()
        val controller = OverviewSnackbarController(
            snackbarHostState = snackbarHostState,
            uiScope = overviewUiScope,
            actionScope = appActionScope,
        )

        try {
            store.load(host)
            val stageActive = AtomicBoolean(true)
            var autoBackCount = 0

            launchOverviewInboxDecision(
                launchAction = { block -> appActionScope.launch { block() } },
                perform = { store.archive(host, "inb-1") },
                reopen = { store.reopen(host, "inb-1") },
                successMessage = KettuStrings.t("Archived"),
                shouldAutoBack = true,
                isStageStillActive = { stageActive.get() },
                onSettled = {},
                onAutoBack = { autoBackCount++ },
                onInlineError = {},
                onShowToast = { msg, undoLabel, onUndo ->
                    controller.show(message = msg, actionLabel = undoLabel, onAction = onUndo)
                },
            )
            advanceUntilIdle()

            // Optimistic DONE ran immediately and caused OverviewScreen to unmount the stage mid-RPC.
            assertEquals(AgentInboxStatus.DONE, store.state.value.itemFor(host.id, "inb-1")?.status)
            stageActive.set(false)
            stageScope.cancel()

            // Now the archive RPC completes on the host.
            archiveGate.complete(Unit)
            advanceUntilIdle()

            // Stage was already unmounted, so onAutoBack is skipped to avoid closing a newer item,
            // while the Undo Snackbar still appears and works.
            assertEquals(0, autoBackCount)
            val undoSnackbar = snackbarHostState.currentSnackbarData
            assertNotNull(undoSnackbar)
            assertEquals("Archived", undoSnackbar?.visuals?.message)
            assertEquals("Undo", undoSnackbar?.visuals?.actionLabel)

            undoSnackbar!!.performAction()
            advanceUntilIdle()

            assertEquals(1, channel.recorded.count { it.method == "agentInbox.reopen" })
            assertEquals(AgentInboxStatus.OPEN, store.state.value.itemFor(host.id, "inb-1")?.status)
        } finally {
            stageScope.cancel()
            overviewUiScope.cancel()
            appActionScope.cancel()
            host.stop()
        }
    }

    @Test
    fun `agentInbox decision failure after optimistic unmount rolls back and surfaces error Snackbar`() = runTest {
        val dispatcher = StandardTestDispatcher(testScheduler)
        val answerGate = CompletableDeferred<Unit>()
        val channel = FixtureChannel()
            .handle("agentInbox.list") {
                buildJsonObject {
                    put("items", buildJsonArray { add(inboxItemJson("inb-1", "open")) })
                }
            }
            .handle("agentInbox.answer") {
                answerGate.await()
                throw HostRpcException("offline", "Computer offline")
            }

        val host = testHost(channel, keyByte = 3)
        val appActionScope = CoroutineScope(SupervisorJob() + dispatcher)
        val overviewUiScope = CoroutineScope(SupervisorJob() + dispatcher)
        val store = AgentInboxStore(scope = appActionScope, nowMs = { BASE_NOW_MS })
        val snackbarHostState = SnackbarHostState()
        val controller = OverviewSnackbarController(
            snackbarHostState = snackbarHostState,
            uiScope = overviewUiScope,
            actionScope = appActionScope,
        )

        try {
            store.load(host)
            val stageActive = AtomicBoolean(true)
            var inlineError: String? = null

            launchOverviewInboxDecision(
                launchAction = { block -> appActionScope.launch { block() } },
                perform = { store.answer(host, "inb-1", AgentInboxAnswer.Decline) },
                reopen = { store.reopen(host, "inb-1") },
                successMessage = KettuStrings.t("Declined"),
                shouldAutoBack = true,
                isStageStillActive = { stageActive.get() },
                onSettled = {},
                onAutoBack = {},
                onInlineError = { inlineError = it },
                onShowToast = { msg, undoLabel, onUndo ->
                    controller.show(message = msg, actionLabel = undoLabel, onAction = onUndo)
                },
            )
            advanceUntilIdle()

            // Stage leaves composition due to optimistic DONE before RPC fails.
            stageActive.set(false)
            answerGate.complete(Unit)
            advanceUntilIdle()

            assertNull(inlineError)
            assertEquals(AgentInboxStatus.OPEN, store.state.value.itemFor(host.id, "inb-1")?.status)
            assertEquals("Computer offline", snackbarHostState.currentSnackbarData?.visuals?.message)
            assertNull(snackbarHostState.currentSnackbarData?.visuals?.actionLabel)
        } finally {
            overviewUiScope.cancel()
            appActionScope.cancel()
            host.stop()
        }
    }

    @Test
    fun `blocking approval Undo still sends hold-off prompt after detail stage closes`() = runTest {
        val dispatcher = StandardTestDispatcher(testScheduler)
        val channel = FixtureChannel().handle("sessions.prompt") { JsonNull }
        val host = testHost(channel, keyByte = 4)
        val appActionScope = CoroutineScope(SupervisorJob() + dispatcher)
        val overviewUiScope = CoroutineScope(SupervisorJob() + dispatcher)
        val stageScope = CoroutineScope(SupervisorJob() + dispatcher)
        val snackbarHostState = SnackbarHostState()
        val controller = OverviewSnackbarController(
            snackbarHostState = snackbarHostState,
            uiScope = overviewUiScope,
            actionScope = appActionScope,
        )

        try {
            // Simulate onAnswered closing the detail stage first, then showing the Undo Snackbar.
            stageScope.cancel()
            controller.show(
                message = KettuStrings.t("Allow once"),
                actionLabel = KettuStrings.t("Undo"),
                onAction = {
                    sendOverviewUndoHoldOff(
                        host = host,
                        sessionId = "sess-42",
                        onShowFeedback = { msg -> controller.show(msg) },
                    )
                },
            )
            advanceUntilIdle()

            val snackbar = snackbarHostState.currentSnackbarData
            assertNotNull(snackbar)
            assertEquals("Allow once", snackbar?.visuals?.message)
            assertEquals("Undo", snackbar?.visuals?.actionLabel)

            snackbar!!.performAction()
            advanceUntilIdle()

            val promptCalls = channel.recorded.filter { it.method == "sessions.prompt" }
            assertEquals(1, promptCalls.size)
            val params = promptCalls.single().params!!.jsonObject
            assertEquals("sess-42", params["sessionId"]?.jsonPrimitive?.content)
            val contentText = params["content"]!!.jsonArray.single().jsonObject["text"]?.jsonPrimitive?.content
            assertEquals(KettuStrings.t(OVERVIEW_UNDO_HOLD_OFF_PROMPT_KEY), contentText)
            assertEquals("Undone — asked the agent to hold off", snackbarHostState.currentSnackbarData?.visuals?.message)
        } finally {
            stageScope.cancel()
            overviewUiScope.cancel()
            appActionScope.cancel()
            host.stop()
        }
    }

    @Test
    fun `Undo failures surface error message or Undo failed fallback and rethrow CancellationException`() = runTest {
        val feedback = mutableListOf<String>()

        val holdOffFailed = sendOverviewUndoHoldOff(
            sendPrompt = { _, _ -> throw HostRpcException("offline", "Host unreachable") },
            sessionId = "s-1",
            onShowFeedback = { feedback += it },
        )
        assertTrue(holdOffFailed.isFailure)
        assertEquals(listOf("Host unreachable"), feedback)

        feedback.clear()
        val holdOffBlank = sendOverviewUndoHoldOff(
            sendPrompt = { _, _ -> throw IllegalStateException("   ") },
            sessionId = "s-1",
            onShowFeedback = { feedback += it },
        )
        assertTrue(holdOffBlank.isFailure)
        assertEquals(listOf("Undo failed"), feedback)

        var cancellationRethrown = false
        try {
            sendOverviewUndoHoldOff(
                sendPrompt = { _, _ -> throw CancellationException("cancelled") },
                sessionId = "s-1",
                onShowFeedback = { feedback += it },
            )
        } catch (_: CancellationException) {
            cancellationRethrown = true
        }
        assertTrue(cancellationRethrown)

        feedback.clear()
        val reopenBlank = undoOverviewInboxDecision(
            reopen = { Result.failure(RuntimeException("")) },
            onShowFeedback = { feedback += it },
        )
        assertTrue(reopenBlank.isFailure)
        assertEquals(listOf("Undo failed"), feedback)
    }

    @Test
    fun `in-flight Undo survives leaving OverviewScreen and falls back to global toast for feedback`() = runTest {
        val dispatcher = StandardTestDispatcher(testScheduler)
        val promptGate = CompletableDeferred<Unit>()
        val channel = FixtureChannel().handle("sessions.prompt") {
            promptGate.await()
            JsonNull
        }
        val host = testHost(channel, keyByte = 5)
        val appActionScope = CoroutineScope(SupervisorJob() + dispatcher)
        val overviewUiScope = CoroutineScope(SupervisorJob() + dispatcher)
        val snackbarHostState = SnackbarHostState()
        val fallbackToasts = mutableListOf<Triple<String, String?, Boolean>>()
        val controller = OverviewSnackbarController(
            snackbarHostState = snackbarHostState,
            uiScope = overviewUiScope,
            actionScope = appActionScope,
            onFallbackToast = { msg, label, action ->
                fallbackToasts += Triple(msg, label, action != null)
            },
        )

        try {
            controller.show(
                message = "Approve plan",
                actionLabel = "Undo",
                onAction = {
                    sendOverviewUndoHoldOff(
                        host = host,
                        sessionId = "sess-plan",
                        onShowFeedback = { msg -> controller.show(msg) },
                    )
                },
            )
            advanceUntilIdle()

            // Tap Undo, then immediately leave OverviewScreen while sessions.prompt is in flight.
            snackbarHostState.currentSnackbarData!!.performAction()
            advanceUntilIdle()
            overviewUiScope.cancel()

            // Prompt finishes on appActionScope and delivers confirmation via fallback toast.
            promptGate.complete(Unit)
            advanceUntilIdle()

            assertEquals(1, channel.recorded.count { it.method == "sessions.prompt" })
            assertEquals(
                listOf(Triple("Undone — asked the agent to hold off", null, false)),
                fallbackToasts,
            )

            // Showing an Undo toast after OverviewScreen already left composition also delegates to fallback.
            controller.show(
                message = "Archived",
                actionLabel = "Undo",
                onAction = {},
            )
            assertEquals(
                Triple("Archived", "Undo", true),
                fallbackToasts.last(),
            )
        } finally {
            overviewUiScope.cancel()
            appActionScope.cancel()
            host.stop()
        }
    }

    @Test
    fun `replacing an active Snackbar drops replaced Undo without cancelling an already-running Undo`() = runTest {
        val dispatcher = StandardTestDispatcher(testScheduler)
        val appActionScope = CoroutineScope(SupervisorJob() + dispatcher)
        val overviewUiScope = CoroutineScope(SupervisorJob() + dispatcher)
        val snackbarHostState = SnackbarHostState()
        val controller = OverviewSnackbarController(
            snackbarHostState = snackbarHostState,
            uiScope = overviewUiScope,
            actionScope = appActionScope,
        )

        try {
            var undo1Calls = 0
            var undo2Calls = 0
            val undo2Gate = CompletableDeferred<Unit>()
            var undo2Completed = false

            // Snackbar 1 is replaced by Snackbar 2 before Undo is tapped.
            controller.show(
                message = "First",
                actionLabel = "Undo",
                onAction = { undo1Calls++ },
            )
            advanceUntilIdle()
            assertEquals("First", snackbarHostState.currentSnackbarData?.visuals?.message)

            controller.show(
                message = "Second",
                actionLabel = "Undo",
                onAction = {
                    undo2Calls++
                    undo2Gate.await()
                    undo2Completed = true
                },
            )
            advanceUntilIdle()
            assertEquals("Second", snackbarHostState.currentSnackbarData?.visuals?.message)

            // Tap Undo on Snackbar 2; while Undo 2 is in flight, show an unrelated Snackbar 3.
            snackbarHostState.currentSnackbarData!!.performAction()
            advanceUntilIdle()
            assertEquals(0, undo1Calls)
            assertEquals(1, undo2Calls)
            assertFalse(undo2Completed)

            controller.show(message = "Overview refreshed")
            advanceUntilIdle()
            assertEquals("Overview refreshed", snackbarHostState.currentSnackbarData?.visuals?.message)

            // Undo 2 must still finish uninterrupted on appActionScope.
            undo2Gate.complete(Unit)
            advanceUntilIdle()
            assertTrue(undo2Completed)
        } finally {
            overviewUiScope.cancel()
            appActionScope.cancel()
        }
    }

    @Test
    fun `AgentInboxStore rolls back optimistic state when archive or reopen is cancelled mid-RPC`() = runTest {
        val dispatcher = StandardTestDispatcher(testScheduler)
        val archiveGate = CompletableDeferred<Unit>()
        val reopenGate = CompletableDeferred<Unit>()
        val channel = FixtureChannel()
            .handle("agentInbox.list") {
                buildJsonObject {
                    put("items", buildJsonArray { add(inboxItemJson("inb-1", "open")) })
                }
            }
            .handle("agentInbox.archive") {
                archiveGate.await()
                buildJsonObject { put("item", inboxItemJson("inb-1", "done", updatedAt = 2000.0)) }
            }
            .handle("agentInbox.reopen") {
                reopenGate.await()
                buildJsonObject { put("item", inboxItemJson("inb-1", "open", updatedAt = 3000.0)) }
            }

        val host = testHost(channel, keyByte = 6)
        val storeScope = CoroutineScope(SupervisorJob() + dispatcher)
        val store = AgentInboxStore(scope = storeScope, nowMs = { BASE_NOW_MS })

        try {
            store.load(host)
            assertEquals(AgentInboxStatus.OPEN, store.state.value.itemFor(host.id, "inb-1")?.status)

            val archiveJob = launch(dispatcher) {
                store.archive(host, "inb-1")
            }
            advanceUntilIdle()
            assertEquals(AgentInboxStatus.DONE, store.state.value.itemFor(host.id, "inb-1")?.status)

            archiveJob.cancel()
            advanceUntilIdle()
            assertEquals(AgentInboxStatus.OPEN, store.state.value.itemFor(host.id, "inb-1")?.status)

            // Archive to DONE first, then cancel reopen mid-RPC and verify rollback to DONE.
            archiveGate.complete(Unit)
            assertTrue(store.archive(host, "inb-1").isSuccess)
            assertEquals(AgentInboxStatus.DONE, store.state.value.itemFor(host.id, "inb-1")?.status)

            val reopenJob = launch(dispatcher) {
                store.reopen(host, "inb-1")
            }
            advanceUntilIdle()
            assertEquals(AgentInboxStatus.OPEN, store.state.value.itemFor(host.id, "inb-1")?.status)

            reopenJob.cancel()
            advanceUntilIdle()
            assertEquals(AgentInboxStatus.DONE, store.state.value.itemFor(host.id, "inb-1")?.status)
        } finally {
            storeScope.cancel()
            host.stop()
        }
    }

    @Test
    fun `multi-item stage preserves inline error on failure and survives manual back before Undo`() = runTest {
        val dispatcher = StandardTestDispatcher(testScheduler)
        var failAnswer = true
        val channel = FixtureChannel()
            .handle("agentInbox.list") {
                buildJsonObject {
                    put("items", buildJsonArray { add(inboxItemJson("inb-1", "open")) })
                }
            }
            .handle("agentInbox.answer") {
                if (failAnswer) throw HostRpcException("offline", "Host busy")
                buildJsonObject { put("item", inboxItemJson("inb-1", "done", updatedAt = 2000.0)) }
            }
            .handle("agentInbox.reopen") {
                buildJsonObject { put("item", inboxItemJson("inb-1", "open", updatedAt = 3000.0)) }
            }

        val host = testHost(channel, keyByte = 7)
        val appActionScope = CoroutineScope(SupervisorJob() + dispatcher)
        val overviewUiScope = CoroutineScope(SupervisorJob() + dispatcher)
        val stageScope = CoroutineScope(SupervisorJob() + dispatcher)
        val store = AgentInboxStore(scope = appActionScope, nowMs = { BASE_NOW_MS })
        val snackbarHostState = SnackbarHostState()
        val controller = OverviewSnackbarController(
            snackbarHostState = snackbarHostState,
            uiScope = overviewUiScope,
            actionScope = appActionScope,
        )

        try {
            store.load(host)
            val stageActive = AtomicBoolean(true)
            var inlineError: String? = null
            var draftCleared = false
            var autoBackCount = 0
            var settledCount = 0

            // 1. Failure while stage stays mounted reports inlineError without emitting a Snackbar.
            launchOverviewInboxDecision(
                launchAction = { block -> appActionScope.launch { block() } },
                perform = { store.answer(host, "inb-1", AgentInboxAnswer.Response(text = "Ship it")) },
                reopen = { store.reopen(host, "inb-1") },
                successMessage = KettuStrings.t("Sent — it'll take it from here"),
                shouldAutoBack = false,
                isStageStillActive = { stageActive.get() },
                onSettled = { settledCount++ },
                onSuccessLocalCleanup = { draftCleared = true },
                onAutoBack = { autoBackCount++ },
                onInlineError = { inlineError = it },
                onShowToast = { msg, undoLabel, onUndo ->
                    controller.show(message = msg, actionLabel = undoLabel, onAction = onUndo)
                },
            )
            advanceUntilIdle()

            assertEquals(1, settledCount)
            assertEquals("Host busy", inlineError)
            assertFalse(draftCleared)
            assertNull(snackbarHostState.currentSnackbarData)

            // 2. Retry succeeds without auto-back, clears draft, and Undo still works after manual Back.
            failAnswer = false
            inlineError = null
            launchOverviewInboxDecision(
                launchAction = { block -> appActionScope.launch { block() } },
                perform = { store.answer(host, "inb-1", AgentInboxAnswer.Response(text = "Ship it")) },
                reopen = { store.reopen(host, "inb-1") },
                successMessage = KettuStrings.t("Sent — it'll take it from here"),
                shouldAutoBack = false,
                isStageStillActive = { stageActive.get() },
                onSettled = { settledCount++ },
                onSuccessLocalCleanup = { draftCleared = true },
                onAutoBack = { autoBackCount++ },
                onInlineError = { inlineError = it },
                onShowToast = { msg, undoLabel, onUndo ->
                    controller.show(message = msg, actionLabel = undoLabel, onAction = onUndo)
                },
            )
            advanceUntilIdle()

            assertEquals(2, settledCount)
            assertTrue(draftCleared)
            assertEquals(0, autoBackCount)
            assertNull(inlineError)
            assertEquals("Sent — it'll take it from here", snackbarHostState.currentSnackbarData?.visuals?.message)

            // User presses Back manually before tapping Undo.
            stageActive.set(false)
            stageScope.cancel()

            snackbarHostState.currentSnackbarData!!.performAction()
            advanceUntilIdle()

            assertEquals(1, channel.recorded.count { it.method == "agentInbox.reopen" })
            assertEquals(AgentInboxStatus.OPEN, store.state.value.itemFor(host.id, "inb-1")?.status)
            assertEquals("Reopened in Needs review", snackbarHostState.currentSnackbarData?.visuals?.message)
        } finally {
            stageScope.cancel()
            overviewUiScope.cancel()
            appActionScope.cancel()
            host.stop()
        }
    }

    companion object {
        private const val BASE_NOW_MS = 1_765_000_000_000L
    }
}
