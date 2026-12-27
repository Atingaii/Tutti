package cn.sparkon.tutti.ui.changes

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
import kotlinx.coroutines.CancellationException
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
import kotlinx.serialization.json.encodeToJsonElement
import kotlinx.serialization.json.jsonPrimitive
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNotEquals
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test
import cn.sparkon.tutti.app.HostModel
import sh.kettu.kit.core.HostChannel
import sh.kettu.kit.core.HostEvent
import sh.kettu.kit.core.HostRpcException
import sh.kettu.kit.core.KettuJson
import sh.kettu.kit.model.GitStatus
import sh.kettu.kit.remote.KnownHost

@OptIn(ExperimentalCoroutinesApi::class)
class ChangesGitWatchTest {

    private class NoOpApplier : AbstractApplier<Unit>(Unit) {
        override fun insertTopDown(index: Int, instance: Unit) = Unit
        override fun insertBottomUp(index: Int, instance: Unit) = Unit
        override fun remove(index: Int, count: Int) = Unit
        override fun move(from: Int, to: Int, count: Int) = Unit
        override fun onClear() = Unit
    }

    private data class RecordedGitCall(
        val method: String,
        val projectPath: String,
        val watcher: String?,
    )

    private class FakeGitWatchChannel(
        private val onStatus: suspend (projectPath: String, watcher: String?) -> Unit = { _, _ -> },
        private val onUnwatch: suspend (projectPath: String, watcher: String?) -> Unit = { _, _ -> },
    ) : HostChannel {
        private val _events = MutableSharedFlow<HostEvent>(replay = 0, extraBufferCapacity = 16)
        override val events: Flow<HostEvent> = _events

        val calls = mutableListOf<RecordedGitCall>()
        val activeWatchers = linkedSetOf<Pair<String, String?>>()

        override suspend fun request(method: String, params: JsonObject): JsonElement {
            val projectPath = params["projectPath"]?.jsonPrimitive?.content.orEmpty()
            val watcher = params["watcher"]?.jsonPrimitive?.content
            when (method) {
                "git.status" -> {
                    calls += RecordedGitCall(method, projectPath, watcher)
                    onStatus(projectPath, watcher)
                    activeWatchers += (projectPath to watcher)
                    return KettuJson.encodeToJsonElement(sampleStatus(projectPath))
                }
                "git.unwatch" -> {
                    calls += RecordedGitCall(method, projectPath, watcher)
                    onUnwatch(projectPath, watcher)
                    activeWatchers -= (projectPath to watcher)
                    return JsonNull
                }
                else -> error("Unexpected RPC method: $method")
            }
        }
    }

    private fun testHost(
        channel: HostChannel,
        dispatcher: CoroutineDispatcher,
        keyByte: Byte = 0x22,
    ): HostModel = HostModel(
        knownHost = KnownHost(
            name = "Studio",
            publicKey = ByteArray(32) { keyByte },
        ),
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
    fun `closing changes panel still delivers gitUnwatch on HostModel scope after page scope cancels`() = runTest {
        val dispatcher = StandardTestDispatcher(testScheduler)
        val unwatchGate = CompletableDeferred<Unit>()
        val channel = FakeGitWatchChannel(
            onUnwatch = { _, _ -> unwatchGate.await() },
        )
        val host = testHost(channel, dispatcher)
        var showPanel by mutableStateOf(true)
        var capturedPageScope: CoroutineScope? = null
        var capturedHandle: ChangesGitWatchHandle? = null
        var nextId = 0

        try {
            withComposition(
                content = {
                    if (showPanel) {
                        capturedPageScope = rememberCoroutineScope()
                        capturedHandle = rememberChangesGitWatch(
                            host = host,
                            projectPath = "/repo/alpha",
                            watcherIdFactory = { "watcher-${++nextId}" },
                        )
                    }
                },
            ) { pumpFrame ->
                val handle = requireNotNull(capturedHandle)
                val pageScope = requireNotNull(capturedPageScope)
                assertTrue(pageScope.isActive)

                handle.loadStatus()
                assertEquals(setOf("/repo/alpha" to "watcher-1"), channel.activeWatchers)

                // Dispose the panel, cancelling its composition-scoped coroutine scope.
                showPanel = false
                pumpFrame()

                assertFalse(pageScope.isActive, "Expected page coroutine scope to be cancelled on panel close")
                assertTrue(handle.isDisposed)
                // Unwatch is already dispatched on HostModel's scope and awaiting the RPC gate.
                assertEquals(
                    listOf(
                        RecordedGitCall("git.status", "/repo/alpha", "watcher-1"),
                        RecordedGitCall("git.unwatch", "/repo/alpha", "watcher-1"),
                    ),
                    channel.calls,
                )
                assertEquals(1, host.activeGitWatchOperationCount())

                unwatchGate.complete(Unit)
                advanceUntilIdle()

                assertTrue(channel.activeWatchers.isEmpty(), "Host watcher should be released after panel disposal")
                assertEquals(0, host.activeGitWatchOperationCount())
            }
        } finally {
            host.stop()
        }
    }

    @Test
    fun `switching projectPath unwatches previous target and keeps watching new target`() = runTest {
        val dispatcher = StandardTestDispatcher(testScheduler)
        val channel = FakeGitWatchChannel()
        val host = testHost(channel, dispatcher)
        var projectPath by mutableStateOf("/repo/alpha")
        var showPanel by mutableStateOf(true)
        var currentHandle: ChangesGitWatchHandle? = null
        var nextId = 0

        try {
            withComposition(
                content = {
                    if (showPanel) {
                        currentHandle = rememberChangesGitWatch(
                            host = host,
                            projectPath = projectPath,
                            watcherIdFactory = { "watcher-${++nextId}" },
                        )
                    }
                },
            ) { pumpFrame ->
                val alphaHandle = requireNotNull(currentHandle)
                alphaHandle.loadStatus()
                assertEquals(setOf("/repo/alpha" to "watcher-1"), channel.activeWatchers)

                // Switch to a different project while the panel stays open.
                projectPath = "/repo/beta"
                pumpFrame()
                advanceUntilIdle()

                val betaHandle = requireNotNull(currentHandle)
                assertNotEquals(alphaHandle.watcherId, betaHandle.watcherId)
                assertTrue(alphaHandle.isDisposed)
                assertFalse(betaHandle.isDisposed)
                assertTrue(channel.activeWatchers.isEmpty(), "Old project watcher should have been unwatched")

                betaHandle.loadStatus()
                assertEquals(setOf("/repo/beta" to "watcher-2"), channel.activeWatchers)

                // Closing the panel releases the new target as well.
                showPanel = false
                pumpFrame()
                advanceUntilIdle()

                assertTrue(channel.activeWatchers.isEmpty())
                assertEquals(
                    listOf(
                        RecordedGitCall("git.status", "/repo/alpha", "watcher-1"),
                        RecordedGitCall("git.unwatch", "/repo/alpha", "watcher-1"),
                        RecordedGitCall("git.status", "/repo/beta", "watcher-2"),
                        RecordedGitCall("git.unwatch", "/repo/beta", "watcher-2"),
                    ),
                    channel.calls,
                )
                assertEquals(0, host.activeGitWatchOperationCount())
            }
        } finally {
            host.stop()
        }
    }

    @Test
    fun `switching host instance unwatches previous host even when host id is reused`() = runTest {
        val dispatcher = StandardTestDispatcher(testScheduler)
        val channelA = FakeGitWatchChannel()
        val channelB = FakeGitWatchChannel()
        val hostA = testHost(channelA, dispatcher, keyByte = 0x22)
        val hostB = testHost(channelB, dispatcher, keyByte = 0x22)
        assertEquals(hostA.id, hostB.id)
        var activeHost by mutableStateOf(hostA)
        var showPanel by mutableStateOf(true)
        var currentHandle: ChangesGitWatchHandle? = null
        var nextId = 0

        try {
            withComposition(
                content = {
                    if (showPanel) {
                        currentHandle = rememberChangesGitWatch(
                            host = activeHost,
                            projectPath = "/repo/shared",
                            watcherIdFactory = { "watcher-${++nextId}" },
                        )
                    }
                },
            ) { pumpFrame ->
                requireNotNull(currentHandle).loadStatus()
                assertEquals(setOf("/repo/shared" to "watcher-1"), channelA.activeWatchers)

                activeHost = hostB
                pumpFrame()
                advanceUntilIdle()

                assertTrue(channelA.activeWatchers.isEmpty(), "Replaced HostModel instance must receive git.unwatch")
                assertEquals(
                    listOf(
                        RecordedGitCall("git.status", "/repo/shared", "watcher-1"),
                        RecordedGitCall("git.unwatch", "/repo/shared", "watcher-1"),
                    ),
                    channelA.calls,
                )

                requireNotNull(currentHandle).loadStatus()
                assertEquals(setOf("/repo/shared" to "watcher-2"), channelB.activeWatchers)

                showPanel = false
                pumpFrame()
                advanceUntilIdle()

                assertTrue(channelB.activeWatchers.isEmpty())
                assertEquals(
                    listOf(
                        RecordedGitCall("git.status", "/repo/shared", "watcher-2"),
                        RecordedGitCall("git.unwatch", "/repo/shared", "watcher-2"),
                    ),
                    channelB.calls,
                )
            }
        } finally {
            hostA.stop()
            hostB.stop()
        }
    }

    @Test
    fun `disposing while gitStatus is in flight orders gitUnwatch after gitStatus and blocks post-dispose re-watch`() = runTest {
        val dispatcher = StandardTestDispatcher(testScheduler)
        val statusGate = CompletableDeferred<Unit>()
        val channel = FakeGitWatchChannel(
            onStatus = { _, _ -> statusGate.await() },
        )
        val host = testHost(channel, dispatcher)
        val pageScope = CoroutineScope(SupervisorJob() + dispatcher)
        val handle = ChangesGitWatchHandle(host, "/repo/race", "watcher-race")

        try {
            var loadCancelled = false
            val loadJob = pageScope.launch {
                try {
                    handle.loadStatus()
                } catch (_: CancellationException) {
                    loadCancelled = true
                }
            }
            runCurrent()
            assertEquals(listOf(RecordedGitCall("git.status", "/repo/race", "watcher-race")), channel.calls)

            // Panel closes before git.status returns.
            handle.dispose()
            // Calling dispose twice is idempotent and must not queue duplicate unwatches.
            assertNull(handle.dispose())
            pageScope.cancel()
            runCurrent()

            assertTrue(loadCancelled, "Cancelled page coroutine should stop waiting immediately")
            assertEquals(
                listOf(RecordedGitCall("git.status", "/repo/race", "watcher-race")),
                channel.calls,
                "git.unwatch must wait for in-flight git.status on the same watcher key",
            )

            // Let git.status finish on the host; git.unwatch runs immediately afterwards.
            statusGate.complete(Unit)
            loadJob.join()
            advanceUntilIdle()

            assertEquals(
                listOf(
                    RecordedGitCall("git.status", "/repo/race", "watcher-race"),
                    RecordedGitCall("git.unwatch", "/repo/race", "watcher-race"),
                ),
                channel.calls,
            )
            assertTrue(channel.activeWatchers.isEmpty())
            assertEquals(0, host.activeGitWatchOperationCount())

            // A stale post-dispose refresh must refuse to send another git.status.
            var postDisposeCancelled = false
            try {
                handle.loadStatus()
            } catch (_: CancellationException) {
                postDisposeCancelled = true
            }
            advanceUntilIdle()
            assertTrue(postDisposeCancelled)
            assertEquals(2, channel.calls.size)
        } finally {
            pageScope.cancel()
            host.stop()
        }
    }

    @Test
    fun `unwatchGit handles blank paths, swallows RPC errors without killing host scope, and cleans up on host stop`() = runTest {
        val dispatcher = StandardTestDispatcher(testScheduler)
        var failNextUnwatch = true
        val blockSecondUnwatch = CompletableDeferred<Unit>()
        val channel = FakeGitWatchChannel(
            onUnwatch = { path, _ ->
                if (failNextUnwatch) {
                    failNextUnwatch = false
                    throw HostRpcException("offline", "Host disconnected")
                }
                if (path == "/repo/pending-stop") {
                    blockSecondUnwatch.await()
                }
            },
        )
        val host = testHost(channel, dispatcher)

        try {
            // Blank paths are ignored without issuing an invalid RPC.
            assertNull(host.unwatchGit("", "watcher-blank"))
            assertNull(host.unwatchGit("   ", "watcher-blank"))
            advanceUntilIdle()
            assertTrue(channel.calls.isEmpty())

            // First unwatch throws RPC error; host scope must remain healthy for later cleanups.
            host.unwatchGit("/repo/err", "watcher-err")
            advanceUntilIdle()
            assertEquals(0, host.activeGitWatchOperationCount())

            host.unwatchGit("/repo/ok", "watcher-ok")
            advanceUntilIdle()
            assertEquals(
                listOf(
                    RecordedGitCall("git.unwatch", "/repo/err", "watcher-err"),
                    RecordedGitCall("git.unwatch", "/repo/ok", "watcher-ok"),
                ),
                channel.calls,
            )
            assertEquals(0, host.activeGitWatchOperationCount())

            // Stopping the host cancels in-flight unwatches and rejects late calls without leaking entries.
            host.unwatchGit("/repo/pending-stop", "watcher-stop")
            runCurrent()
            assertEquals(1, host.activeGitWatchOperationCount())

            host.stop()
            runCurrent()
            assertEquals(0, host.activeGitWatchOperationCount())
            assertNull(host.unwatchGit("/repo/after-stop", "watcher-late"))
            assertTrue(host.watchGitStatusAsync("/repo/after-stop", "watcher-late").isCancelled)
            assertEquals(0, host.activeGitWatchOperationCount())
        } finally {
            host.stop()
        }
    }

    companion object {
        private fun sampleStatus(projectPath: String): GitStatus = GitStatus(
            projectPath = projectPath,
            repo = GitStatus.Repository(root = projectPath, gitDir = "$projectPath/.git"),
            head = GitStatus.Head(branch = "dev", oid = "0123456789abcdef"),
        )
    }
}
