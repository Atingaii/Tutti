package sh.kettu.kit.remote

import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.async
import kotlinx.coroutines.delay
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test
import java.io.IOException
import java.util.Collections
import java.util.concurrent.ConcurrentHashMap

class RelayDialTimeoutFailureTest {

    private class SilentRelaySocket(
        private val onOpened: () -> Unit = {},
    ) : RelaySocket {
        private val gate = CompletableDeferred<Unit>()
        @Volatile
        var closed: Boolean = false
            private set

        override suspend fun open() {
            onOpened()
        }

        override fun send(message: RelaySocketMessage) = Unit

        override suspend fun receive(): RelaySocketMessage {
            gate.await()
            throw RelaySocketClosedException(1006)
        }

        override suspend fun drained(below: Int) = Unit

        override fun close() {
            closed = true
            gate.cancel()
        }
    }

    private class JoiningRelaySocket : RelaySocket {
        private var joinedSent = false
        private val hold = CompletableDeferred<Unit>()

        override suspend fun open() = Unit
        override fun send(message: RelaySocketMessage) = Unit

        override suspend fun receive(): RelaySocketMessage {
            if (!joinedSent) {
                joinedSent = true
                return RelaySocketMessage.Text("""{"type":"joined"}""")
            }
            hold.await()
            throw RelaySocketClosedException(1000)
        }

        override suspend fun drained(below: Int) = Unit

        override fun close() {
            hold.cancel()
        }
    }

    private class FailingOpenRelaySocket(
        private val error: Throwable = IOException("connect failed"),
    ) : RelaySocket {
        override suspend fun open() {
            throw error
        }

        override fun send(message: RelaySocketMessage) = Unit
        override suspend fun receive(): RelaySocketMessage = throw error
        override suspend fun drained(below: Int) = Unit
        override fun close() = Unit
    }

    private fun originFromUrl(url: String): String =
        url.replaceFirst("wss://", "https://").substringBefore("/v1/")

    @Test
    fun `round timeout reports UNREACHABLE once for every started silent relay and nothing for unstarted relays`() = runBlocking {
        val relays = listOf(
            RelayEndpoint("https://r1.relay.kettu.sh"),
            RelayEndpoint("https://r2.relay.kettu.sh"),
            RelayEndpoint("https://r3.relay.kettu.sh"),
            RelayEndpoint("https://r4.relay.kettu.sh"),
        )
        val started = Collections.synchronizedSet(LinkedHashSet<String>())
        val reported = Collections.synchronizedList(mutableListOf<Pair<String, RelayAttempt>>())

        val result = RelayDial.dial(
            relays = relays,
            id = "hostid",
            token = "tok",
            timeoutMs = 110L,
            staggerMs = 45L,
            open = { url, _ ->
                val origin = originFromUrl(url)
                SilentRelaySocket(onOpened = { started.add(origin) })
            },
            attempted = { origin, attempt -> reported.add(origin to attempt) },
        )

        assertEquals(RelayDialResult.Unreachable, result)
        assertTrue(started.size >= 2, "Expected at least two staggered relays to start, got $started")
        assertTrue(started.size < relays.size, "Expected tail relays to remain unstarted before timeout, got $started")
        assertEquals(started.size, reported.size, "Each started silent relay must be reported once: $reported")
        assertEquals(started, reported.map { it.first }.toSet())
        assertTrue(reported.all { it.second == RelayAttempt.UNREACHABLE }, reported.toString())
    }

    @Test
    fun `round timeout in priority mode reports UNREACHABLE once for each started silent relay`() = runBlocking {
        val relays = listOf(
            RelayEndpoint("https://p1.relay.kettu.sh", tier = 0),
            RelayEndpoint("https://p2.relay.kettu.sh", tier = 0),
            RelayEndpoint("https://p3.relay.kettu.sh", tier = 1),
        )
        val started = Collections.synchronizedSet(LinkedHashSet<String>())
        val reported = Collections.synchronizedList(mutableListOf<Pair<String, RelayAttempt>>())

        val result = RelayDial.dial(
            relays = relays,
            id = "hostid",
            token = "tok",
            timeoutMs = 90L,
            mode = RelayRoutingMode.PRIORITY,
            tierStaggerMs = 500L,
            open = { url, _ ->
                val origin = originFromUrl(url)
                SilentRelaySocket(onOpened = { started.add(origin) })
            },
            attempted = { origin, attempt -> reported.add(origin to attempt) },
        )

        assertEquals(RelayDialResult.Unreachable, result)
        assertEquals(setOf("https://p1.relay.kettu.sh", "https://p2.relay.kettu.sh"), started)
        assertEquals(2, reported.size)
        assertEquals(started, reported.map { it.first }.toSet())
        assertTrue(reported.all { it.second == RelayAttempt.UNREACHABLE })
    }

    @Test
    fun `external cancellation reports nothing to attempted`() = runBlocking {
        val relays = listOf(
            RelayEndpoint("https://c1.relay.kettu.sh"),
            RelayEndpoint("https://c2.relay.kettu.sh"),
        )
        val firstOpened = CompletableDeferred<Unit>()
        val reported = Collections.synchronizedList(mutableListOf<Pair<String, RelayAttempt>>())

        val dialJob = async {
            RelayDial.dial(
                relays = relays,
                id = "hostid",
                token = "tok",
                timeoutMs = 5_000L,
                staggerMs = 1_000L,
                open = { _, _ -> SilentRelaySocket(onOpened = { firstOpened.complete(Unit) }) },
                attempted = { origin, attempt -> reported.add(origin to attempt) },
            )
        }

        withTimeout(5_000L) { firstOpened.await() }
        dialJob.cancel(CancellationException("user stopped"))
        try {
            dialJob.await()
        } catch (_: CancellationException) {
        }

        assertTrue(reported.isEmpty(), "External cancellation must not report failures, got $reported")
    }

    @Test
    fun `settled and timed-out endpoints in the same round are each reported exactly once`() = runBlocking {
        val relays = listOf(
            RelayEndpoint("https://fast-fail.relay.kettu.sh"),
            RelayEndpoint("https://silent.relay.kettu.sh"),
        )
        val counts = ConcurrentHashMap<String, Int>()
        val outcomes = ConcurrentHashMap<String, RelayAttempt>()

        val result = RelayDial.dial(
            relays = relays,
            id = "hostid",
            token = "tok",
            timeoutMs = 90L,
            staggerMs = 500L,
            open = { url, _ ->
                if (originFromUrl(url).contains("fast-fail")) {
                    FailingOpenRelaySocket()
                } else {
                    SilentRelaySocket()
                }
            },
            attempted = { origin, attempt ->
                counts.merge(origin, 1, Int::plus)
                outcomes[origin] = attempt
            },
        )

        assertEquals(RelayDialResult.Unreachable, result)
        assertEquals(
            mapOf(
                "https://fast-fail.relay.kettu.sh" to 1,
                "https://silent.relay.kettu.sh" to 1,
            ),
            counts,
        )
        assertEquals(RelayAttempt.UNREACHABLE, outcomes["https://fast-fail.relay.kettu.sh"])
        assertEquals(RelayAttempt.UNREACHABLE, outcomes["https://silent.relay.kettu.sh"])
    }

    @Test
    fun `cooling down timed-out relays lets the next round start with a healthy relay`() = runBlocking {
        val times = PathTimes(nowMs = { 10_000L })
        val relays = listOf(
            RelayEndpoint("https://silent-1.relay.kettu.sh"),
            RelayEndpoint("https://silent-2.relay.kettu.sh"),
            RelayEndpoint("https://healthy.relay.kettu.sh"),
        )

        val round1 = RelayDial.dial(
            relays = relays,
            id = "hostid",
            token = "tok",
            timeoutMs = 95L,
            staggerMs = 60L,
            open = { url, _ ->
                if (originFromUrl(url).contains("healthy")) JoiningRelaySocket() else SilentRelaySocket()
            },
            attempted = { origin, attempt ->
                if (attempt == RelayAttempt.UNREACHABLE) {
                    times.failed("relay $origin", atMs = 10_000L)
                }
            },
        )
        assertEquals(RelayDialResult.Unreachable, round1)

        // Next round puts non-cooling relays first, matching RemoteChannel.sortFallback().
        val nextOrder = relays.sortedBy { if (times.isCoolingDown("relay ${it.origin}", atMs = 10_000L)) 1 else 0 }
        assertEquals("https://healthy.relay.kettu.sh", nextOrder.first().origin)

        val round2 = RelayDial.dial(
            relays = nextOrder,
            id = "hostid",
            token = "tok",
            timeoutMs = 200L,
            staggerMs = 40L,
            open = { url, _ ->
                if (originFromUrl(url).contains("healthy")) JoiningRelaySocket() else SilentRelaySocket()
            },
        )
        assertTrue(round2 is RelayDialResult.Joined)
        assertEquals("https://healthy.relay.kettu.sh", (round2 as RelayDialResult.Joined).relay)
        round2.socket.close()
    }
}
