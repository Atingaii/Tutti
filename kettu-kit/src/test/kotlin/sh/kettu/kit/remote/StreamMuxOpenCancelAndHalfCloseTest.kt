package sh.kettu.kit.remote

import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import kotlinx.coroutines.yield
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonPrimitive
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNotNull
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test
import sh.kettu.kit.core.HostRpcException
import sh.kettu.kit.core.jsonObj
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicInteger
import java.util.concurrent.atomic.AtomicReference

/**
 * Regression suite for KettuAI/android#335:
 * - `StreamMux.openStream()` cancellation racing with `handleAckOk()` (both suspended and fast-path).
 * - Serialized `onActiveCountChange` notifications so stale `count > 0` never cancels idle close.
 * - `MuxStream.end()` send failure finalization and concurrent remote `stream.end` ordering.
 * - End-to-end `ClientDataLane` idle-close recovery after cancel races and failed half-close.
 */
class StreamMuxOpenCancelAndHalfCloseTest {

    @Test
    fun `openStream cancellation racing with handleAckOk cancels opened stream and notifies peer`() = runBlocking {
        val sent = CopyOnWriteArrayList<DataLaneControlMessage>()
        val activeCounts = CopyOnWriteArrayList<Int>()
        val sawOpen = CompletableDeferred<UInt>()

        lateinit var mux: StreamMux
        mux = StreamMux(
            role = StreamMuxRole.INITIATOR,
            transport = object : StreamMuxTransport {
                override fun sendJson(message: DataLaneControlMessage) {
                    sent.add(message)
                    if (message is DataLaneControlMessage.Open) {
                        sawOpen.complete(message.stream)
                    }
                }

                override fun sendBytes(stream: UInt, data: ByteArray) = Unit
            },
            onActiveCountChange = { activeCounts.add(it) },
        )

        // Launch on the same single-threaded runBlocking dispatcher so we can deterministically
        // deliver `lane.ack` and cancel the awaiting coroutine before it resumes.
        var returnedStream: MuxStream? = null
        val openJob = launch {
            returnedStream = mux.openStream(LaneTarget.Core(CoreLaneService.SYNC), initWindow = 1024)
        }

        val streamId = withTimeout(2_000L) { sawOpen.await() }
        assertEquals(1u, streamId)
        assertEquals(1, mux.activeCount)

        // `handleAckOk` promotes stream 1 from `pendingOpens` to `streams` and completes `deferred`,
        // then `openJob.cancel()` cancels the caller before `openJob` resumes on the event loop.
        mux.handleJson(DataLaneControlMessage.AckOk(streamId, 1024).toJson())
        openJob.cancel()
        openJob.join()

        assertTrue(openJob.isCancelled)
        assertNull(returnedStream)
        assertEquals(0, mux.activeCount)
        assertEquals(0, activeCounts.lastOrNull())
        val cancels = sent.filterIsInstance<DataLaneControlMessage.Cancel>()
        assertEquals(1, cancels.size)
        assertEquals(streamId, cancels.single().stream)

        // Slot must be freed so subsequent opens work cleanly.
        val nextOpen = launch {
            val stream = mux.openStream(LaneTarget.Core(CoreLaneService.SYNC), initWindow = 1024)
            assertEquals(3u, stream.id)
            stream.cancel()
        }
        yield()
        mux.handleJson(DataLaneControlMessage.AckOk(3u, 1024).toJson())
        nextOpen.join()
        assertEquals(0, mux.activeCount)

        mux.close()
    }

    @Test
    fun `openStream fast-path completed deferred still cancels stream when caller is cancelled before await`() = runBlocking {
        val sent = CopyOnWriteArrayList<DataLaneControlMessage>()
        val activeCounts = CopyOnWriteArrayList<Int>()
        val jobRef = AtomicReference<Job?>(null)

        lateinit var mux: StreamMux
        mux = StreamMux(
            role = StreamMuxRole.INITIATOR,
            transport = object : StreamMuxTransport {
                override fun sendJson(message: DataLaneControlMessage) {
                    sent.add(message)
                    if (message is DataLaneControlMessage.Open) {
                        // Synchronously complete `deferred` BEFORE `openStream` reaches `deferred.await()`,
                        // and cancel the caller job so `await()` takes its non-suspending fast path.
                        mux.handleJson(DataLaneControlMessage.AckOk(message.stream, 1024).toJson())
                        jobRef.get()?.cancel()
                    }
                }

                override fun sendBytes(stream: UInt, data: ByteArray) = Unit
            },
            onActiveCountChange = { activeCounts.add(it) },
        )

        var leakedStream: MuxStream? = null
        val openJob = launch {
            leakedStream = mux.openStream(LaneTarget.Core(CoreLaneService.SYNC), initWindow = 1024)
        }
        jobRef.set(openJob)
        openJob.join()

        assertTrue(openJob.isCancelled)
        assertNull(leakedStream)
        assertEquals(0, mux.activeCount)
        assertEquals(0, activeCounts.lastOrNull())
        val cancels = sent.filterIsInstance<DataLaneControlMessage.Cancel>()
        assertEquals(1, cancels.size)
        assertEquals(1u, cancels.single().stream)

        mux.close()
    }

    @Test
    fun `openStream with already-cancelled coroutine allocates no stream and sends nothing`() = runBlocking {
        val sent = CopyOnWriteArrayList<DataLaneControlMessage>()
        val activeCounts = CopyOnWriteArrayList<Int>()

        val mux = StreamMux(
            role = StreamMuxRole.INITIATOR,
            transport = object : StreamMuxTransport {
                override fun sendJson(message: DataLaneControlMessage) {
                    sent.add(message)
                }

                override fun sendBytes(stream: UInt, data: ByteArray) = Unit
            },
            onActiveCountChange = { activeCounts.add(it) },
        )

        var caughtCancellation = false
        val job = launch {
            cancel()
            try {
                mux.openStream(LaneTarget.Core(CoreLaneService.SYNC), initWindow = 1024)
            } catch (e: CancellationException) {
                caughtCancellation = true
                throw e
            }
        }
        job.join()

        assertTrue(caughtCancellation)
        assertTrue(job.isCancelled)
        assertTrue(sent.isEmpty())
        assertTrue(activeCounts.isEmpty())
        assertEquals(0, mux.activeCount)

        mux.close()
    }

    @Test
    fun `openStream cancellation before ack sends cancel and late ack triggers stale cancel`() = runBlocking {
        val sent = CopyOnWriteArrayList<DataLaneControlMessage>()
        val activeCounts = CopyOnWriteArrayList<Int>()
        val sawOpen = CompletableDeferred<UInt>()

        val mux = StreamMux(
            role = StreamMuxRole.INITIATOR,
            transport = object : StreamMuxTransport {
                override fun sendJson(message: DataLaneControlMessage) {
                    sent.add(message)
                    if (message is DataLaneControlMessage.Open) {
                        sawOpen.complete(message.stream)
                    }
                }

                override fun sendBytes(stream: UInt, data: ByteArray) = Unit
            },
            onActiveCountChange = { activeCounts.add(it) },
        )

        val openJob = launch {
            mux.openStream(LaneTarget.Core(CoreLaneService.SYNC), initWindow = 1024)
        }
        val streamId = withTimeout(2_000L) { sawOpen.await() }
        openJob.cancel()
        openJob.join()

        assertEquals(0, mux.activeCount)
        assertEquals(0, activeCounts.lastOrNull())
        assertEquals(1, sent.filterIsInstance<DataLaneControlMessage.Cancel>().count { it.stream == streamId })

        // Late `lane.ack { ok: true }` arriving after cancellation must NOT register a stream and
        // must send a follow-up `stream.cancel` so the peer cleans up its accepted stream.
        mux.handleJson(DataLaneControlMessage.AckOk(streamId, 1024).toJson())

        assertEquals(0, mux.activeCount)
        assertEquals(0, activeCounts.lastOrNull())
        assertEquals(2, sent.filterIsInstance<DataLaneControlMessage.Cancel>().count { it.stream == streamId })

        mux.close()
    }

    @Test
    fun `notifyActiveCount serializes callbacks so stale positive count never overwrites zero`() = runBlocking {
        val enteredCountOne = CountDownLatch(1)
        val releaseCountOne = CountDownLatch(1)
        val inFlight = AtomicInteger(0)
        val maxConcurrent = AtomicInteger(0)
        val delivered = CopyOnWriteArrayList<Int>()

        lateinit var mux: StreamMux
        mux = StreamMux(
            role = StreamMuxRole.INITIATOR,
            transport = object : StreamMuxTransport {
                override fun sendJson(message: DataLaneControlMessage) = Unit
                override fun sendBytes(stream: UInt, data: ByteArray) = Unit
            },
            onActiveCountChange = { count ->
                val cur = inFlight.incrementAndGet()
                maxConcurrent.accumulateAndGet(cur, ::maxOf)
                try {
                    delivered.add(count)
                    if (count == 1 && enteredCountOne.count > 0) {
                        enteredCountOne.countDown()
                        assertTrue(releaseCountOne.await(5, TimeUnit.SECONDS))
                    }
                } finally {
                    inFlight.decrementAndGet()
                }
            },
        )

        val openJob = launch(Dispatchers.Default) {
            mux.openStream(LaneTarget.Core(CoreLaneService.SYNC), initWindow = 1024)
        }
        assertTrue(enteredCountOne.await(5, TimeUnit.SECONDS))

        // While the `onActiveCountChange(1)` callback is still executing on another thread,
        // promote the stream and cancel it via peer `stream.cancel`, dropping activeCount to 0.
        mux.handleJson(DataLaneControlMessage.AckOk(1u, 1024).toJson())
        mux.handleJson(DataLaneControlMessage.Cancel(1u, null).toJson())
        assertEquals(0, mux.activeCount)

        releaseCountOne.countDown()
        openJob.join()

        assertEquals(1, maxConcurrent.get())
        assertEquals(listOf(1, 0), delivered)
        assertEquals(0, mux.activeCount)

        mux.close()
    }

    @Test
    fun `MuxStream end send failure finalizes stream, clears activeCount, and emits Closed error`() = runBlocking {
        val failEnd = AtomicBoolean(false)
        val activeCounts = CopyOnWriteArrayList<Int>()

        lateinit var mux: StreamMux
        mux = StreamMux(
            role = StreamMuxRole.INITIATOR,
            transport = object : StreamMuxTransport {
                override fun sendJson(message: DataLaneControlMessage) {
                    when (message) {
                        is DataLaneControlMessage.Open ->
                            mux.handleJson(DataLaneControlMessage.AckOk(message.stream, 1024).toJson())
                        is DataLaneControlMessage.End ->
                            if (failEnd.get()) {
                                throw TransportException(TransportException.Reason.CLOSED, "Simulated end send failure")
                            }
                        else -> Unit
                    }
                }

                override fun sendBytes(stream: UInt, data: ByteArray) = Unit
            },
            onActiveCountChange = { activeCounts.add(it) },
        )

        val stream = mux.openStream(LaneTarget.Core(CoreLaneService.SYNC), initWindow = 1024)
        assertEquals(1, mux.activeCount)

        failEnd.set(true)
        var thrown: HostRpcException? = null
        try {
            stream.end()
        } catch (e: HostRpcException) {
            thrown = e
        }

        assertNotNull(thrown)
        assertEquals("unavailable", thrown?.code)
        assertTrue(stream.isLocalEnded)
        assertTrue(stream.isClosed)
        assertEquals(0, mux.activeCount)
        assertEquals(0, activeCounts.lastOrNull())

        val closedEvent = withTimeout(2_000L) { stream.events.receive() } as MuxStreamEvent.Closed
        assertEquals("unavailable", closedEvent.error?.code)
        assertTrue(stream.events.receiveCatching().isClosed)

        // Subsequent end() is a no-op and write() fails cleanly.
        stream.end()
        var writeErr: HostRpcException? = null
        try {
            stream.write(byteArrayOf(1, 2, 3))
        } catch (e: HostRpcException) {
            writeErr = e
        }
        assertEquals("unavailable", writeErr?.code)

        mux.close()
    }

    @Test
    fun `MuxStream end waits for send completion before remote End finalizes stream`() = runBlocking {
        // Case 1: remote End arrives while local sendJson(End) is in flight and subsequently FAILS.
        run {
            val enteredEndSend = CountDownLatch(1)
            val releaseEndSend = CountDownLatch(1)
            lateinit var mux: StreamMux
            mux = StreamMux(
                role = StreamMuxRole.INITIATOR,
                transport = object : StreamMuxTransport {
                    override fun sendJson(message: DataLaneControlMessage) {
                        when (message) {
                            is DataLaneControlMessage.Open ->
                                mux.handleJson(DataLaneControlMessage.AckOk(message.stream, 1024).toJson())
                            is DataLaneControlMessage.End -> {
                                enteredEndSend.countDown()
                                assertTrue(releaseEndSend.await(5, TimeUnit.SECONDS))
                                throw TransportException(TransportException.Reason.CLOSED, "End send failed")
                            }
                            else -> Unit
                        }
                    }

                    override fun sendBytes(stream: UInt, data: ByteArray) = Unit
                },
            )

            val stream = mux.openStream(LaneTarget.Core(CoreLaneService.SYNC), initWindow = 1024)
            var thrown: HostRpcException? = null
            val endJob = launch(Dispatchers.Default) {
                try {
                    stream.end()
                } catch (e: HostRpcException) {
                    thrown = e
                }
            }

            assertTrue(enteredEndSend.await(5, TimeUnit.SECONDS))
            mux.handleJson(DataLaneControlMessage.End(stream.id).toJson())

            // Must NOT finalize with success while local End send is still in flight.
            assertFalse(stream.isClosed)
            assertEquals(1, mux.activeCount)

            releaseEndSend.countDown()
            endJob.join()

            assertEquals("unavailable", thrown?.code)
            assertTrue(stream.isClosed)
            assertEquals(0, mux.activeCount)
            assertEquals(MuxStreamEvent.End, withTimeout(2_000L) { stream.events.receive() })
            val closed = withTimeout(2_000L) { stream.events.receive() } as MuxStreamEvent.Closed
            assertEquals("unavailable", closed.error?.code)
            mux.close()
        }

        // Case 2: remote End arrives while local sendJson(End) is in flight and subsequently SUCCEEDS.
        run {
            val enteredEndSend = CountDownLatch(1)
            val releaseEndSend = CountDownLatch(1)
            lateinit var mux: StreamMux
            mux = StreamMux(
                role = StreamMuxRole.INITIATOR,
                transport = object : StreamMuxTransport {
                    override fun sendJson(message: DataLaneControlMessage) {
                        when (message) {
                            is DataLaneControlMessage.Open ->
                                mux.handleJson(DataLaneControlMessage.AckOk(message.stream, 1024).toJson())
                            is DataLaneControlMessage.End -> {
                                enteredEndSend.countDown()
                                assertTrue(releaseEndSend.await(5, TimeUnit.SECONDS))
                            }
                            else -> Unit
                        }
                    }

                    override fun sendBytes(stream: UInt, data: ByteArray) = Unit
                },
            )

            val stream = mux.openStream(LaneTarget.Core(CoreLaneService.SYNC), initWindow = 1024)
            val endJob = launch(Dispatchers.Default) {
                stream.end()
            }

            assertTrue(enteredEndSend.await(5, TimeUnit.SECONDS))
            mux.handleJson(DataLaneControlMessage.End(stream.id).toJson())

            assertFalse(stream.isClosed)
            assertEquals(1, mux.activeCount)

            releaseEndSend.countDown()
            endJob.join()

            assertTrue(stream.isClosed)
            assertEquals(0, mux.activeCount)
            assertEquals(MuxStreamEvent.End, withTimeout(2_000L) { stream.events.receive() })
            val closed = withTimeout(2_000L) { stream.events.receive() } as MuxStreamEvent.Closed
            assertNull(closed.error)
            mux.close()
        }
    }

    @Test
    fun `repeated openStream cancel races and end failures never leak MAX_STREAMS slots`() = runBlocking {
        val failNextEnd = AtomicBoolean(false)
        lateinit var mux: StreamMux
        mux = StreamMux(
            role = StreamMuxRole.INITIATOR,
            transport = object : StreamMuxTransport {
                override fun sendJson(message: DataLaneControlMessage) {
                    when (message) {
                        is DataLaneControlMessage.Open -> Unit
                        is DataLaneControlMessage.End -> {
                            if (failNextEnd.getAndSet(false)) {
                                throw TransportException(TransportException.Reason.CLOSED, "End failed")
                            }
                        }
                        else -> Unit
                    }
                }

                override fun sendBytes(stream: UInt, data: ByteArray) = Unit
            },
        )

        val totalIterations = DataLaneConstants.MAX_STREAMS + 16
        for (i in 0 until totalIterations) {
            val expectedId = (i * 2 + 1).toUInt()
            if (i % 2 == 0) {
                val job = launch {
                    mux.openStream(LaneTarget.Core(CoreLaneService.SYNC), initWindow = 1024)
                }
                yield()
                mux.handleJson(DataLaneControlMessage.AckOk(expectedId, 1024).toJson())
                job.cancel()
                job.join()
            } else {
                val job = launch {
                    val stream = mux.openStream(LaneTarget.Core(CoreLaneService.SYNC), initWindow = 1024)
                    failNextEnd.set(true)
                    try {
                        stream.end()
                    } catch (_: HostRpcException) {
                    }
                }
                yield()
                mux.handleJson(DataLaneControlMessage.AckOk(expectedId, 1024).toJson())
                job.join()
            }
            assertEquals(0, mux.activeCount, "Stream leaked on iteration $i")
        }

        // Opening one more stream beyond MAX_STREAMS must still succeed.
        val finalId = (totalIterations * 2 + 1).toUInt()
        var finalStream: MuxStream? = null
        val finalJob = launch {
            finalStream = mux.openStream(LaneTarget.Core(CoreLaneService.SYNC), initWindow = 1024)
        }
        yield()
        mux.handleJson(DataLaneControlMessage.AckOk(finalId, 1024).toJson())
        finalJob.join()
        assertNotNull(finalStream)
        assertEquals(finalId, finalStream?.id)
        finalStream?.cancel()
        assertEquals(0, mux.activeCount)

        mux.close()
    }

    @Test
    fun `ClientDataLane idle-closes after openStream cancellation races with host lane-ack`() = runBlocking {
        val hostScope = CoroutineScope(SupervisorJob() + Dispatchers.Default)
        val sawOpenRef = AtomicReference<CompletableDeferred<Unit>?>(null)
        val gateAcceptRef = AtomicReference<CompletableDeferred<Unit>?>(null)
        val acceptDoneRef = AtomicReference<CompletableDeferred<Unit>?>(null)

        val harness = createTestDataLane(
            scope = hostScope,
            idleTimeoutMs = 180L,
            onIncoming = { req ->
                val sawOpen = sawOpenRef.get()
                val gate = gateAcceptRef.get()
                val acceptDone = acceptDoneRef.get()
                sawOpen?.complete(Unit)
                hostScope.launch {
                    try {
                        gate?.await()
                        runCatching { req.accept(initWindow = req.initWindow) }
                    } finally {
                        acceptDone?.complete(Unit)
                    }
                }
            },
        )

        try {
            // Run 20 tight open/cancel races against concurrent host `req.accept()`, keeping
            // each attempt well below the 180ms idle timeout, then stop and verify idle close fires.
            repeat(20) { iteration ->
                val sawOpen = CompletableDeferred<Unit>()
                val gateAccept = CompletableDeferred<Unit>()
                val acceptDone = CompletableDeferred<Unit>()
                sawOpenRef.set(sawOpen)
                gateAcceptRef.set(gateAccept)
                acceptDoneRef.set(acceptDone)

                val openJob = launch(Dispatchers.Default) {
                    runCatching {
                        val s = harness.lane.openStream(
                            target = LaneTarget.Core(CoreLaneService.SYNC),
                            initWindow = 1024,
                        )
                        // If openStream won the race cleanly before cancel, caller closes it.
                        s.cancel()
                    }
                }
                withTimeout(2_000L) { sawOpen.await() }
                if (iteration % 2 == 0) {
                    gateAccept.complete(Unit)
                    openJob.cancel()
                } else {
                    openJob.cancel()
                    gateAccept.complete(Unit)
                }
                openJob.join()
                // Wait for the host accept coroutine to return before checking zero counts;
                // StreamMux only counts incoming streams once accepted.
                withTimeout(2_000L) { acceptDone.await() }

                withTimeout(2_000L) {
                    while (harness.lane.activeStreams != 0 || harness.hostMux.activeCount != 0) {
                        delay(5L)
                    }
                }
            }

            assertEquals(0, harness.lane.activeStreams)
            assertEquals(0, harness.hostMux.activeCount)

            // With zero leaked streams and no stale `onActiveCountChange(>0)`, the idle timer MUST
            // fire and close the ClientDataLane automatically.
            withTimeout(2_000L) {
                while (!harness.lane.isClosed) {
                    delay(10L)
                }
            }
            assertTrue(harness.lane.isClosed)
        } finally {
            harness.close()
            hostScope.cancel()
        }
    }

    @Test
    fun `ClientDataLane idle-closes after MuxStream end send failure`() = runBlocking {
        val hostScope = CoroutineScope(SupervisorJob() + Dispatchers.Default)
        val failNextClientSend = AtomicBoolean(false)

        val harness = createTestDataLane(
            scope = hostScope,
            idleTimeoutMs = 150L,
            wrapClientTransport = { base ->
                object : Transport by base {
                    override fun send(message: ByteArray) {
                        if (failNextClientSend.getAndSet(false)) {
                            throw TransportException(TransportException.Reason.CLOSED, "Simulated End send failure")
                        }
                        base.send(message)
                    }
                }
            },
            onIncoming = { req ->
                req.accept(initWindow = req.initWindow)
            },
        )

        try {
            val stream = harness.lane.openStream(
                target = LaneTarget.Core(CoreLaneService.SYNC),
                initWindow = 1024,
            )
            assertEquals(1, harness.lane.activeStreams)

            // Inject a send failure on `stream.end()` without closing the underlying transport pipe,
            // so the lane can only close via its idle timer once `end()` finalizes the stream.
            failNextClientSend.set(true)
            var thrown: HostRpcException? = null
            try {
                stream.end()
            } catch (e: HostRpcException) {
                thrown = e
            }

            assertEquals("unavailable", thrown?.code)
            assertTrue(stream.isClosed)
            assertEquals(0, harness.lane.activeStreams)
            assertFalse(harness.lane.isClosed, "Lane should close via idle timer, not immediately")

            withTimeout(2_000L) {
                while (!harness.lane.isClosed) {
                    delay(10L)
                }
            }
            assertTrue(harness.lane.isClosed)
        } finally {
            harness.close()
            hostScope.cancel()
        }
    }
}

private class TestDataLaneHarness(
    val lane: ClientDataLane,
    val hostMux: StreamMux,
    private val closeFn: () -> Unit,
) {
    fun close() = closeFn()
}

private suspend fun createTestDataLane(
    scope: CoroutineScope,
    idleTimeoutMs: Long,
    wrapClientTransport: (Transport) -> Transport = { it },
    onIncoming: (MuxIncomingRequest) -> Unit,
): TestDataLaneHarness {
    val hostKey = NoiseKeyPair.generate()
    val deviceKey = NoiseKeyPair.generate()
    val leftToRight = Channel<ByteArray>(Channel.UNLIMITED)
    val rightToLeft = Channel<ByteArray>(Channel.UNLIMITED)

    class Pipe(
        private val sendCh: Channel<ByteArray>,
        private val recvCh: Channel<ByteArray>,
    ) : Transport {
        @Volatile
        private var closed = false
        override fun send(message: ByteArray) {
            if (closed || !sendCh.trySend(message.copyOf()).isSuccess) {
                throw TransportException(TransportException.Reason.CLOSED, "Pipe closed")
            }
        }

        override suspend fun receive(): ByteArray {
            val res = recvCh.receiveCatching()
            return res.getOrNull() ?: throw TransportException(TransportException.Reason.CLOSED, "Pipe closed")
        }

        override fun close() {
            closed = true
            sendCh.close()
            recvCh.close()
        }
    }

    val leftRaw = Pipe(sendCh = leftToRight, recvCh = rightToLeft)
    val right = Pipe(sendCh = rightToLeft, recvCh = leftToRight)
    val hostMuxDeferred = CompletableDeferred<StreamMux>()

    val hostJob = scope.launch {
        try {
            val hs = NoiseHandshake(
                pattern = NoisePattern.IK,
                role = NoiseHandshake.Role.Responder { true },
                staticKey = hostKey,
            )
            hs.readMessage(right.receive())
            right.send(hs.writeMessage())
            val ciphers = hs.split()
            val sendCh = NoiseChannel(ciphers)
            val recvCh = NoiseChannel(ciphers)

            recvCh.open(right.receive()) as NoiseChannel.Message.Json
            val muxTransport = NoiseStreamMuxTransport(right, sendCh)
            muxTransport.sendRawJson(
                jsonObj(
                    "type" to "welcome",
                    "protocol" to PROTOCOL_VERSION,
                    "host" to jsonObj("name" to "Test Host", "platform" to "darwin", "version" to "1.0.0"),
                    "features" to JsonArray(listOf(JsonPrimitive(DATA_LANE_FEATURE))),
                    "terminal" to false,
                    "addresses" to JsonArray(emptyList()),
                ),
            )
            val mux = StreamMux(
                role = StreamMuxRole.RESPONDER,
                transport = muxTransport,
                onIncoming = onIncoming,
            )
            hostMuxDeferred.complete(mux)
            try {
                while (true) {
                    val message = recvCh.open(right.receive()) ?: continue
                    when (message) {
                        is NoiseChannel.Message.Bytes -> mux.handleBytes(message.stream, message.data)
                        is NoiseChannel.Message.Json -> mux.handleJson(message.value)
                    }
                }
            } finally {
                mux.close()
            }
        } catch (_: Throwable) {
            if (!hostMuxDeferred.isCompleted) {
                hostMuxDeferred.cancel()
            }
        }
    }

    val lane = ClientDataLane.handshake(
        transport = wrapClientTransport(leftRaw),
        hostKey = hostKey.publicKey,
        deviceKey = deviceKey,
        client = ClientInfo(version = "0.0.37"),
        routeKind = DataLaneRouteKind.P2P,
        idleTimeoutMs = idleTimeoutMs,
    )
    val hostMux = withTimeout(2_000L) { hostMuxDeferred.await() }
    return TestDataLaneHarness(
        lane = lane,
        hostMux = hostMux,
        closeFn = {
            lane.close()
            leftRaw.close()
            right.close()
            hostMux.close()
            hostJob.cancel()
        },
    )
}
