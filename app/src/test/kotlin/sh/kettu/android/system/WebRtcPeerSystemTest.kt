package cn.sparkon.tutti.system

import kotlinx.coroutines.test.runTest
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertThrows
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test
import org.webrtc.DataChannel
import org.webrtc.IceCandidate
import org.webrtc.MediaConstraints
import org.webrtc.PeerConnection
import org.webrtc.SdpObserver
import org.webrtc.SessionDescription
import sh.kettu.kit.remote.DataChannelTransport
import sh.kettu.kit.remote.P2PPeerSystem
import sh.kettu.kit.remote.PeerConnectionState
import sh.kettu.kit.remote.PeerDataChannel
import sh.kettu.kit.remote.PeerIceCandidate
import sh.kettu.kit.remote.PeerOffer
import sh.kettu.kit.remote.PeerSessionDescription
import sh.kettu.kit.remote.TransportException
import sh.kettu.kit.remote.PeerConnection as KettuPeerConnection
import java.util.Collections
import java.util.concurrent.CountDownLatch
import java.util.concurrent.Executor
import java.util.concurrent.Executors
import java.util.concurrent.LinkedBlockingQueue
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicInteger
import java.util.concurrent.atomic.AtomicReference

class WebRtcPeerSystemTest {

    @Test
    fun `onOpen is not latched before setCallbacks and replays exactly once`() {
        val fakeDc = FakeNativeDataChannel(initialState = DataChannel.State.CONNECTING)
        val channel = AndroidWebRtcDataChannel(fakeDc, directExecutor)

        // Native channel opens before callbacks are attached.
        fakeDc.transitionState(DataChannel.State.OPEN)

        val openCount = AtomicInteger(0)
        val closeCount = AtomicInteger(0)
        channel.setCallbacks(
            onOpen = { openCount.incrementAndGet() },
            onMessage = null,
            onClose = { closeCount.incrementAndGet() },
            onError = null,
            onBufferedAmountLow = null,
        )

        assertEquals(1, openCount.get())
        assertEquals(0, closeCount.get())

        // Subsequent duplicate OPEN notifications or re-registration must not double-fire.
        fakeDc.notifyStateChange()
        channel.setCallbacks(
            onOpen = { openCount.incrementAndGet() },
            onMessage = null,
            onClose = { closeCount.incrementAndGet() },
            onError = null,
            onBufferedAmountLow = null,
        )
        assertEquals(1, openCount.get())
        assertEquals(0, closeCount.get())
    }

    @Test
    fun `onClose is not latched before setCallbacks and replays on CLOSED and CLOSING`() {
        // Case 1: CLOSED before setCallbacks (initial attachment).
        val fakeDc1 = FakeNativeDataChannel(initialState = DataChannel.State.OPEN)
        val channel1 = AndroidWebRtcDataChannel(fakeDc1, directExecutor)
        fakeDc1.transitionState(DataChannel.State.CLOSED)

        val closeCount1 = AtomicInteger(0)
        val openCount1 = AtomicInteger(0)
        channel1.setCallbacks(
            onOpen = { openCount1.incrementAndGet() },
            onMessage = null,
            onClose = { closeCount1.incrementAndGet() },
            onError = null,
            onBufferedAmountLow = null,
        )
        assertEquals(0, openCount1.get())
        assertEquals(1, closeCount1.get())

        // Duplicate CLOSED observer event after replay must not fire again.
        fakeDc1.notifyStateChange()
        assertEquals(1, closeCount1.get())

        // Case 2: CLOSING when setCallbacks runs, followed by CLOSED observer event.
        val fakeDc2 = FakeNativeDataChannel(initialState = DataChannel.State.OPEN)
        val channel2 = AndroidWebRtcDataChannel(fakeDc2, directExecutor)
        fakeDc2.transitionState(DataChannel.State.CLOSING)

        val closeCount2 = AtomicInteger(0)
        channel2.setCallbacks(
            onOpen = null,
            onMessage = null,
            onClose = { closeCount2.incrementAndGet() },
            onError = null,
            onBufferedAmountLow = null,
        )
        assertEquals(1, closeCount2.get())

        fakeDc2.transitionState(DataChannel.State.CLOSED)
        assertEquals(1, closeCount2.get())
    }

    @Test
    fun `onClose replays when channel closes during callback handoff gap and DataChannelTransport ends cleanly`() =
        runTest {
            val fakeDc = FakeNativeDataChannel(initialState = DataChannel.State.OPEN)
            val channel = AndroidWebRtcDataChannel(fakeDc, directExecutor)

            // Simulate temporary callbacks being cleared before DataChannelTransport attaches.
            channel.setCallbacks(null, null, null, null, null)
            fakeDc.transitionState(DataChannel.State.CLOSED)

            val released = AtomicBoolean(false)
            val transport = DataChannelTransport(
                channel = channel,
                onCloseRelease = { released.set(true) },
            )
            assertTrue(transport.isClosed)
            val error = assertThrows(TransportException::class.java) {
                kotlinx.coroutines.runBlocking { transport.receive() }
            }
            assertEquals(TransportException.Reason.CLOSED, error.reason)
            assertFalse(released.get(), "Already-closed channel short-circuits before registering onClose")

            // Now simulate closing between DataChannelTransport's initial isClosed check and setCallbacks:
            // wrap channel so first isClosed returns false, then native transitions to CLOSED before setCallbacks.
            val fakeDc2 = FakeNativeDataChannel(initialState = DataChannel.State.OPEN)
            val rawChannel2 = AndroidWebRtcDataChannel(fakeDc2, directExecutor)
            val racingChannel = object : PeerDataChannel by rawChannel2 {
                private val firstCheck = AtomicBoolean(true)
                override val isClosed: Boolean
                    get() = if (firstCheck.compareAndSet(true, false)) {
                        fakeDc2.transitionState(DataChannel.State.CLOSED)
                        false
                    } else {
                        rawChannel2.isClosed
                    }
            }
            val released2 = AtomicBoolean(false)
            val transport2 = DataChannelTransport(
                channel = racingChannel,
                onCloseRelease = { released2.set(true) },
            )
            assertTrue(transport2.isClosed)
            assertTrue(released2.get())
        }

    @Test
    fun `reentrant setCallbacks inside replayed onOpen does not invoke stale onClose`() {
        val fakeDc = FakeNativeDataChannel(initialState = DataChannel.State.CONNECTING)
        val channel = AndroidWebRtcDataChannel(fakeDc, directExecutor)
        fakeDc.transitionState(DataChannel.State.OPEN)

        val staleCloseCount = AtomicInteger(0)
        val newCloseCount = AtomicInteger(0)

        channel.setCallbacks(
            onOpen = {
                // Handoff to a new owner while still OPEN.
                channel.setCallbacks(
                    onOpen = null,
                    onMessage = null,
                    onClose = { newCloseCount.incrementAndGet() },
                    onError = null,
                    onBufferedAmountLow = null,
                )
                // Enter CLOSING before outer setCallbacks resumes its post-onOpen replay check.
                fakeDc.transitionState(DataChannel.State.CLOSING)
            },
            onMessage = null,
            onClose = { staleCloseCount.incrementAndGet() },
            onError = null,
            onBufferedAmountLow = null,
        )

        assertEquals(0, staleCloseCount.get())
        assertEquals(0, newCloseCount.get())

        // When CLOSED arrives, the new owner receives onClose instead of the stale owner stealing closeNotified.
        fakeDc.transitionState(DataChannel.State.CLOSED)
        assertEquals(0, staleCloseCount.get())
        assertEquals(1, newCloseCount.get())
    }

    @Test
    fun `concurrent onStateChange and setCallbacks deliver onOpen and onClose exactly once`() {
        val pool = Executors.newFixedThreadPool(2)
        try {
            repeat(200) {
                val fakeDc = FakeNativeDataChannel(initialState = DataChannel.State.CONNECTING)
                val channel = AndroidWebRtcDataChannel(fakeDc, directExecutor)
                val openCount = AtomicInteger(0)
                val closeCount = AtomicInteger(0)
                val startOpen = CountDownLatch(1)
                val doneOpen = CountDownLatch(2)

                pool.execute {
                    startOpen.await()
                    fakeDc.transitionState(DataChannel.State.OPEN)
                    doneOpen.countDown()
                }
                pool.execute {
                    startOpen.await()
                    channel.setCallbacks(
                        onOpen = { openCount.incrementAndGet() },
                        onMessage = null,
                        onClose = { closeCount.incrementAndGet() },
                        onError = null,
                        onBufferedAmountLow = null,
                    )
                    doneOpen.countDown()
                }
                startOpen.countDown()
                assertTrue(doneOpen.await(5, TimeUnit.SECONDS))
                assertEquals(1, openCount.get(), "onOpen must fire exactly once")
                assertEquals(0, closeCount.get())

                // Now race CLOSED against re-attaching callbacks.
                val startClose = CountDownLatch(1)
                val doneClose = CountDownLatch(2)
                pool.execute {
                    startClose.await()
                    fakeDc.transitionState(DataChannel.State.CLOSED)
                    doneClose.countDown()
                }
                pool.execute {
                    startClose.await()
                    channel.setCallbacks(
                        onOpen = null,
                        onMessage = null,
                        onClose = { closeCount.incrementAndGet() },
                        onError = null,
                        onBufferedAmountLow = null,
                    )
                    doneClose.countDown()
                }
                startClose.countDown()
                assertTrue(doneClose.await(5, TimeUnit.SECONDS))
                assertEquals(1, closeCount.get(), "onClose must fire exactly once")
            }
        } finally {
            pool.shutdownNow()
        }
    }

    @Test
    fun `DataChannel and PeerConnection close execute serially on the same unified cleanup thread`() {
        val events = Collections.synchronizedList(ArrayList<String>())
        val threads = Collections.synchronizedSet(HashSet<String>())
        val allDisposed = CountDownLatch(1)

        val fakeDc = FakeNativeDataChannel(
            initialState = DataChannel.State.OPEN,
            onUnregisterObserver = {
                threads.add(Thread.currentThread().name)
                Thread.sleep(30) // Delay DC cleanup to prove PC cleanup waits on the shared serial queue.
                events.add("dc.unregisterObserver")
            },
            onClose = {
                threads.add(Thread.currentThread().name)
                events.add("dc.close")
            },
            onDispose = {
                threads.add(Thread.currentThread().name)
                events.add("dc.dispose")
            },
        )
        val fakePc = FakeNativePeerConnection(
            onCreateDataChannel = { _, _ -> fakeDc },
            onClose = {
                threads.add(Thread.currentThread().name)
                events.add("pc.close")
            },
            onDispose = {
                threads.add(Thread.currentThread().name)
                events.add("pc.dispose")
                allDisposed.countDown()
            },
        )

        // Use default WebRtcCleanup.executor on both PeerConnection and DataChannel.
        val pc = AndroidWebRtcPeerConnection { fakePc }
        val dc = pc.createDataChannel("kettu-data", ordered = true)

        dc.close()
        pc.close()

        assertTrue(allDisposed.await(5, TimeUnit.SECONDS), "Timed out waiting for cleanup executor")
        assertEquals(
            listOf("dc.unregisterObserver", "dc.close", "dc.dispose", "pc.close", "pc.dispose"),
            events,
        )
        assertEquals(setOf("kettu-webrtc-cleanup"), threads)
    }

    @Test
    fun `in-flight DataChannel send completes before dispose and never races with disposal`() {
        val cleanupExec = Executors.newSingleThreadExecutor()
        try {
            val sendEntered = CountDownLatch(1)
            val allowSendFinish = CountDownLatch(1)
            val disposeDone = CountDownLatch(1)
            val events = Collections.synchronizedList(ArrayList<String>())
            val useAfterDispose = AtomicBoolean(false)

            val fakeDc = FakeNativeDataChannel(
                initialState = DataChannel.State.OPEN,
                onSend = { disposed ->
                    if (disposed) useAfterDispose.set(true)
                    events.add("send.enter")
                    sendEntered.countDown()
                    assertTrue(allowSendFinish.await(5, TimeUnit.SECONDS))
                    events.add("send.exit")
                    true
                },
                onDispose = {
                    events.add("dispose")
                    disposeDone.countDown()
                },
            )
            val channel = AndroidWebRtcDataChannel(fakeDc, cleanupExec)

            val sender = Thread { channel.send(byteArrayOf(1, 2, 3)) }
            sender.start()
            assertTrue(sendEntered.await(5, TimeUnit.SECONDS))

            // Close while send() is still inside native dc.send().
            channel.close()
            // Give cleanup thread time to hit beginDispose() and verify it stays blocked until send exits.
            assertFalse(disposeDone.await(50, TimeUnit.MILLISECONDS))

            allowSendFinish.countDown()
            sender.join(5_000)
            assertTrue(disposeDone.await(5, TimeUnit.SECONDS))

            assertFalse(useAfterDispose.get())
            assertEquals(listOf("send.enter", "send.exit", "dispose"), events)
            assertThrows(IllegalStateException::class.java) {
                channel.send(byteArrayOf(4))
            }
            assertFalse(useAfterDispose.get())
        } finally {
            cleanupExec.shutdownNow()
        }
    }

    @Test
    fun `signaling-thread callback does not deadlock with marshaled send and concurrent dispose`() {
        // Simulates libwebrtc's single signaling thread:
        // 1. Signaling thread enters observer.onStateChange() (which calls dc.state()).
        // 2. App thread enters dc.send() (holding NativeDisposeGuard) and marshals onto signaling thread.
        // 3. Cleanup thread calls dc.close() -> beginDispose() (sets DISPOSING bit and waits for send()).
        // 4. Signaling thread resumes onStateChange() and calls dc.state() -> tryEnter() returns false
        //    immediately instead of blocking behind cleanup, unblocking app thread's marshaled send().
        val cleanupExec = Executors.newSingleThreadExecutor()
        val signalingQueue = LinkedBlockingQueue<Runnable>()
        val signalingStop = AtomicBoolean(false)
        val signalingThread = Thread({
            while (!signalingStop.get()) {
                val task = signalingQueue.poll(20, TimeUnit.MILLISECONDS) ?: continue
                task.run()
            }
        }, "fake-webrtc-signaling")
        signalingThread.start()

        try {
            val callbackPaused = CountDownLatch(1)
            val resumeCallback = CountDownLatch(1)
            val sendEntered = CountDownLatch(1)
            val disposeDone = CountDownLatch(1)
            val sendFinished = CountDownLatch(1)
            val useAfterDispose = AtomicBoolean(false)

            val fakeDc = FakeNativeDataChannel(
                initialState = DataChannel.State.OPEN,
                onSend = { disposed ->
                    if (disposed) useAfterDispose.set(true)
                    sendEntered.countDown()
                    val marshaledDone = CountDownLatch(1)
                    signalingQueue.put(Runnable { marshaledDone.countDown() })
                    assertTrue(marshaledDone.await(5, TimeUnit.SECONDS), "Signaling thread deadlocked!")
                    true
                },
                onDispose = {
                    disposeDone.countDown()
                },
            )
            val channel = AndroidWebRtcDataChannel(fakeDc, cleanupExec)

            // Queue a signaling-thread task that pauses right before invoking observer.onStateChange().
            signalingQueue.put(Runnable {
                callbackPaused.countDown()
                resumeCallback.await(5, TimeUnit.SECONDS)
                fakeDc.notifyStateChange()
            })
            assertTrue(callbackPaused.await(5, TimeUnit.SECONDS))

            // App thread enters dc.send() and blocks waiting on signalingQueue.
            val appThread = Thread {
                channel.send(byteArrayOf(7, 8))
                sendFinished.countDown()
            }
            appThread.start()
            assertTrue(sendEntered.await(5, TimeUnit.SECONDS))

            // Cleanup thread begins disposal while appThread is in-flight.
            channel.close()
            Thread.sleep(30)

            // Resume signaling thread's onStateChange(); it must NOT block behind cleanup.
            resumeCallback.countDown()

            assertTrue(sendFinished.await(5, TimeUnit.SECONDS), "App send deadlocked")
            assertTrue(disposeDone.await(5, TimeUnit.SECONDS), "Cleanup dispose deadlocked")
            assertFalse(useAfterDispose.get())
            appThread.join(5_000)
        } finally {
            signalingStop.set(true)
            signalingThread.join(5_000)
            cleanupExec.shutdownNow()
        }
    }

    @Test
    fun `PeerConnection native calls wait before dispose and SdpObserver onCreateSuccess catches exceptions`() {
        val cleanupExec = Executors.newSingleThreadExecutor()
        try {
            val addEntered = CountDownLatch(1)
            val allowAddFinish = CountDownLatch(1)
            val disposeDone = CountDownLatch(1)
            val events = Collections.synchronizedList(ArrayList<String>())
            val useAfterDispose = AtomicBoolean(false)

            val fakePc = FakeNativePeerConnection(
                onAddIceCandidate = { _, disposed ->
                    if (disposed) useAfterDispose.set(true)
                    events.add("addIce.enter")
                    addEntered.countDown()
                    assertTrue(allowAddFinish.await(5, TimeUnit.SECONDS))
                    events.add("addIce.exit")
                    true
                },
                onDispose = {
                    events.add("pc.dispose")
                    disposeDone.countDown()
                },
            )
            val pc = AndroidWebRtcPeerConnection(cleanupExec) { fakePc }

            val caller = Thread {
                pc.addIceCandidate(PeerIceCandidate("candidate:1", "0"))
            }
            caller.start()
            assertTrue(addEntered.await(5, TimeUnit.SECONDS))

            pc.close()
            assertFalse(disposeDone.await(50, TimeUnit.MILLISECONDS))

            allowAddFinish.countDown()
            caller.join(5_000)
            assertTrue(disposeDone.await(5, TimeUnit.SECONDS))

            assertFalse(useAfterDispose.get())
            assertEquals(listOf("addIce.enter", "addIce.exit", "pc.dispose"), events)

            // Post-close calls must be no-ops and never touch disposed native PeerConnection.
            pc.setLocalDescription(PeerSessionDescription.Kind.OFFER)
            pc.setRemoteDescription(PeerSessionDescription(PeerSessionDescription.Kind.ANSWER, "v=0"))
            pc.addIceCandidate(PeerIceCandidate("candidate:2", "0"))
            assertThrows(IllegalStateException::class.java) {
                pc.createDataChannel("kettu", ordered = true)
            }
            assertFalse(useAfterDispose.get())
        } finally {
            cleanupExec.shutdownNow()
        }

        // Verify onCreateSuccess catches IllegalStateException from pc.setLocalDescription
        // without crashing the WebRTC signaling thread, and reports FAILED when still open.
        val capturedObserver = AtomicReference<SdpObserver?>()
        val fakePc2 = FakeNativePeerConnection(
            onCreateOffer = { observer, _ -> capturedObserver.set(observer) },
            onSetLocalDescription = { _, _, _ ->
                throw IllegalStateException("PeerConnection has been disposed.")
            },
        )
        val states = Collections.synchronizedList(ArrayList<PeerConnectionState>())
        val pc2 = AndroidWebRtcPeerConnection(directExecutor) { fakePc2 }
        pc2.setCallbacks(
            onLocalDescription = null,
            onIceCandidate = null,
            onDataChannel = null,
            onConnectionStateChange = { states.add(it) },
            onIceStateChange = null,
        )
        pc2.setLocalDescription(PeerSessionDescription.Kind.OFFER)

        val sdpObserver = capturedObserver.get()
        assertTrue(sdpObserver != null)
        // Must not throw.
        sdpObserver!!.onCreateSuccess(SessionDescription(SessionDescription.Type.OFFER, "v=0\r\n"))
        assertEquals(PeerConnectionState.FAILED, pc2.connectionState)
        assertEquals(listOf(PeerConnectionState.FAILED), states)

        // When already closed, late onCreateSuccess must not throw or notify callbacks.
        pc2.close()
        sdpObserver.onCreateSuccess(SessionDescription(SessionDescription.Type.OFFER, "v=0\r\n"))
        assertEquals(PeerConnectionState.CLOSED, pc2.connectionState)
        assertEquals(listOf(PeerConnectionState.FAILED), states)
    }

    @Test
    fun `unconsumed inbound DataChannel is disposed when onDataChannel is null or closed or throws`() {
        val observerRef = AtomicReference<NativePeerConnectionObserver?>()
        val fakePc = FakeNativePeerConnection()
        val pc = AndroidWebRtcPeerConnection(directExecutor) { obs ->
            observerRef.set(obs)
            fakePc
        }
        val observer = observerRef.get()!!

        // 1. No onDataChannel callback registered (e.g., PeerOffer role).
        val unconsumedDc = FakeNativeDataChannel(initialState = DataChannel.State.OPEN)
        observer.onDataChannel(unconsumedDc)
        assertTrue(unconsumedDc.disposed.get(), "Unconsumed inbound DataChannel must be disposed")
        assertTrue(unconsumedDc.closed.get())
        assertTrue(unconsumedDc.unregisterCount.get() >= 1)

        // 2. Callback registered: DataChannel is delivered and NOT disposed.
        val delivered = AtomicReference<PeerDataChannel?>()
        pc.setCallbacks(
            onLocalDescription = null,
            onIceCandidate = null,
            onDataChannel = { delivered.set(it) },
            onConnectionStateChange = null,
            onIceStateChange = null,
        )
        val consumedDc = FakeNativeDataChannel(initialState = DataChannel.State.OPEN)
        observer.onDataChannel(consumedDc)
        assertTrue(delivered.get() != null)
        assertFalse(consumedDc.disposed.get())

        // 3. Callback throws: inbound DataChannel is still cleaned up instead of leaked.
        pc.setCallbacks(
            onLocalDescription = null,
            onIceCandidate = null,
            onDataChannel = { throw RuntimeException("boom") },
            onConnectionStateChange = null,
            onIceStateChange = null,
        )
        val throwingDc = FakeNativeDataChannel(initialState = DataChannel.State.OPEN)
        assertThrows(RuntimeException::class.java) {
            observer.onDataChannel(throwingDc)
        }
        assertTrue(throwingDc.disposed.get(), "Inbound DataChannel must be disposed if callback throws")

        // 4. PeerConnection closed: inbound DataChannel is disposed.
        pc.close()
        val lateDc = FakeNativeDataChannel(initialState = DataChannel.State.OPEN)
        observer.onDataChannel(lateDc)
        assertTrue(lateDc.disposed.get())
    }

    @Test
    fun `createDataChannel racing with PeerConnection close waits before pc dispose and disposes orphan dc`() {
        val cleanupExec = Executors.newSingleThreadExecutor()
        try {
            val createEntered = CountDownLatch(1)
            val allowCreateFinish = CountDownLatch(1)
            val pcDisposed = CountDownLatch(1)
            val dcDisposed = CountDownLatch(1)
            val events = Collections.synchronizedList(ArrayList<String>())

            val orphanDc = FakeNativeDataChannel(
                initialState = DataChannel.State.CONNECTING,
                onDispose = {
                    events.add("dc.dispose")
                    dcDisposed.countDown()
                },
            )
            val fakePc = FakeNativePeerConnection(
                onCreateDataChannel = { _, _ ->
                    events.add("createDc.enter")
                    createEntered.countDown()
                    assertTrue(allowCreateFinish.await(5, TimeUnit.SECONDS))
                    events.add("createDc.exit")
                    orphanDc
                },
                onDispose = {
                    events.add("pc.dispose")
                    pcDisposed.countDown()
                },
            )
            val pc = AndroidWebRtcPeerConnection(cleanupExec) { fakePc }

            val thrown = AtomicReference<Throwable?>()
            val creator = Thread {
                try {
                    pc.createDataChannel("kettu-data", ordered = true)
                } catch (t: Throwable) {
                    thrown.set(t)
                }
            }
            creator.start()
            assertTrue(createEntered.await(5, TimeUnit.SECONDS))

            pc.close()
            assertFalse(pcDisposed.await(50, TimeUnit.MILLISECONDS))

            allowCreateFinish.countDown()
            creator.join(5_000)
            assertTrue(pcDisposed.await(5, TimeUnit.SECONDS))
            assertTrue(dcDisposed.await(5, TimeUnit.SECONDS))

            assertTrue(thrown.get() is IllegalStateException)
            assertEquals("createDc.enter", events[0])
            assertEquals("createDc.exit", events[1])
            assertTrue(orphanDc.disposed.get(), "Orphaned DataChannel created during pc.close() must be disposed")
        } finally {
            cleanupExec.shutdownNow()
        }
    }

    @Test
    fun `PeerOffer opens when DataChannel transitions to OPEN before setCallbacks`() = runTest {
        val fakeDc = FakeNativeDataChannel(initialState = DataChannel.State.OPEN)
        val fakePc = FakeNativePeerConnection(
            onCreateDataChannel = { _, _ ->
                // Simulate channel already OPEN (and notifying observer on registration) before PeerOffer sets callbacks.
                fakeDc
            },
        )
        val eagerSystem = object : P2PPeerSystem {
            override suspend fun stunServers(): List<String> = emptyList()
            override fun createPeerConnection(iceServers: List<String>): KettuPeerConnection {
                val realPc = AndroidWebRtcPeerConnection(directExecutor) { fakePc }
                return object : KettuPeerConnection by realPc {
                    override fun createDataChannel(label: String, ordered: Boolean): PeerDataChannel {
                        val ch = realPc.createDataChannel(label, ordered)
                        // Fire native OPEN state change BEFORE PeerOffer.start() calls channel.setCallbacks().
                        fakeDc.transitionState(DataChannel.State.OPEN)
                        return ch
                    }
                }
            }
        }

        val offer = PeerOffer(
            system = eagerSystem,
            timeoutMs = 2_000L,
            sendMessage = {},
        )
        val transport = offer.waitForOpen()
        assertFalse(transport.isClosed)
        offer.close()
        assertTrue(transport.isClosed)
    }

    @Test
    fun `stress test concurrent DataChannel calls and close never use disposed native handle`() {
        val cleanupExec = Executors.newSingleThreadExecutor()
        val workers = Executors.newFixedThreadPool(4)
        try {
            repeat(100) {
                val useAfterDispose = AtomicBoolean(false)
                val disposeDone = CountDownLatch(1)
                val fakeDc = FakeNativeDataChannel(
                    initialState = DataChannel.State.OPEN,
                    onState = { disposed -> if (disposed) useAfterDispose.set(true) },
                    onBufferedAmount = { disposed -> if (disposed) useAfterDispose.set(true) },
                    onSend = { disposed ->
                        if (disposed) useAfterDispose.set(true)
                        true
                    },
                    onDispose = { disposeDone.countDown() },
                )
                val channel = AndroidWebRtcDataChannel(fakeDc, cleanupExec)
                channel.setCallbacks(
                    onOpen = {},
                    onMessage = {},
                    onClose = {},
                    onError = {},
                    onBufferedAmountLow = {},
                )

                val start = CountDownLatch(1)
                val done = CountDownLatch(4)
                workers.execute {
                    start.await()
                    repeat(20) { runCatching { channel.send(byteArrayOf(1)) } }
                    done.countDown()
                }
                workers.execute {
                    start.await()
                    repeat(20) {
                        channel.isOpen
                        channel.isClosed
                        channel.bufferedAmount
                    }
                    done.countDown()
                }
                workers.execute {
                    start.await()
                    repeat(10) {
                        fakeDc.notifyStateChange()
                        fakeDc.notifyBufferedAmountChange()
                    }
                    done.countDown()
                }
                workers.execute {
                    start.await()
                    channel.close()
                    done.countDown()
                }
                start.countDown()
                assertTrue(done.await(5, TimeUnit.SECONDS))
                assertTrue(disposeDone.await(5, TimeUnit.SECONDS))
                assertFalse(useAfterDispose.get(), "Native DataChannel was accessed after dispose()")
            }
        } finally {
            workers.shutdownNow()
            cleanupExec.shutdownNow()
        }
    }

    private companion object {
        private val directExecutor = Executor { runnable -> runnable.run() }
    }

    private class FakeNativeDataChannel(
        initialState: DataChannel.State,
        private val channelLabel: String = "kettu-data",
        private val onState: ((Boolean) -> Unit)? = null,
        private val onBufferedAmount: ((Boolean) -> Unit)? = null,
        private val onSend: ((Boolean) -> Boolean)? = null,
        private val onUnregisterObserver: (() -> Unit)? = null,
        private val onClose: (() -> Unit)? = null,
        private val onDispose: (() -> Unit)? = null,
    ) : NativeDataChannel {
        private val stateRef = AtomicReference(initialState)
        private val observerRef = AtomicReference<DataChannel.Observer?>(null)
        val closed = AtomicBoolean(false)
        val disposed = AtomicBoolean(false)
        val unregisterCount = AtomicInteger(0)

        fun transitionState(next: DataChannel.State) {
            stateRef.set(next)
            notifyStateChange()
        }

        fun notifyStateChange() {
            observerRef.get()?.onStateChange()
        }

        fun notifyBufferedAmountChange() {
            observerRef.get()?.onBufferedAmountChange(0L)
        }

        override fun label(): String = channelLabel

        override fun state(): DataChannel.State {
            val isDisposed = disposed.get()
            onState?.invoke(isDisposed)
            if (isDisposed) throw IllegalStateException("DataChannel has been disposed.")
            return stateRef.get()
        }

        override fun bufferedAmount(): Long {
            val isDisposed = disposed.get()
            onBufferedAmount?.invoke(isDisposed)
            if (isDisposed) throw IllegalStateException("DataChannel has been disposed.")
            return 0L
        }

        override fun registerObserver(observer: DataChannel.Observer) {
            observerRef.set(observer)
        }

        override fun unregisterObserver() {
            unregisterCount.incrementAndGet()
            observerRef.set(null)
            onUnregisterObserver?.invoke()
        }

        override fun send(buffer: DataChannel.Buffer): Boolean {
            val isDisposed = disposed.get()
            val result = onSend?.invoke(isDisposed) ?: true
            if (isDisposed) throw IllegalStateException("DataChannel has been disposed.")
            return result
        }

        override fun close() {
            closed.set(true)
            stateRef.set(DataChannel.State.CLOSED)
            onClose?.invoke()
        }

        override fun dispose() {
            disposed.set(true)
            onDispose?.invoke()
        }
    }

    private class FakeNativePeerConnection(
        private val onCreateDataChannel: ((String, DataChannel.Init) -> NativeDataChannel?)? = null,
        private val onCreateOffer: ((SdpObserver, MediaConstraints) -> Unit)? = null,
        private val onCreateAnswer: ((SdpObserver, MediaConstraints) -> Unit)? = null,
        private val onSetLocalDescription: ((SdpObserver, SessionDescription, Boolean) -> Unit)? = null,
        private val onSetRemoteDescription: ((SdpObserver, SessionDescription, Boolean) -> Unit)? = null,
        private val onAddIceCandidate: ((IceCandidate, Boolean) -> Boolean)? = null,
        private val onClose: (() -> Unit)? = null,
        private val onDispose: (() -> Unit)? = null,
    ) : NativePeerConnection {
        val disposed = AtomicBoolean(false)

        override fun createDataChannel(label: String, init: DataChannel.Init): NativeDataChannel? {
            if (disposed.get()) throw IllegalStateException("PeerConnection has been disposed.")
            return onCreateDataChannel?.invoke(label, init) ?: FakeNativeDataChannel(DataChannel.State.CONNECTING, label)
        }

        override fun createOffer(observer: SdpObserver, constraints: MediaConstraints) {
            if (disposed.get()) throw IllegalStateException("PeerConnection has been disposed.")
            onCreateOffer?.invoke(observer, constraints)
        }

        override fun createAnswer(observer: SdpObserver, constraints: MediaConstraints) {
            if (disposed.get()) throw IllegalStateException("PeerConnection has been disposed.")
            onCreateAnswer?.invoke(observer, constraints)
        }

        override fun setLocalDescription(observer: SdpObserver, sdp: SessionDescription) {
            val isDisposed = disposed.get()
            onSetLocalDescription?.invoke(observer, sdp, isDisposed)
            if (isDisposed) throw IllegalStateException("PeerConnection has been disposed.")
        }

        override fun setRemoteDescription(observer: SdpObserver, sdp: SessionDescription) {
            val isDisposed = disposed.get()
            onSetRemoteDescription?.invoke(observer, sdp, isDisposed)
            if (isDisposed) throw IllegalStateException("PeerConnection has been disposed.")
        }

        override fun addIceCandidate(candidate: IceCandidate): Boolean {
            val isDisposed = disposed.get()
            val result = onAddIceCandidate?.invoke(candidate, isDisposed) ?: true
            if (isDisposed) throw IllegalStateException("PeerConnection has been disposed.")
            return result
        }

        override fun close() {
            onClose?.invoke()
        }

        override fun dispose() {
            disposed.set(true)
            onDispose?.invoke()
        }
    }
}
