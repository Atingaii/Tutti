package cn.sparkon.tutti.ui.marketplace

import androidx.compose.runtime.AbstractApplier
import androidx.compose.runtime.BroadcastFrameClock
import androidx.compose.runtime.Composable
import androidx.compose.runtime.Composition
import androidx.compose.runtime.Recomposer
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshots.Snapshot
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.cancelAndJoin
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableSharedFlow
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.test.StandardTestDispatcher
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.advanceUntilIdle
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.put
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNotNull
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test
import cn.sparkon.tutti.app.HostModel
import sh.kettu.kit.core.HostChannel
import sh.kettu.kit.core.HostEvent
import sh.kettu.kit.core.HostRpcException
import sh.kettu.kit.model.ConnectStart
import sh.kettu.kit.model.McpSpec
import sh.kettu.kit.remote.KnownHost

@OptIn(ExperimentalCoroutinesApi::class)
class McpConnectCancellationTest {

    private class NoOpApplier : AbstractApplier<Unit>(Unit) {
        override fun insertTopDown(index: Int, instance: Unit) = Unit
        override fun insertBottomUp(index: Int, instance: Unit) = Unit
        override fun remove(index: Int, count: Int) = Unit
        override fun move(from: Int, to: Int, count: Int) = Unit
        override fun onClear() = Unit
    }

    private class FakeMarketCancelChannel(
        private val onCancelConnect: suspend (loginId: String) -> Unit = {},
    ) : HostChannel {
        private val _events = MutableSharedFlow<HostEvent>(replay = 0, extraBufferCapacity = 16)
        override val events: Flow<HostEvent> = _events

        val cancelledLoginIds = mutableListOf<String>()
        var completedCancelCount = 0
            private set

        override suspend fun request(method: String, params: JsonObject): JsonElement {
            check(method == "market.cancelConnect") { "Unexpected RPC method: $method" }
            val loginId = params["loginId"]?.jsonPrimitive?.content.orEmpty()
            cancelledLoginIds += loginId
            onCancelConnect(loginId)
            completedCancelCount++
            return JsonNull
        }
    }

    private fun testHost(
        channel: HostChannel,
        dispatcher: CoroutineDispatcher,
        name: String = "Studio",
        keyByte: Byte = 0x11,
    ): HostModel = HostModel(
        knownHost = KnownHost(name = name, publicKey = ByteArray(32) { keyByte }),
        channel = channel,
        deviceCache = null,
        dispatcher = dispatcher,
    )

    private suspend fun TestScope.withComposition(
        content: @Composable () -> Unit,
        block: suspend (pumpFrame: () -> Unit) -> Unit,
    ) {
        val frameClock = BroadcastFrameClock()
        val recomposer = Recomposer(coroutineContext + frameClock)
        val recomposeJob = launch(frameClock, start = CoroutineStart.UNDISPATCHED) {
            recomposer.runRecomposeAndApplyChanges()
        }
        val composition = Composition(NoOpApplier(), recomposer)
        var frameNanos = 0L
        val pumpFrame: () -> Unit = {
            testScheduler.runCurrent()
            Snapshot.sendApplyNotifications()
            testScheduler.runCurrent()
            frameNanos += 16_000_000L
            frameClock.sendFrame(frameNanos)
            testScheduler.runCurrent()
        }
        try {
            composition.setContent(content)
            pumpFrame()
            block(pumpFrame)
        } finally {
            composition.dispose()
            recomposer.cancel()
            recomposeJob.cancelAndJoin()
        }
    }

    @Test
    fun `cancelMarketConnect completes on HostModel scope after dialog scope cancels immediately`() = runTest {
        val dispatcher = StandardTestDispatcher(testScheduler)
        val rpcGate = CompletableDeferred<Unit>()
        val channel = FakeMarketCancelChannel { rpcGate.await() }
        val host = testHost(channel, dispatcher)
        val dialogScope = CoroutineScope(SupervisorJob() + dispatcher)
        try {
            val job = host.cancelMarketConnect("login-oauth-1")
            assertNotNull(job)
            dialogScope.cancel()
            runCurrent()

            assertFalse(dialogScope.isActive)
            assertEquals(listOf("login-oauth-1"), channel.cancelledLoginIds)
            assertEquals(0, channel.completedCancelCount)

            rpcGate.complete(Unit)
            advanceUntilIdle()

            assertEquals(1, channel.completedCancelCount)
            assertTrue(job!!.isCompleted && !job.isCancelled)
        } finally {
            dialogScope.cancel()
            host.stop()
        }
    }

    @Test
    fun `cancelMarketConnect ignores blank IDs, swallows RPC errors without cancelling host scope, and stops after host stop`() = runTest {
        val dispatcher = StandardTestDispatcher(testScheduler)
        var shouldFail = true
        val channel = FakeMarketCancelChannel {
            if (shouldFail) {
                throw HostRpcException("not_found", "Login session already expired")
            }
        }
        val host = testHost(channel, dispatcher)
        try {
            assertNull(host.cancelMarketConnect(""))
            assertNull(host.cancelMarketConnect("   "))
            advanceUntilIdle()
            assertTrue(channel.cancelledLoginIds.isEmpty())

            val failedJob = host.cancelMarketConnect("login-expired")
            assertNotNull(failedJob)
            advanceUntilIdle()
            assertEquals(listOf("login-expired"), channel.cancelledLoginIds)
            assertEquals(0, channel.completedCancelCount)

            // HostModel scope remains healthy after an expected RPC error.
            shouldFail = false
            val followUpJob = host.cancelMarketConnect("login-next")
            assertNotNull(followUpJob)
            advanceUntilIdle()
            assertEquals(listOf("login-expired", "login-next"), channel.cancelledLoginIds)
            assertEquals(1, channel.completedCancelCount)

            host.stop()
            assertNull(host.cancelMarketConnect("login-after-stop"))
            advanceUntilIdle()
            assertEquals(listOf("login-expired", "login-next"), channel.cancelledLoginIds)
        } finally {
            host.stop()
        }
    }

    @Test
    fun `PendingMcpLoginHandle cancels at most once and skips completed or blank logins`() {
        val dispatched = mutableListOf<String>()

        val pending = PendingMcpLoginHandle("login-1") { dispatched += it }
        assertTrue(pending.cancelIfPending())
        assertFalse(pending.cancelIfPending())
        assertEquals(listOf("login-1"), dispatched)

        val completed = PendingMcpLoginHandle("login-2") { dispatched += it }
        completed.markCompleted()
        assertFalse(completed.cancelIfPending())
        assertEquals(listOf("login-1"), dispatched)

        val blank = PendingMcpLoginHandle("   ") { dispatched += it }
        assertFalse(blank.cancelIfPending())
        assertEquals(listOf("login-1"), dispatched)
    }

    @Test
    fun `pendingLoginIdFor and waitingLoginIdFor extract only interactive waiting login IDs`() {
        val device = ConnectStart.Device(
            loginId = "login-device",
            userCode = "ABCD-1234",
            verificationUri = "https://github.com/login/device",
            expiresAt = 1_000_000.0,
        )
        assertEquals(
            "login-browser",
            pendingLoginIdFor(ConnectStart.Browser("login-browser", "https://example.com/auth")),
        )
        assertEquals("login-device", pendingLoginIdFor(device))
        assertNull(pendingLoginIdFor(ConnectStart.Open("login-open")))
        assertNull(pendingLoginIdFor(null))

        val spec = McpSpec(
            json = buildJsonObject {
                put("type", "http")
                put("url", "https://mcp.example.com")
                put("oauth", buildJsonObject { put("flow", "browser") })
            },
        )
        assertNull(
            waitingLoginIdFor(
                McpInstallFlowStage.Configure(
                    serverId = "srv-1",
                    title = "Example",
                    source = "registry",
                    version = "1.0.0",
                    spec = spec,
                    website = null,
                ),
            ),
        )
        assertNull(
            waitingLoginIdFor(
                McpInstallFlowStage.ConfirmSignIn(
                    serverId = "srv-1",
                    title = "Example",
                    domain = "example.com",
                    agentSummary = "All agents",
                ),
            ),
        )
        assertEquals(
            "login-wb",
            waitingLoginIdFor(
                McpInstallFlowStage.WaitingBrowser(
                    serverId = "srv-1",
                    title = "Example",
                    loginId = "login-wb",
                    authUrl = "https://example.com/auth",
                    domain = "example.com",
                    agentSummary = "All agents",
                ),
            ),
        )
        assertEquals(
            "login-device",
            waitingLoginIdFor(
                McpInstallFlowStage.WaitingDevice(
                    serverId = "srv-1",
                    title = "Example",
                    device = device,
                    domain = "github.com",
                ),
            ),
        )
        assertNull(
            waitingLoginIdFor(
                McpInstallFlowStage.Ready(
                    serverId = "srv-1",
                    title = "Example",
                    account = "alice",
                    agentSummary = "All agents",
                    tryPrompt = "Use Example",
                ),
            ),
        )
    }

    @Test
    fun `explicit dismiss sends cancelConnect once on HostModel scope even when dialog scope cancels immediately`() = runTest {
        val dispatcher = StandardTestDispatcher(testScheduler)
        val rpcGate = CompletableDeferred<Unit>()
        val channel = FakeMarketCancelChannel { rpcGate.await() }
        val host = testHost(channel, dispatcher)
        var showSheet by mutableStateOf(true)
        var capturedLocalScope: CoroutineScope? = null
        var cancelAndClose: (() -> Unit)? = null

        try {
            withComposition(
                content = {
                    if (showSheet) {
                        val localScope = rememberCoroutineScope()
                        capturedLocalScope = localScope
                        val handle = rememberPendingMcpLoginHandle(host = host, loginId = "login-dismiss-1")
                        cancelAndClose = {
                            handle?.cancelIfPending()
                            showSheet = false
                        }
                    }
                },
            ) { pumpFrame ->
                assertNotNull(capturedLocalScope)
                assertTrue(capturedLocalScope!!.isActive)
                assertTrue(channel.cancelledLoginIds.isEmpty())

                cancelAndClose!!.invoke()
                pumpFrame()

                assertFalse(capturedLocalScope!!.isActive, "Dialog local scope should be cancelled on dismiss")
                assertEquals(listOf("login-dismiss-1"), channel.cancelledLoginIds)

                rpcGate.complete(Unit)
                advanceUntilIdle()
                assertEquals(1, channel.completedCancelCount)
            }
        } finally {
            host.stop()
        }
    }

    @Test
    fun `disposing waiting dialog without explicit cancel still sends cancelConnect on HostModel scope`() = runTest {
        val dispatcher = StandardTestDispatcher(testScheduler)
        val rpcGate = CompletableDeferred<Unit>()
        val channel = FakeMarketCancelChannel { rpcGate.await() }
        val host = testHost(channel, dispatcher)
        var showSheet by mutableStateOf(true)
        var capturedLocalScope: CoroutineScope? = null

        try {
            withComposition(
                content = {
                    if (showSheet) {
                        val localScope = rememberCoroutineScope()
                        capturedLocalScope = localScope
                        rememberPendingMcpLoginHandle(host = host, loginId = "login-dispose-1")
                    }
                },
            ) { pumpFrame ->
                assertTrue(capturedLocalScope!!.isActive)

                // Parent removes sheet directly (e.g. back navigation / screen pop).
                showSheet = false
                pumpFrame()

                assertFalse(capturedLocalScope!!.isActive, "Dialog local scope should be cancelled on dispose")
                assertEquals(listOf("login-dispose-1"), channel.cancelledLoginIds)

                rpcGate.complete(Unit)
                advanceUntilIdle()
                assertEquals(1, channel.completedCancelCount)
            }
        } finally {
            host.stop()
        }
    }

    @Test
    fun `marking login completed before transitioning out of waiting or dismissing skips cancelConnect`() = runTest {
        val dispatcher = StandardTestDispatcher(testScheduler)
        val channel = FakeMarketCancelChannel()
        val host = testHost(channel, dispatcher)
        var waitingLoginId by mutableStateOf<String?>("login-complete-1")
        var showSheet by mutableStateOf(true)
        var activeHandle: PendingMcpLoginHandle? = null

        try {
            withComposition(
                content = {
                    if (showSheet) {
                        activeHandle = rememberPendingMcpLoginHandle(host = host, loginId = waitingLoginId)
                    }
                },
            ) { pumpFrame ->
                assertNotNull(activeHandle)
                // Mimics MarketMcpInstallFlowSheet transitioning WaitingBrowser -> Ready.
                activeHandle!!.markCompleted()
                waitingLoginId = null
                pumpFrame()

                showSheet = false
                pumpFrame()
                advanceUntilIdle()

                assertTrue(channel.cancelledLoginIds.isEmpty())
            }
        } finally {
            host.stop()
        }
    }

    @Test
    fun `switching hosts or reopening with the same static loginId cancels each pending login on its owning host`() = runTest {
        val dispatcher = StandardTestDispatcher(testScheduler)
        val channelA = FakeMarketCancelChannel()
        val channelB = FakeMarketCancelChannel()
        val hostA = testHost(channelA, dispatcher, name = "Mac A", keyByte = 0x11)
        val hostB = testHost(channelB, dispatcher, name = "Mac B", keyByte = 0x22)
        var activeHost by mutableStateOf(hostA)
        var showSheet by mutableStateOf(true)

        try {
            withComposition(
                content = {
                    if (showSheet) {
                        rememberPendingMcpLoginHandle(host = activeHost, loginId = "demo-login-gh")
                    }
                },
            ) { pumpFrame ->
                // Switch host while waiting -> cancels previous pending login on hostA.
                activeHost = hostB
                pumpFrame()
                advanceUntilIdle()
                assertEquals(listOf("demo-login-gh"), channelA.cancelledLoginIds)
                assertTrue(channelB.cancelledLoginIds.isEmpty())

                // Dismiss on hostB -> cancels first hostB login.
                showSheet = false
                pumpFrame()
                advanceUntilIdle()
                assertEquals(listOf("demo-login-gh"), channelB.cancelledLoginIds)

                // Reopen on hostB with the same static demo loginId and dismiss -> cancels again.
                showSheet = true
                pumpFrame()
                showSheet = false
                pumpFrame()
                advanceUntilIdle()
                assertEquals(listOf("demo-login-gh", "demo-login-gh"), channelB.cancelledLoginIds)
            }
        } finally {
            hostA.stop()
            hostB.stop()
        }
    }
}
