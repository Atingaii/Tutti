package cn.sparkon.tutti.ui.live

import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.emptyFlow
import kotlinx.coroutines.test.advanceUntilIdle
import kotlinx.coroutines.test.runTest
import kotlinx.coroutines.withTimeout
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test
import sh.kettu.kit.client.HostClient
import sh.kettu.kit.core.HostChannel
import sh.kettu.kit.core.HostEvent
import sh.kettu.kit.core.HostRpcException
import sh.kettu.kit.core.KettuJson
import sh.kettu.kit.core.int
import sh.kettu.kit.core.str
import sh.kettu.kit.model.SessionBrowserTab

@OptIn(ExperimentalCoroutinesApi::class)
class BrowserLiveControlControllerTest {

    private class FakeBrowserControlApi(
        var onTakeOver: suspend (String) -> Unit = {},
        var onHandBack: suspend (Int) -> Unit = {},
        var onRevokeAccess: suspend (String) -> Unit = {},
        var onCloseTab: suspend (String) -> Unit = {},
        var onFetchTabs: suspend () -> List<SessionBrowserTab> = { emptyList() },
    ) : BrowserLiveControlApi {
        val takeOverCalls = mutableListOf<String>()
        val handBackCalls = mutableListOf<Int>()
        val revokeCalls = mutableListOf<String>()
        val closeCalls = mutableListOf<String>()
        var fetchTabsCount: Int = 0

        override suspend fun takeOver(tabId: String) {
            takeOverCalls += tabId
            onTakeOver(tabId)
        }

        override suspend fun handBack(durationMs: Int) {
            handBackCalls += durationMs
            onHandBack(durationMs)
        }

        override suspend fun revokeAccess(tabId: String) {
            revokeCalls += tabId
            onRevokeAccess(tabId)
        }

        override suspend fun closeTab(tabId: String) {
            closeCalls += tabId
            onCloseTab(tabId)
        }

        override suspend fun fetchTabs(): List<SessionBrowserTab> {
            fetchTabsCount++
            return onFetchTabs()
        }
    }

    private fun agentTab(id: String = "tab-1"): SessionBrowserTab = SessionBrowserTab(
        id = id,
        url = "https://example.com",
        title = "Example",
        active = true,
        control = SessionBrowserTab.Control.AGENT,
    )

    @Test
    fun `takeOver failure with unknown_method, rejection, or timeout never locks local takeover and surfaces error`() = runTest {
        val tab = agentTab("tab-1")
        val takeOverGate = CompletableDeferred<Unit>()
        var failureToThrow: Throwable = HostRpcException("unknown_method", "Unknown method: browser.takeOver")
        val api = FakeBrowserControlApi(
            onTakeOver = {
                takeOverGate.await()
                throw failureToThrow
            },
            onFetchTabs = { listOf(tab) },
        )
        val errors = mutableListOf<String>()
        val controller = BrowserLiveControlController(
            scope = this,
            api = api,
            onError = { errors += it },
            clockMs = { 5_000L },
            unknownMethodMessage = { "Update Kettu on your computer to control the browser from here." },
            fallbackErrorMessage = { "Action failed" },
        )

        // While takeOver RPC is in flight, local takeover MUST NOT be optimistically locked.
        assertTrue(controller.takeOver(tab.id))
        assertTrue(controller.state.value.busy)
        assertNull(controller.state.value.localTakeOverTabId)
        assertEquals(0L, controller.state.value.takeOverStartedAtMs)
        assertEquals(SurfaceControlState.AGENT, controller.resolveControl(tab))

        // Host replies with unknown_method -> stays AGENT, clears busy, surfaces upgrade error, does not refresh.
        takeOverGate.complete(Unit)
        advanceUntilIdle()

        assertFalse(controller.state.value.busy)
        assertNull(controller.state.value.localTakeOverTabId)
        assertEquals(0L, controller.state.value.takeOverStartedAtMs)
        assertEquals(SurfaceControlState.AGENT, controller.resolveControl(tab))
        assertEquals(listOf("Update Kettu on your computer to control the browser from here."), errors)
        assertEquals(0, api.fetchTabsCount)

        // Host rejection error -> stays AGENT and surfaces host message.
        failureToThrow = HostRpcException("forbidden", "Takeover rejected by host")
        assertTrue(controller.takeOver(tab.id))
        advanceUntilIdle()
        assertNull(controller.state.value.localTakeOverTabId)
        assertEquals(SurfaceControlState.AGENT, controller.resolveControl(tab))
        assertEquals("Takeover rejected by host", errors.last())

        // Timeout inside RPC (TimeoutCancellationException) -> treated as failure, not silent cancel.
        api.onTakeOver = {
            withTimeout(10L) { CompletableDeferred<Unit>().await() }
        }
        assertTrue(controller.takeOver(tab.id))
        advanceUntilIdle()
        assertFalse(controller.state.value.busy)
        assertNull(controller.state.value.localTakeOverTabId)
        assertEquals(SurfaceControlState.AGENT, controller.resolveControl(tab))
        assertEquals(3, errors.size)
        assertTrue(errors.last().contains("Timed out"))

        // Blank error message falls back to default message.
        api.onTakeOver = { throw IllegalStateException("   ") }
        assertTrue(controller.takeOver(tab.id))
        advanceUntilIdle()
        assertNull(controller.state.value.localTakeOverTabId)
        assertEquals("Action failed", errors.last())
    }

    @Test
    fun `busy short-circuit ignores takeOver and handBack without mutating local takeover state`() = runTest {
        val tab = agentTab("tab-1")
        val reloadGate = CompletableDeferred<Unit>()
        val api = FakeBrowserControlApi(onFetchTabs = { listOf(tab) })
        var now = 10_000L
        val controller = BrowserLiveControlController(
            scope = this,
            api = api,
            clockMs = { now },
        )

        // Start an unrelated in-flight RPC so busy == true.
        assertTrue(controller.runRpc { reloadGate.await() })
        assertTrue(controller.state.value.busy)

        // Clicking takeOver while busy must not set localTakeOverTabId or issue browserTakeOver.
        assertFalse(controller.takeOver(tab.id))
        assertNull(controller.state.value.localTakeOverTabId)
        assertEquals(0L, controller.state.value.takeOverStartedAtMs)
        assertEquals(SurfaceControlState.AGENT, controller.resolveControl(tab))
        assertTrue(api.takeOverCalls.isEmpty())

        reloadGate.complete(Unit)
        advanceUntilIdle()
        assertFalse(controller.state.value.busy)

        // Take over succeeds once idle.
        assertTrue(controller.takeOver(tab.id))
        advanceUntilIdle()
        assertEquals(tab.id, controller.state.value.localTakeOverTabId)
        assertEquals(10_000L, controller.state.value.takeOverStartedAtMs)
        assertEquals(SurfaceControlState.YOU, controller.resolveControl(tab))

        // Start another in-flight RPC -> clicking handBack while busy must preserve localTakeOverTabId.
        val secondGate = CompletableDeferred<Unit>()
        assertTrue(controller.runRpc { secondGate.await() })
        now = 15_000L
        assertFalse(controller.handBack(tab.id))
        assertEquals(tab.id, controller.state.value.localTakeOverTabId)
        assertEquals(10_000L, controller.state.value.takeOverStartedAtMs)
        assertEquals(SurfaceControlState.YOU, controller.resolveControl(tab))
        assertTrue(api.handBackCalls.isEmpty())

        secondGate.complete(Unit)
        advanceUntilIdle()
        assertEquals(tab.id, controller.state.value.localTakeOverTabId)
    }

    @Test
    fun `takeOver commits only on success, handBack preserves state on failure and clears on retry success`() = runTest {
        val tab = agentTab("tab-1")
        val takeOverGate = CompletableDeferred<Unit>()
        var failHandBack = true
        val api = FakeBrowserControlApi(
            onTakeOver = { takeOverGate.await() },
            onHandBack = {
                if (failHandBack) throw HostRpcException("internal", "Host unreachable")
            },
            onFetchTabs = { listOf(tab) },
        )
        val errors = mutableListOf<String>()
        val refreshedSnapshots = mutableListOf<List<SessionBrowserTab>>()
        var now = 20_000L
        val controller = BrowserLiveControlController(
            scope = this,
            api = api,
            onTabsRefreshed = { refreshedSnapshots += it },
            onError = { errors += it },
            clockMs = { now },
        )

        // Start takeOver: stays AGENT while suspended.
        assertTrue(controller.takeOver(tab.id))
        assertTrue(controller.state.value.busy)
        assertEquals(SurfaceControlState.AGENT, controller.resolveControl(tab))

        // Complete takeOver at t=21_000 -> commits YOU with timestamp 21_000 and refreshes tabs.
        now = 21_000L
        takeOverGate.complete(Unit)
        advanceUntilIdle()
        assertFalse(controller.state.value.busy)
        assertEquals(tab.id, controller.state.value.localTakeOverTabId)
        assertEquals(21_000L, controller.state.value.takeOverStartedAtMs)
        assertEquals(SurfaceControlState.YOU, controller.resolveControl(tab))
        assertEquals(1, refreshedSnapshots.size)

        // Attempt handBack at t=25_500 -> fails -> keeps local takeover intact and surfaces error.
        now = 25_500L
        assertTrue(controller.handBack(tab.id))
        advanceUntilIdle()
        assertFalse(controller.state.value.busy)
        assertEquals(listOf(4_500), api.handBackCalls)
        assertEquals(listOf("Host unreachable"), errors)
        assertEquals(tab.id, controller.state.value.localTakeOverTabId)
        assertEquals(21_000L, controller.state.value.takeOverStartedAtMs)
        assertEquals(SurfaceControlState.YOU, controller.resolveControl(tab))

        // Retry handBack at t=28_200 -> succeeds -> clears local takeover cleanly.
        failHandBack = false
        now = 28_200L
        assertTrue(controller.handBack(tab.id))
        advanceUntilIdle()
        assertFalse(controller.state.value.busy)
        assertEquals(listOf(4_500, 7_200), api.handBackCalls)
        assertNull(controller.state.value.localTakeOverTabId)
        assertEquals(0L, controller.state.value.takeOverStartedAtMs)
        assertEquals(SurfaceControlState.AGENT, controller.resolveControl(tab))
        assertEquals(2, refreshedSnapshots.size)
    }

    @Test
    fun `computeTakeOverDurationMs and handBack never overflow when host initiated takeover or clock skews`() = runTest {
        assertEquals(
            0,
            computeTakeOverDurationMs(
                localTakeOverTabId = null,
                takeOverStartedAtMs = 0L,
                targetTabId = "tab-1",
                nowMs = 1_797_000_000_000L,
            ),
        )
        assertEquals(
            0,
            computeTakeOverDurationMs(
                localTakeOverTabId = "tab-other",
                takeOverStartedAtMs = 1_000L,
                targetTabId = "tab-1",
                nowMs = 5_000L,
            ),
        )
        assertEquals(
            0,
            computeTakeOverDurationMs(
                localTakeOverTabId = "tab-1",
                takeOverStartedAtMs = 5_000L,
                targetTabId = "tab-1",
                nowMs = 4_000L,
            ),
        )
        assertEquals(
            Int.MAX_VALUE,
            computeTakeOverDurationMs(
                localTakeOverTabId = "tab-1",
                takeOverStartedAtMs = 1_000L,
                targetTabId = "tab-1",
                nowMs = 1_000L + Int.MAX_VALUE.toLong() + 99_999L,
            ),
        )

        // Hand-back on a desktop-initiated YOU tab (no localTakeOverTabId) sends durationMs = 0.
        val api = FakeBrowserControlApi()
        val controller = BrowserLiveControlController(
            scope = this,
            api = api,
            clockMs = { 1_797_000_000_000L },
        )
        assertTrue(controller.handBack("tab-desktop"))
        advanceUntilIdle()
        assertEquals(listOf(0), api.handBackCalls)
    }

    @Test
    fun `revokeAccess and closeTab clear local takeover only for the matching tab after RPC succeeds`() = runTest {
        val tab1 = agentTab("tab-1")
        val tab2 = agentTab("tab-2")
        var failRevoke = true
        var failClose = true
        val api = FakeBrowserControlApi(
            onRevokeAccess = { if (failRevoke) throw HostRpcException("internal", "Revoke failed") },
            onCloseTab = { if (failClose) throw HostRpcException("internal", "Close failed") },
            onFetchTabs = { listOf(tab1, tab2) },
        )
        val errors = mutableListOf<String>()
        val controller = BrowserLiveControlController(
            scope = this,
            api = api,
            onError = { errors += it },
            clockMs = { 1_000L },
        )

        assertTrue(controller.takeOver(tab1.id))
        advanceUntilIdle()
        assertEquals(tab1.id, controller.state.value.localTakeOverTabId)

        // Failed revoke keeps local takeover intact.
        assertTrue(controller.revokeAccess(tab1.id))
        advanceUntilIdle()
        assertEquals(tab1.id, controller.state.value.localTakeOverTabId)
        assertEquals("Revoke failed", errors.last())

        // Closing a different tab succeeds without clearing tab-1's takeover.
        failClose = false
        assertTrue(controller.closeTab(tab2.id))
        advanceUntilIdle()
        assertEquals(tab1.id, controller.state.value.localTakeOverTabId)

        // Successful revoke on tab-1 clears local takeover.
        failRevoke = false
        assertTrue(controller.revokeAccess(tab1.id))
        advanceUntilIdle()
        assertNull(controller.state.value.localTakeOverTabId)
        assertEquals(0L, controller.state.value.takeOverStartedAtMs)

        // Re-take over tab-1, fail close -> stays taken over; succeed close -> clears.
        assertTrue(controller.takeOver(tab1.id))
        advanceUntilIdle()
        failClose = true
        assertTrue(controller.closeTab(tab1.id))
        advanceUntilIdle()
        assertEquals(tab1.id, controller.state.value.localTakeOverTabId)
        assertEquals("Close failed", errors.last())

        failClose = false
        assertTrue(controller.closeTab(tab1.id))
        advanceUntilIdle()
        assertNull(controller.state.value.localTakeOverTabId)
        assertEquals(0L, controller.state.value.takeOverStartedAtMs)
    }

    @Test
    fun `reconcileTabs handles legacy hosts, desktop hand-back after host confirmation, and closed tabs`() = runTest {
        val tabAgent = agentTab("tab-1")
        val tabYou = tabAgent.copy(control = SessionBrowserTab.Control.YOU)
        val tabOther = agentTab("tab-2")
        val api = FakeBrowserControlApi(onFetchTabs = { listOf(tabAgent) })
        val controller = BrowserLiveControlController(
            scope = this,
            api = api,
            clockMs = { 3_000L },
        )

        assertTrue(controller.takeOver("tab-1"))
        advanceUntilIdle()

        // Host that does not yet report control=YOU keeps local takeover active.
        controller.reconcileTabs(listOf(tabAgent))
        assertEquals("tab-1", controller.state.value.localTakeOverTabId)
        assertFalse(controller.state.value.hostConfirmedTakeOver)
        assertEquals(SurfaceControlState.YOU, controller.resolveControl(tabAgent))

        // Once host confirms control=YOU, subsequent host transition back to AGENT clears local takeover.
        controller.reconcileTabs(listOf(tabYou))
        assertTrue(controller.state.value.hostConfirmedTakeOver)
        assertEquals("tab-1", controller.state.value.localTakeOverTabId)

        controller.reconcileTabs(listOf(tabAgent))
        assertNull(controller.state.value.localTakeOverTabId)
        assertEquals(0L, controller.state.value.takeOverStartedAtMs)
        assertFalse(controller.state.value.hostConfirmedTakeOver)
        assertEquals(SurfaceControlState.AGENT, controller.resolveControl(tabAgent))

        // Closing the taken-over tab on desktop clears local takeover immediately.
        assertTrue(controller.takeOver("tab-1"))
        advanceUntilIdle()
        assertEquals("tab-1", controller.state.value.localTakeOverTabId)

        controller.reconcileTabs(listOf(tabOther))
        assertNull(controller.state.value.localTakeOverTabId)
        assertEquals(0L, controller.state.value.takeOverStartedAtMs)
    }

    @Test
    fun `concurrent host release during failed handBack never resurrects stale local takeover`() = runTest {
        val tabAgent = agentTab("tab-1")
        val tabYou = tabAgent.copy(control = SessionBrowserTab.Control.YOU)
        val handBackGate = CompletableDeferred<Unit>()
        val api = FakeBrowserControlApi(
            onHandBack = {
                handBackGate.await()
                throw HostRpcException("forbidden", "Already handed back")
            },
            onFetchTabs = { listOf(tabYou) },
        )
        val errors = mutableListOf<String>()
        val controller = BrowserLiveControlController(
            scope = this,
            api = api,
            onError = { errors += it },
            clockMs = { 5_000L },
        )

        assertTrue(controller.takeOver("tab-1"))
        advanceUntilIdle()
        controller.reconcileTabs(listOf(tabYou))

        // Start handBack; while in flight, desktop hands back and pushes tabAgent.
        assertTrue(controller.handBack("tab-1"))
        controller.reconcileTabs(listOf(tabAgent))
        assertNull(controller.state.value.localTakeOverTabId)

        // Now handBack fails; local takeover must remain cleared instead of resurrecting "tab-1".
        handBackGate.complete(Unit)
        advanceUntilIdle()
        assertFalse(controller.state.value.busy)
        assertNull(controller.state.value.localTakeOverTabId)
        assertEquals(SurfaceControlState.AGENT, controller.resolveControl(tabAgent))
        assertEquals(listOf("Already handed back"), errors)
    }

    @Test
    fun `dispose cancels in-flight takeOver cleanly without committing state or surfacing error toast`() = runTest {
        val tab = agentTab("tab-1")
        val started = CompletableDeferred<Unit>()
        var sawCancellation = false
        val api = FakeBrowserControlApi(
            onTakeOver = {
                started.complete(Unit)
                try {
                    CompletableDeferred<Unit>().await()
                } catch (e: CancellationException) {
                    sawCancellation = true
                    throw e
                }
            },
        )
        val errors = mutableListOf<String>()
        val controller = BrowserLiveControlController(
            scope = this,
            api = api,
            onError = { errors += it },
        )

        assertTrue(controller.takeOver(tab.id))
        started.await()
        assertTrue(controller.state.value.busy)

        controller.dispose()
        advanceUntilIdle()

        assertTrue(sawCancellation)
        assertFalse(controller.state.value.busy)
        assertNull(controller.state.value.localTakeOverTabId)
        assertTrue(errors.isEmpty())
        assertFalse(controller.takeOver(tab.id))
    }

    @Test
    fun `HostClientBrowserLiveControlApi handles real wire unknown_method and takeover-handBack roundtrip`() = runTest {
        val recordedMethods = mutableListOf<Pair<String, JsonObject>>()
        var supportTakeOver = false
        val fakeChannel = object : HostChannel {
            override val events: Flow<HostEvent> = emptyFlow()

            override suspend fun request(method: String, params: JsonObject): JsonElement {
                recordedMethods += method to params
                return when (method) {
                    "browser.takeOver" -> {
                        if (!supportTakeOver) {
                            throw HostRpcException("unknown_method", "Unknown method: browser.takeOver")
                        }
                        JsonPrimitive(true)
                    }
                    "browser.handedBack" -> JsonPrimitive(true)
                    "browser.tabs" -> KettuJson.parseToJsonElement(
                        """{"tabs":[{"id":"tab-1","url":"https://example.com","title":"Example","active":true,"control":"agent"}]}""",
                    )
                    else -> error("unexpected method: $method")
                }
            }
        }
        val errors = mutableListOf<String>()
        var now = 100_000L
        val controller = BrowserLiveControlController(
            scope = this,
            api = HostClientBrowserLiveControlApi(HostClient(fakeChannel), sessionId = "sess-1"),
            onError = { errors += it },
            clockMs = { now },
            unknownMethodMessage = { "Update Kettu on your computer to control the browser from here." },
        )
        val tab = agentTab("tab-1")

        // Older host rejects browser.takeOver -> never enters YOU and never calls browser.handedBack.
        assertTrue(controller.takeOver("tab-1"))
        advanceUntilIdle()
        assertNull(controller.state.value.localTakeOverTabId)
        assertEquals(SurfaceControlState.AGENT, controller.resolveControl(tab))
        assertEquals(listOf("Update Kettu on your computer to control the browser from here."), errors)
        assertEquals(listOf("browser.takeOver"), recordedMethods.map { it.first })
        assertEquals("sess-1", recordedMethods.single().second.str("sessionId"))
        assertEquals("tab-1", recordedMethods.single().second.str("tabId"))

        // Newer host accepts browser.takeOver -> enters YOU, then hands back with elapsed durationMs.
        supportTakeOver = true
        assertTrue(controller.takeOver("tab-1"))
        advanceUntilIdle()
        assertEquals("tab-1", controller.state.value.localTakeOverTabId)
        assertEquals(SurfaceControlState.YOU, controller.resolveControl(tab))

        now = 103_450L
        assertTrue(controller.handBack("tab-1"))
        advanceUntilIdle()
        assertNull(controller.state.value.localTakeOverTabId)
        assertEquals(SurfaceControlState.AGENT, controller.resolveControl(tab))

        val handBackCall = recordedMethods.first { it.first == "browser.handedBack" }
        assertEquals("sess-1", handBackCall.second.str("sessionId"))
        assertEquals(3_450, handBackCall.second.int("durationMs"))
    }
}
