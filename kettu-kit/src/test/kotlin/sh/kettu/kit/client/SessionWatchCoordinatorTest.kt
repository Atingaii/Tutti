package sh.kettu.kit.client

import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.runBlocking
import kotlinx.serialization.json.JsonNull
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNotNull
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test
import sh.kettu.kit.core.HostRpcException
import sh.kettu.kit.core.str
import java.util.UUID

class SessionWatchCoordinatorTest {

    @Test
    fun `ref-counts managed consumers and sends watch and unwatch only on edges`() = runBlocking {
        val calls = mutableListOf<Pair<String, String>>()
        val channel = FixtureChannel()
            .handle("sessions.watch") { params ->
                calls += "watch" to (params.str("sessionId") ?: "")
                JsonNull
            }
            .handle("sessions.unwatch") { params ->
                calls += "unwatch" to (params.str("sessionId") ?: "")
                JsonNull
            }
        val scope = CoroutineScope(SupervisorJob() + Dispatchers.Unconfined)
        try {
            val coordinator = SessionWatchCoordinator(HostClient(channel), scope)
            coordinator.reconnected()

            val tokenA = UUID.randomUUID()
            val tokenB = UUID.randomUUID()

            coordinator.retain(tokenA, "sess-coord")
            coordinator.flush("sess-coord")
            assertTrue(coordinator.isWatching("sess-coord"))
            assertEquals(1, coordinator.consumerCount("sess-coord"))
            assertEquals(listOf("watch" to "sess-coord"), calls)

            // Second consumer for the same coordinator does not send a duplicate watch.
            coordinator.retain(tokenB, "sess-coord")
            coordinator.flush("sess-coord")
            assertEquals(2, coordinator.consumerCount("sess-coord"))
            assertEquals(listOf("watch" to "sess-coord"), calls)

            // Releasing one consumer keeps the watch active.
            coordinator.release(tokenA, "sess-coord")
            coordinator.flush("sess-coord")
            assertTrue(coordinator.isWatching("sess-coord"))
            assertEquals(1, coordinator.consumerCount("sess-coord"))
            assertEquals(listOf("watch" to "sess-coord"), calls)

            // Releasing the last consumer sends sessions.unwatch.
            coordinator.release(tokenB, "sess-coord")
            coordinator.flush("sess-coord")
            assertFalse(coordinator.isWatching("sess-coord"))
            assertEquals(0, coordinator.consumerCount("sess-coord"))
            assertEquals(listOf("watch" to "sess-coord", "unwatch" to "sess-coord"), calls)
        } finally {
            scope.cancel()
        }
    }

    @Test
    fun `coordinates external watch claims with managed consumers without premature unwatch`() = runBlocking {
        val calls = mutableListOf<Pair<String, String>>()
        val channel = FixtureChannel()
            .handle("sessions.watch") { params ->
                calls += "watch" to (params.str("sessionId") ?: "")
                JsonNull
            }
            .handle("sessions.unwatch") { params ->
                calls += "unwatch" to (params.str("sessionId") ?: "")
                JsonNull
            }
        val scope = CoroutineScope(SupervisorJob() + Dispatchers.Unconfined)
        try {
            val coordinator = SessionWatchCoordinator(HostClient(channel), scope)
            coordinator.reconnected()

            val sessionToken = UUID.randomUUID()
            val swarmToken = UUID.randomUUID()

            // SessionModel opens first via external watchAndOpen.
            coordinator.claimExternalWatch(sessionToken, "sess-coord")
            assertEquals(emptyList<Pair<String, String>>(), calls)

            // Swarm panel joins while SessionModel is open: no duplicate sessions.watch.
            coordinator.retain(swarmToken, "sess-coord")
            coordinator.flush("sess-coord")
            assertEquals(emptyList<Pair<String, String>>(), calls)

            // SessionModel closes while Swarm panel remains open: must NOT unwatch.
            coordinator.releaseExternalWatch(sessionToken, "sess-coord")
            coordinator.flush("sess-coord")
            assertTrue(coordinator.isWatching("sess-coord"))
            assertEquals(emptyList<Pair<String, String>>(), calls)

            // Swarm panel closes last: now unwatch runs once.
            coordinator.release(swarmToken, "sess-coord")
            coordinator.flush("sess-coord")
            assertFalse(coordinator.isWatching("sess-coord"))
            assertEquals(listOf("unwatch" to "sess-coord"), calls)

            // Reverse order: Swarm opens first -> SessionModel opens -> Swarm closes -> SessionModel closes.
            calls.clear()
            coordinator.retain(swarmToken, "sess-coord")
            coordinator.flush("sess-coord")
            assertEquals(listOf("watch" to "sess-coord"), calls)

            coordinator.claimExternalWatch(sessionToken, "sess-coord")
            coordinator.release(swarmToken, "sess-coord")
            coordinator.flush("sess-coord")
            assertTrue(coordinator.isWatching("sess-coord"))
            assertEquals(listOf("watch" to "sess-coord"), calls)

            coordinator.releaseExternalWatch(sessionToken, "sess-coord")
            coordinator.flush("sess-coord")
            assertFalse(coordinator.isWatching("sess-coord"))
            assertEquals(listOf("watch" to "sess-coord", "unwatch" to "sess-coord"), calls)
        } finally {
            scope.cancel()
        }
    }

    @Test
    fun `claimExternalWatch returns in-flight unwatch job so watchAndOpen waits for it`() = runBlocking {
        val unwatchGate = CompletableDeferred<Unit>()
        val calls = mutableListOf<String>()
        val channel = FixtureChannel()
            .handle("sessions.watch") {
                calls += "watch"
                JsonNull
            }
            .handle("sessions.unwatch") {
                calls += "unwatch-start"
                unwatchGate.await()
                calls += "unwatch-done"
                JsonNull
            }
        val scope = CoroutineScope(SupervisorJob() + Dispatchers.Unconfined)
        try {
            val coordinator = SessionWatchCoordinator(HostClient(channel), scope)
            coordinator.reconnected()

            val swarmToken = UUID.randomUUID()
            val sessionToken = UUID.randomUUID()

            coordinator.retain(swarmToken, "sess-coord")
            coordinator.release(swarmToken, "sess-coord")

            val pending = coordinator.claimExternalWatch(sessionToken, "sess-coord")
            assertNotNull(pending)
            assertTrue(pending!!.isActive)

            unwatchGate.complete(Unit)
            pending.join()
            assertEquals(listOf("watch", "unwatch-start", "unwatch-done"), calls)
        } finally {
            scope.cancel()
        }
    }

    @Test
    fun `handles reconnect, resume, offline mutations, failed external watch, and session removal`() = runBlocking {
        var failFirstWatch = true
        val calls = mutableListOf<Pair<String, String>>()
        val channel = FixtureChannel()
            .handle("sessions.watch") { params ->
                val sid = params.str("sessionId") ?: ""
                calls += "watch" to sid
                if (failFirstWatch && sid == "sess-flaky") {
                    failFirstWatch = false
                    throw HostRpcException("timeout", "transient")
                }
                JsonNull
            }
            .handle("sessions.unwatch") { params ->
                calls += "unwatch" to (params.str("sessionId") ?: "")
                JsonNull
            }
        val scope = CoroutineScope(SupervisorJob() + Dispatchers.Unconfined)
        try {
            val coordinator = SessionWatchCoordinator(HostClient(channel), scope)
            coordinator.reconnected()

            val tokCoord = UUID.randomUUID()
            val tokExternal = UUID.randomUUID()
            val tokFlaky = UUID.randomUUID()

            // Managed watch + external watch on separate sessions.
            coordinator.retain(tokCoord, "sess-coord")
            coordinator.claimExternalWatch(tokExternal, "sess-open")
            coordinator.flush()
            assertEquals(listOf("watch" to "sess-coord"), calls)

            // Resumed connection does not re-send unchanged watches.
            coordinator.disconnected()
            coordinator.resumed()
            coordinator.flush()
            assertEquals(listOf("watch" to "sess-coord"), calls)

            // Fresh non-resume reconnect re-sends managed watch, skips external-only session.
            coordinator.disconnected()
            coordinator.reconnected()
            coordinator.flush()
            assertEquals(listOf("watch" to "sess-coord", "watch" to "sess-coord"), calls)

            // Offline release + resume sends unwatch to clean up preserved host state.
            coordinator.disconnected()
            coordinator.release(tokCoord, "sess-coord")
            coordinator.resumed()
            coordinator.flush()
            assertEquals(
                listOf("watch" to "sess-coord", "watch" to "sess-coord", "unwatch" to "sess-coord"),
                calls,
            )

            // Transient watch error resets to Unknown and retries on next resume.
            calls.clear()
            coordinator.retain(tokFlaky, "sess-flaky")
            coordinator.flush("sess-flaky")
            assertEquals(listOf("watch" to "sess-flaky"), calls)
            coordinator.disconnected()
            coordinator.resumed()
            coordinator.flush("sess-flaky")
            assertEquals(listOf("watch" to "sess-flaky", "watch" to "sess-flaky"), calls)

            // SessionRemoved clears synced state so releasing sends no unwatch.
            calls.clear()
            coordinator.onSessionRemoved("sess-flaky")
            coordinator.release(tokFlaky, "sess-flaky")
            coordinator.flush("sess-flaky")
            assertEquals(emptyList<Pair<String, String>>(), calls)

            // External watch failure triggers managed watch recovery.
            calls.clear()
            val tokShared = UUID.randomUUID()
            coordinator.claimExternalWatch(tokExternal, "sess-shared")
            coordinator.retain(tokShared, "sess-shared")
            assertEquals(emptyList<Pair<String, String>>(), calls)
            coordinator.onExternalWatchFailed(tokExternal, "sess-shared")
            coordinator.flush("sess-shared")
            assertEquals(listOf("watch" to "sess-shared"), calls)
        } finally {
            scope.cancel()
        }
    }
}
