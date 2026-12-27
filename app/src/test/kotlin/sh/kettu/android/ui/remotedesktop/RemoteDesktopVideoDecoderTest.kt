package cn.sparkon.tutti.ui.remotedesktop

import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNotNull
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test
import sh.kettu.kit.model.RemoteDesktopFrame
import sh.kettu.kit.model.RemoteDesktopFrameKind
import java.nio.ByteBuffer
import java.util.ArrayDeque
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.CountDownLatch
import java.util.concurrent.LinkedBlockingDeque
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicInteger

class RemoteDesktopVideoDecoderTest {

    // ==================== Helpers & Test Doubles ====================

    private class FakeSurface(
        override var isValid: Boolean = true,
    ) : DecoderSurface

    /** Synchronous deterministic executor for state-machine and codec-boundary tests. */
    private class InlineDecoderExecutor : DecoderExecutor {
        private val queue = ArrayDeque<Runnable>()
        private var running = false
        var quitCalled = false
            private set

        override val isCurrentThread: Boolean
            get() = running

        override fun post(task: Runnable): Boolean {
            if (quitCalled) return false
            queue.addLast(task)
            drain()
            return true
        }

        override fun postAtFrontOfQueue(task: Runnable): Boolean {
            if (quitCalled) return false
            queue.addFirst(task)
            drain()
            return true
        }

        override fun removeCallbacks(task: Runnable) {
            queue.remove(task)
        }

        override fun quitSafely() {
            quitCalled = true
        }

        private fun drain() {
            if (running) return
            running = true
            try {
                while (queue.isNotEmpty()) {
                    queue.removeFirst().run()
                }
            } finally {
                running = false
            }
        }
    }

    /** Real single-threaded worker executor mirroring HandlerThread FIFO + front-of-queue semantics. */
    private class ThreadedDecoderExecutor(
        private val onFrontOfQueuePosted: (() -> Unit)? = null,
    ) : DecoderExecutor {
        private val deque = LinkedBlockingDeque<Runnable>()
        private val quitting = AtomicBoolean(false)
        private val sentinel = Runnable {}
        private val worker = Thread(
            {
                while (true) {
                    val next = deque.takeFirst()
                    if (next === sentinel) {
                        // Match HandlerThread.quitSafely(): drain any remaining already-queued tasks.
                        while (true) {
                            val leftover = deque.pollFirst() ?: break
                            if (leftover !== sentinel) leftover.run()
                        }
                        break
                    }
                    next.run()
                }
            },
            "test-rd-decoder",
        ).apply {
            isDaemon = true
            start()
        }

        override val isCurrentThread: Boolean
            get() = Thread.currentThread() === worker

        override fun post(task: Runnable): Boolean {
            if (quitting.get()) return false
            deque.addLast(task)
            return true
        }

        override fun postAtFrontOfQueue(task: Runnable): Boolean {
            if (quitting.get()) return false
            deque.addFirst(task)
            onFrontOfQueuePosted?.invoke()
            return true
        }

        override fun removeCallbacks(task: Runnable) {
            deque.remove(task)
        }

        override fun quitSafely() {
            if (quitting.compareAndSet(false, true)) {
                deque.addLast(sentinel)
            }
        }

        fun awaitShutdown(timeoutMs: Long = 2_000L): Boolean {
            worker.join(timeoutMs)
            return !worker.isAlive
        }
    }

    private data class QueuedInput(
        val index: Int,
        val size: Int,
        val isKeyFrame: Boolean,
    )

    private class FakeCodecInstance(
        val config: VideoCodecConfig,
        slotCount: Int = 4,
        private val inputCapacity: Int = config.maxInputSize ?: 64 * 1024,
        private val onDequeueInputHook: (() -> Unit)? = null,
    ) : VideoCodecInstance {
        private val freeInputSlots = ArrayDeque<Int>().apply {
            for (i in 0 until slotCount) addLast(i)
        }
        private val inputBuffers = Array(slotCount) { ByteBuffer.allocate(inputCapacity) }
        val queuedInputs = CopyOnWriteArrayList<QueuedInput>()
        val emptyReturnedSlots = CopyOnWriteArrayList<Int>()
        val renderedOutputCount = AtomicInteger(0)

        var forceDequeueInputIndex: Int? = null
        var returnNullInputBufferOnce: Boolean = false
        var alwaysReturnNullInputBuffer: Boolean = false
        var throwOnQueueInput: Boolean = false
        var emitOutputOnQueue: Boolean = true
        var pendingOutputs = ArrayDeque<VideoOutputPollResult>()

        @Volatile
        var stopped: Boolean = false
            private set

        @Volatile
        var released: Boolean = false
            private set

        val freeSlotCount: Int
            get() = freeInputSlots.size

        override fun dequeueInputBuffer(timeoutUs: Long): Int {
            onDequeueInputHook?.invoke()
            forceDequeueInputIndex?.let { return it }
            return if (freeInputSlots.isEmpty()) -1 else freeInputSlots.removeFirst()
        }

        override fun getInputBuffer(index: Int): ByteBuffer? {
            if (alwaysReturnNullInputBuffer) return null
            if (returnNullInputBufferOnce) {
                returnNullInputBufferOnce = false
                return null
            }
            return inputBuffers[index]
        }

        override fun queueInputBuffer(
            index: Int,
            offset: Int,
            size: Int,
            presentationTimeUs: Long,
            isKeyFrame: Boolean,
        ) {
            if (throwOnQueueInput) {
                throw IllegalStateException("Simulated MediaCodec queueInputBuffer failure")
            }
            if (size == 0) {
                emptyReturnedSlots.add(index)
                freeInputSlots.addLast(index)
                return
            }
            queuedInputs.add(QueuedInput(index = index, size = size, isKeyFrame = isKeyFrame))
            freeInputSlots.addLast(index)
            if (emitOutputOnQueue) {
                pendingOutputs.addLast(VideoOutputPollResult.Buffer(VideoOutputFrame(index = 0, size = size)))
            }
        }

        override fun dequeueOutput(timeoutUs: Long): VideoOutputPollResult =
            pendingOutputs.pollFirst() ?: VideoOutputPollResult.TryAgainLater

        override fun releaseOutputBuffer(index: Int, render: Boolean) {
            if (render) {
                renderedOutputCount.incrementAndGet()
            }
        }

        override fun stop() {
            stopped = true
        }

        override fun release() {
            released = true
        }
    }

    private fun buildValidAvcC(): ByteArray {
        val sps = byteArrayOf(0x67, 0x42, 0x00, 0x1E)
        val pps = byteArrayOf(0x68, 0xCE.toByte(), 0x38, 0x80.toByte())
        val out = ArrayList<Byte>()
        out.add(1) // configurationVersion
        out.add(sps[1])
        out.add(sps[2])
        out.add(sps[3])
        out.add(0xFF.toByte()) // nalLengthSize = 4
        out.add(0xE1.toByte()) // 1 SPS
        out.add(0)
        out.add(sps.size.toByte())
        sps.forEach { out.add(it) }
        out.add(1) // 1 PPS
        out.add(0)
        out.add(pps.size.toByte())
        pps.forEach { out.add(it) }
        return out.toByteArray()
    }

    /** Builds a valid 4-byte length-prefixed AVCC access unit whose Annex-B size equals [totalBytes]. */
    private fun buildAvccAccessUnit(totalBytes: Int, nalHeader: Byte = 0x65): ByteArray {
        require(totalBytes >= 5)
        val nalLen = totalBytes - 4
        val out = ByteArray(totalBytes)
        out[0] = ((nalLen ushr 24) and 0xFF).toByte()
        out[1] = ((nalLen ushr 16) and 0xFF).toByte()
        out[2] = ((nalLen ushr 8) and 0xFF).toByte()
        out[3] = (nalLen and 0xFF).toByte()
        out[4] = nalHeader
        return out
    }

    private fun makeFrame(
        kind: RemoteDesktopFrameKind,
        seq: Int,
        data: ByteArray,
        width: Int = 1280,
        height: Int = 720,
    ): RemoteDesktopFrame = RemoteDesktopFrame(
        viewerId = "v-1",
        kind = kind,
        displayIndex = 0,
        seq = seq,
        timestampUs = seq * 16_667L,
        width = width,
        height = height,
        cursorIncluded = true,
        hardwareEncoded = true,
        data = data,
    )

    // ==================== 1. KEY_MAX_INPUT_SIZE & Oversized Buffer Recovery ====================

    @Test
    fun `max input size helpers compute resolution baseline, double oversized frames, and clamp bounds`() {
        assertEquals(
            RemoteDesktopVideoDecoder.MIN_INPUT_BUFFER_BYTES,
            RemoteDesktopVideoDecoder.computeInitialMaxInputSize(64, 64),
        )
        assertEquals(
            1280 * 720,
            RemoteDesktopVideoDecoder.computeInitialMaxInputSize(1280, 720),
        )
        assertEquals(
            RemoteDesktopVideoDecoder.MAX_INPUT_BUFFER_BYTES,
            RemoteDesktopVideoDecoder.computeInitialMaxInputSize(5120, 2880),
        )
        assertEquals(
            2_400_000,
            RemoteDesktopVideoDecoder.computeExpandedMaxInputSize(
                width = 1280,
                height = 720,
                requiredBytes = 1_200_000,
                currentMaxInputSize = 1280 * 720,
            ),
        )
        assertEquals(
            RemoteDesktopVideoDecoder.MAX_INPUT_BUFFER_BYTES,
            RemoteDesktopVideoDecoder.computeExpandedMaxInputSize(
                width = 3840,
                height = 2160,
                requiredBytes = 6_000_000,
                currentMaxInputSize = 4_000_000,
            ),
        )
    }

    @Test
    fun `oversized keyframe returns input buffer, expands KEY_MAX_INPUT_SIZE, reconfigures codec, and gates deltas until next keyframe`() {
        val created = mutableListOf<FakeCodecInstance>()
        val keyframeRequests = AtomicInteger(0)
        val unavailableCount = AtomicInteger(0)
        val renderedCount = AtomicInteger(0)

        val decoder = RemoteDesktopVideoDecoder(
            onVideoSizeChanged = { _, _ -> },
            onHardwareFrameRendered = { renderedCount.incrementAndGet() },
            onJpegFrameDecoded = { _, _, _ -> },
            onHardwareDecoderUnavailable = { unavailableCount.incrementAndGet() },
            onKeyframeNeeded = { keyframeRequests.incrementAndGet() },
            executor = InlineDecoderExecutor(),
            codecFactory = VideoCodecFactory { _, config ->
                // First codec has a smaller capacity than the oversized frame; reconfigured codec honors maxInputSize.
                val cap = if (created.isEmpty()) 512 else (config.maxInputSize ?: 512)
                FakeCodecInstance(config = config, slotCount = 4, inputCapacity = cap).also { created.add(it) }
            },
        )

        decoder.attachDecoderSurface(FakeSurface(), 1280, 720)
        decoder.submitFrame(makeFrame(RemoteDesktopFrameKind.CONFIG, seq = 1, data = buildValidAvcC())) { _, _, _ -> }

        assertEquals(1, created.size)
        val firstCodec = created[0]
        assertEquals(1280 * 720, firstCodec.config.maxInputSize)

        // Submit an oversized KEY frame (1024 bytes > first codec's 512-byte input buffer).
        val oversizedKey = buildAvccAccessUnit(totalBytes = 1_024, nalHeader = 0x65)
        var processedRendered = true
        decoder.submitFrame(makeFrame(RemoteDesktopFrameKind.KEY, seq = 2, data = oversizedKey)) { _, _, rendered ->
            processedRendered = rendered
        }

        assertFalse(processedRendered)
        // Input slot MUST be returned to the first codec rather than leaked.
        assertEquals(listOf(0), firstCodec.emptyReturnedSlots)
        assertEquals(4, firstCodec.freeSlotCount)
        assertTrue(firstCodec.queuedInputs.isEmpty())
        assertTrue(firstCodec.stopped)
        assertTrue(firstCodec.released)

        // Codec MUST be reconfigured with a higher KEY_MAX_INPUT_SIZE and request a fresh keyframe.
        assertEquals(2, created.size)
        val resizedCodec = created[1]
        assertNotNull(resizedCodec.config.maxInputSize)
        assertTrue(resizedCodec.config.maxInputSize!! > firstCodec.config.maxInputSize!!)
        assertEquals(1, keyframeRequests.get())
        assertEquals(0, unavailableCount.get())

        // Following DELTA frame MUST be blocked by frameGate until the new KEY arrives.
        val delta = buildAvccAccessUnit(totalBytes = 128, nalHeader = 0x41)
        decoder.submitFrame(makeFrame(RemoteDesktopFrameKind.DELTA, seq = 3, data = delta)) { _, _, _ -> }
        assertTrue(resizedCodec.queuedInputs.isEmpty())
        assertEquals(2, keyframeRequests.get())

        // Fresh KEY frame of the same 1024-byte size now fits and renders cleanly.
        decoder.submitFrame(makeFrame(RemoteDesktopFrameKind.KEY, seq = 4, data = oversizedKey)) { _, _, rendered ->
            processedRendered = rendered
        }
        assertTrue(processedRendered)
        assertEquals(1, resizedCodec.queuedInputs.size)
        assertTrue(resizedCodec.queuedInputs[0].isKeyFrame)
        assertEquals(1, renderedCount.get())

        // Subsequent DELTA now flows through normally.
        decoder.submitFrame(makeFrame(RemoteDesktopFrameKind.DELTA, seq = 5, data = delta)) { _, _, rendered ->
            processedRendered = rendered
        }
        assertTrue(processedRendered)
        assertEquals(2, resizedCodec.queuedInputs.size)
        assertEquals(2, renderedCount.get())
    }

    @Test
    fun `repeated oversized frames never exhaust fixed input buffer pool and stop reconfiguring at max cap`() {
        val created = mutableListOf<FakeCodecInstance>()
        val keyframeRequests = AtomicInteger(0)

        val decoder = RemoteDesktopVideoDecoder(
            onVideoSizeChanged = { _, _ -> },
            onHardwareFrameRendered = {},
            onJpegFrameDecoded = { _, _, _ -> },
            onHardwareDecoderUnavailable = {},
            onKeyframeNeeded = { keyframeRequests.incrementAndGet() },
            executor = InlineDecoderExecutor(),
            codecFactory = VideoCodecFactory { _, config ->
                // Simulate a hardware codec that ignores KEY_MAX_INPUT_SIZE and always allocates 256-byte buffers.
                FakeCodecInstance(config = config, slotCount = 4, inputCapacity = 256).also { created.add(it) }
            },
        )

        decoder.attachDecoderSurface(FakeSurface(), 1280, 720)
        decoder.submitFrame(makeFrame(RemoteDesktopFrameKind.CONFIG, seq = 1, data = buildValidAvcC())) { _, _, _ -> }

        val oversized = buildAvccAccessUnit(totalBytes = 1_024, nalHeader = 0x65)
        for (seq in 2..15) {
            decoder.submitFrame(makeFrame(RemoteDesktopFrameKind.KEY, seq = seq, data = oversized)) { _, _, _ -> }
        }

        // Codec stops thrashing once MAX_INPUT_BUFFER_BYTES is reached.
        assertEquals(RemoteDesktopVideoDecoder.MAX_INPUT_BUFFER_BYTES, created.last().config.maxInputSize)
        assertTrue(created.size <= 6, "Expected bounded reconfigurations up to cap, got ${created.size}")

        // Every single codec instance kept all 4 input slots intact (zero leaks even after 14 oversized frames).
        for (instance in created) {
            assertEquals(4, instance.freeSlotCount)
        }
        // Final codec received multiple oversized frames after hitting cap and returned every slot.
        assertTrue(created.last().emptyReturnedSlots.size >= 8)
        assertEquals(14, keyframeRequests.get())
    }

    @Test
    fun `codec rejecting explicit KEY_MAX_INPUT_SIZE falls back to default format cleanly`() {
        val attemptedMaxSizes = mutableListOf<Int?>()
        val unavailableCount = AtomicInteger(0)
        var activeCodec: FakeCodecInstance? = null

        val decoder = RemoteDesktopVideoDecoder(
            onVideoSizeChanged = { _, _ -> },
            onHardwareFrameRendered = {},
            onJpegFrameDecoded = { _, _, _ -> },
            onHardwareDecoderUnavailable = { unavailableCount.incrementAndGet() },
            executor = InlineDecoderExecutor(),
            codecFactory = VideoCodecFactory { _, config ->
                attemptedMaxSizes.add(config.maxInputSize)
                if (config.maxInputSize != null) {
                    null
                } else {
                    FakeCodecInstance(config = config, slotCount = 4, inputCapacity = 4_096).also { activeCodec = it }
                }
            },
        )

        decoder.attachDecoderSurface(FakeSurface(), 1280, 720)
        decoder.submitFrame(makeFrame(RemoteDesktopFrameKind.CONFIG, seq = 1, data = buildValidAvcC())) { _, _, _ -> }

        assertEquals(0, unavailableCount.get())
        assertNotNull(activeCodec)
        assertEquals(null, activeCodec!!.config.maxInputSize)
        assertTrue(attemptedMaxSizes.contains(1280 * 720))
        assertTrue(attemptedMaxSizes.contains(null))

        // Normal keyframe decodes on the fallback codec.
        var rendered = false
        decoder.submitFrame(
            makeFrame(RemoteDesktopFrameKind.KEY, seq = 2, data = buildAvccAccessUnit(64)),
        ) { _, _, r -> rendered = r }
        assertTrue(rendered)
    }

    @Test
    fun `null getInputBuffer returns dequeued input slot and resets keyframe gate without exhausting pool`() {
        lateinit var fakeCodec: FakeCodecInstance
        val keyframeRequests = AtomicInteger(0)

        val decoder = RemoteDesktopVideoDecoder(
            onVideoSizeChanged = { _, _ -> },
            onHardwareFrameRendered = {},
            onJpegFrameDecoded = { _, _, _ -> },
            onHardwareDecoderUnavailable = {},
            onKeyframeNeeded = { keyframeRequests.incrementAndGet() },
            executor = InlineDecoderExecutor(),
            codecFactory = VideoCodecFactory { _, config ->
                FakeCodecInstance(config = config, slotCount = 4, inputCapacity = 4_096).also { fakeCodec = it }
            },
        )

        decoder.attachDecoderSurface(FakeSurface(), 1280, 720)
        decoder.submitFrame(makeFrame(RemoteDesktopFrameKind.CONFIG, seq = 1, data = buildValidAvcC())) { _, _, _ -> }

        fakeCodec.alwaysReturnNullInputBuffer = true
        val key = buildAvccAccessUnit(64, nalHeader = 0x65)
        val delta = buildAvccAccessUnit(64, nalHeader = 0x41)

        // Send 6 KEY frames > 4 buffer slots; every slot must be returned.
        for (seq in 2..7) {
            decoder.submitFrame(makeFrame(RemoteDesktopFrameKind.KEY, seq = seq, data = key)) { _, _, _ -> }
        }
        assertEquals(6, fakeCodec.emptyReturnedSlots.size)
        assertEquals(4, fakeCodec.freeSlotCount)
        assertEquals(6, keyframeRequests.get())

        // DELTA must still be blocked because no KEY was actually queued.
        fakeCodec.alwaysReturnNullInputBuffer = false
        decoder.submitFrame(makeFrame(RemoteDesktopFrameKind.DELTA, seq = 8, data = delta)) { _, _, _ -> }
        assertTrue(fakeCodec.queuedInputs.isEmpty())
        assertEquals(7, keyframeRequests.get())

        // Next valid KEY now succeeds using the intact 4-slot pool.
        var rendered = false
        decoder.submitFrame(makeFrame(RemoteDesktopFrameKind.KEY, seq = 9, data = key)) { _, _, r -> rendered = r }
        assertTrue(rendered)
        assertEquals(1, fakeCodec.queuedInputs.size)
    }

    @Test
    fun `oversized delta frame returns input buffer, reconfigures codec, and blocks next delta until fresh keyframe`() {
        val created = mutableListOf<FakeCodecInstance>()
        val keyframeRequests = AtomicInteger(0)

        val decoder = RemoteDesktopVideoDecoder(
            onVideoSizeChanged = { _, _ -> },
            onHardwareFrameRendered = {},
            onJpegFrameDecoded = { _, _, _ -> },
            onHardwareDecoderUnavailable = {},
            onKeyframeNeeded = { keyframeRequests.incrementAndGet() },
            executor = InlineDecoderExecutor(),
            codecFactory = VideoCodecFactory { _, config ->
                val cap = if (created.isEmpty()) 256 else (config.maxInputSize ?: 256)
                FakeCodecInstance(config = config, slotCount = 4, inputCapacity = cap).also { created.add(it) }
            },
        )

        decoder.attachDecoderSurface(FakeSurface(), 1280, 720)
        decoder.submitFrame(makeFrame(RemoteDesktopFrameKind.CONFIG, seq = 1, data = buildValidAvcC())) { _, _, _ -> }
        // First KEY fits inside 256 bytes and opens frameGate.
        decoder.submitFrame(
            makeFrame(RemoteDesktopFrameKind.KEY, seq = 2, data = buildAvccAccessUnit(64, nalHeader = 0x65)),
        ) { _, _, _ -> }
        assertEquals(1, created[0].queuedInputs.size)

        // Oversized DELTA (512 > 256) must return slot, expand & restart codec, reset gate, and request keyframe.
        decoder.submitFrame(
            makeFrame(RemoteDesktopFrameKind.DELTA, seq = 3, data = buildAvccAccessUnit(512, nalHeader = 0x41)),
        ) { _, _, _ -> }

        assertEquals(listOf(1), created[0].emptyReturnedSlots)
        assertEquals(4, created[0].freeSlotCount)
        assertTrue(created[0].stopped && created[0].released)
        assertEquals(2, created.size)
        assertTrue(created[1].config.maxInputSize!! > created[0].config.maxInputSize!!)
        assertEquals(1, keyframeRequests.get())

        // Following small DELTA must be blocked because the new codec instance has no reference frame yet.
        decoder.submitFrame(
            makeFrame(RemoteDesktopFrameKind.DELTA, seq = 4, data = buildAvccAccessUnit(64, nalHeader = 0x41)),
        ) { _, _, _ -> }
        assertTrue(created[1].queuedInputs.isEmpty())
        assertEquals(2, keyframeRequests.get())
    }

    @Test
    fun `null getInputBuffer followed by throwing queueInputBuffer recovers codec and requests keyframe once`() {
        lateinit var fakeCodec: FakeCodecInstance
        val keyframeRequests = AtomicInteger(0)

        val decoder = RemoteDesktopVideoDecoder(
            onVideoSizeChanged = { _, _ -> },
            onHardwareFrameRendered = {},
            onJpegFrameDecoded = { _, _, _ -> },
            onHardwareDecoderUnavailable = {},
            onKeyframeNeeded = { keyframeRequests.incrementAndGet() },
            executor = InlineDecoderExecutor(),
            codecFactory = VideoCodecFactory { _, config ->
                FakeCodecInstance(config = config, slotCount = 4, inputCapacity = 4_096).also { fakeCodec = it }
            },
        )

        decoder.attachDecoderSurface(FakeSurface(), 1280, 720)
        decoder.submitFrame(makeFrame(RemoteDesktopFrameKind.CONFIG, seq = 1, data = buildValidAvcC())) { _, _, _ -> }

        fakeCodec.returnNullInputBufferOnce = true
        fakeCodec.throwOnQueueInput = true
        decoder.submitFrame(
            makeFrame(RemoteDesktopFrameKind.KEY, seq = 2, data = buildAvccAccessUnit(64, nalHeader = 0x65)),
        ) { _, _, _ -> }

        assertTrue(fakeCodec.stopped)
        assertTrue(fakeCodec.released)
        // Must request keyframe exactly once (not duplicated by outer fallback).
        assertEquals(1, keyframeRequests.get())
    }

    // ==================== 2. Keyframe Gate Rollback & Cold-Start Output Behavior ====================

    @Test
    fun `dropped keyframe due to missing codec, invalid AVCC, or dequeue timeout rolls back frameGate and requests keyframe`() {
        var fakeCodec: FakeCodecInstance? = null
        val keyframeRequests = AtomicInteger(0)

        val decoder = RemoteDesktopVideoDecoder(
            onVideoSizeChanged = { _, _ -> },
            onHardwareFrameRendered = {},
            onJpegFrameDecoded = { _, _, _ -> },
            onHardwareDecoderUnavailable = {},
            onKeyframeNeeded = { keyframeRequests.incrementAndGet() },
            executor = InlineDecoderExecutor(),
            codecFactory = VideoCodecFactory { _, config ->
                FakeCodecInstance(config = config, slotCount = 4, inputCapacity = 4_096).also { fakeCodec = it }
            },
        )

        val validKey = buildAvccAccessUnit(64, nalHeader = 0x65)
        val validDelta = buildAvccAccessUnit(64, nalHeader = 0x41)

        // (a) CONFIG arrives before surface -> codec == null when KEY arrives.
        decoder.submitFrame(makeFrame(RemoteDesktopFrameKind.CONFIG, seq = 1, data = buildValidAvcC())) { _, _, _ -> }
        decoder.submitFrame(makeFrame(RemoteDesktopFrameKind.KEY, seq = 2, data = validKey)) { _, _, _ -> }
        assertEquals(1, keyframeRequests.get())

        // Attach surface (calls onKeyframeNeeded once) and verify DELTA is STILL blocked.
        decoder.attachDecoderSurface(FakeSurface(), 1280, 720)
        assertNotNull(fakeCodec)
        assertEquals(2, keyframeRequests.get())

        // (b) Malformed AVCC KEY -> avccAccessUnitToAnnexB == null -> rolls back frameGate + requests keyframe.
        decoder.submitFrame(makeFrame(RemoteDesktopFrameKind.KEY, seq = 3, data = byteArrayOf(0, 0, 0, 99, 0x65))) { _, _, _ -> }
        assertEquals(3, keyframeRequests.get())
        decoder.submitFrame(makeFrame(RemoteDesktopFrameKind.DELTA, seq = 4, data = validDelta)) { _, _, _ -> }
        assertTrue(fakeCodec!!.queuedInputs.isEmpty())
        assertEquals(4, keyframeRequests.get())

        // (c) inputIndex < 0 (dequeueInputBuffer timeout) -> rolls back frameGate + requests keyframe.
        fakeCodec!!.forceDequeueInputIndex = -1
        decoder.submitFrame(makeFrame(RemoteDesktopFrameKind.KEY, seq = 5, data = validKey)) { _, _, _ -> }
        assertEquals(5, keyframeRequests.get())

        fakeCodec!!.forceDequeueInputIndex = null
        decoder.submitFrame(makeFrame(RemoteDesktopFrameKind.DELTA, seq = 6, data = validDelta)) { _, _, _ -> }
        assertTrue(fakeCodec!!.queuedInputs.isEmpty())
        assertEquals(6, keyframeRequests.get())

        // (d) Valid KEY finally enters codec -> subsequent DELTA succeeds.
        decoder.submitFrame(makeFrame(RemoteDesktopFrameKind.KEY, seq = 7, data = validKey)) { _, _, _ -> }
        decoder.submitFrame(makeFrame(RemoteDesktopFrameKind.DELTA, seq = 8, data = validDelta)) { _, _, _ -> }
        assertEquals(2, fakeCodec!!.queuedInputs.size)
        assertEquals(6, keyframeRequests.get())
    }

    @Test
    fun `queued keyframe with delayed output keeps frameGate open so following delta can decode`() {
        lateinit var fakeCodec: FakeCodecInstance
        val keyframeRequests = AtomicInteger(0)

        val decoder = RemoteDesktopVideoDecoder(
            onVideoSizeChanged = { _, _ -> },
            onHardwareFrameRendered = {},
            onJpegFrameDecoded = { _, _, _ -> },
            onHardwareDecoderUnavailable = {},
            onKeyframeNeeded = { keyframeRequests.incrementAndGet() },
            executor = InlineDecoderExecutor(),
            codecFactory = VideoCodecFactory { _, config ->
                FakeCodecInstance(config = config, slotCount = 4, inputCapacity = 4_096).also { fakeCodec = it }
            },
        )

        decoder.attachDecoderSurface(FakeSurface(), 1280, 720)
        decoder.submitFrame(makeFrame(RemoteDesktopFrameKind.CONFIG, seq = 1, data = buildValidAvcC())) { _, _, _ -> }

        // Hardware decoder accepts the KEY input buffer, but output is not ready within 12ms.
        fakeCodec.emitOutputOnQueue = false
        var keyRendered = true
        decoder.submitFrame(
            makeFrame(RemoteDesktopFrameKind.KEY, seq = 2, data = buildAvccAccessUnit(64, nalHeader = 0x65)),
        ) { _, _, rendered -> keyRendered = rendered }

        assertFalse(keyRendered)
        assertEquals(1, fakeCodec.queuedInputs.size)
        assertEquals(0, keyframeRequests.get())

        // Following DELTA must NOT be dropped by frameGate and should decode + render normally.
        fakeCodec.emitOutputOnQueue = true
        var deltaRendered = false
        decoder.submitFrame(
            makeFrame(RemoteDesktopFrameKind.DELTA, seq = 3, data = buildAvccAccessUnit(64, nalHeader = 0x41)),
        ) { _, _, rendered -> deltaRendered = rendered }

        assertTrue(deltaRendered)
        assertEquals(2, fakeCodec.queuedInputs.size)
        assertEquals(0, keyframeRequests.get())
    }

    @Test
    fun `unaccepted keyframe resets frameGate even when draining a previously buffered output frame`() {
        lateinit var fakeCodec: FakeCodecInstance
        val keyframeRequests = AtomicInteger(0)

        val decoder = RemoteDesktopVideoDecoder(
            onVideoSizeChanged = { _, _ -> },
            onHardwareFrameRendered = {},
            onJpegFrameDecoded = { _, _, _ -> },
            onHardwareDecoderUnavailable = {},
            onKeyframeNeeded = { keyframeRequests.incrementAndGet() },
            executor = InlineDecoderExecutor(),
            codecFactory = VideoCodecFactory { _, config ->
                FakeCodecInstance(config = config, slotCount = 4, inputCapacity = 4_096).also { fakeCodec = it }
            },
        )

        decoder.attachDecoderSurface(FakeSurface(), 1280, 720)
        decoder.submitFrame(makeFrame(RemoteDesktopFrameKind.CONFIG, seq = 1, data = buildValidAvcC())) { _, _, _ -> }

        // Input queue stays full (-1 on both initial and retry attempts), while one stale output buffer drains.
        fakeCodec.forceDequeueInputIndex = -1
        fakeCodec.pendingOutputs.addLast(VideoOutputPollResult.Buffer(VideoOutputFrame(index = 0, size = 32)))
        var rendered = false
        decoder.submitFrame(
            makeFrame(RemoteDesktopFrameKind.KEY, seq = 2, data = buildAvccAccessUnit(64, nalHeader = 0x65)),
        ) { _, _, r -> rendered = r }

        assertTrue(rendered)
        assertTrue(fakeCodec.queuedInputs.isEmpty())
        assertEquals(1, keyframeRequests.get())

        // Even though the old output rendered, the new KEY was never queued -> DELTA must be blocked.
        fakeCodec.forceDequeueInputIndex = null
        decoder.submitFrame(
            makeFrame(RemoteDesktopFrameKind.DELTA, seq = 3, data = buildAvccAccessUnit(64, nalHeader = 0x41)),
        ) { _, _, _ -> }
        assertTrue(fakeCodec.queuedInputs.isEmpty())
        assertEquals(2, keyframeRequests.get())
    }

    // ==================== 3. detachSurfaceBlocking() & release() Concurrency ====================

    @Test
    fun `detachSurfaceBlocking waits for in-flight release stopCodecLocked instead of returning early`() {
        val executor = ThreadedDecoderExecutor()
        val frameEnteredCodec = CountDownLatch(1)
        val allowFrameToFinish = CountDownLatch(1)
        lateinit var fakeCodec: FakeCodecInstance

        val decoder = RemoteDesktopVideoDecoder(
            onVideoSizeChanged = { _, _ -> },
            onHardwareFrameRendered = {},
            onJpegFrameDecoded = { _, _, _ -> },
            onHardwareDecoderUnavailable = {},
            executor = executor,
            codecFactory = VideoCodecFactory { _, config ->
                FakeCodecInstance(
                    config = config,
                    slotCount = 4,
                    inputCapacity = 4_096,
                    onDequeueInputHook = {
                        frameEnteredCodec.countDown()
                        allowFrameToFinish.await(2_000L, TimeUnit.MILLISECONDS)
                    },
                ).also { fakeCodec = it }
            },
            detachTimeoutMs = 2_000L,
        )

        val configDone = CountDownLatch(1)
        decoder.attachDecoderSurface(FakeSurface(), 1280, 720)
        decoder.submitFrame(makeFrame(RemoteDesktopFrameKind.CONFIG, seq = 1, data = buildValidAvcC())) { _, _, _ ->
            configDone.countDown()
        }
        assertTrue(configDone.await(2_000L, TimeUnit.MILLISECONDS))

        // Block the decoder thread inside decodeAvccLocked on an in-flight KEY frame.
        decoder.submitFrame(makeFrame(RemoteDesktopFrameKind.KEY, seq = 2, data = buildAvccAccessUnit(64))) { _, _, _ -> }
        assertTrue(frameEnteredCodec.await(2_000L, TimeUnit.MILLISECONDS))

        // Trigger release() first (sets released = true and posts stopCodecLocked at front of queue).
        decoder.release()

        // Immediately invoke detachSurfaceBlocking() on another thread, mirroring SurfaceView.surfaceDestroyed.
        val detachReturned = CountDownLatch(1)
        val codecStoppedWhenDetachReturned = AtomicBoolean(false)
        val detachThread = Thread {
            decoder.detachSurfaceBlocking()
            codecStoppedWhenDetachReturned.set(fakeCodec.stopped && fakeCodec.released)
            detachReturned.countDown()
        }.apply { start() }

        // detachSurfaceBlocking MUST still be waiting while the codec is busy rendering on the surface.
        assertFalse(detachReturned.await(80L, TimeUnit.MILLISECONDS))
        assertFalse(fakeCodec.stopped)

        // Let the in-flight frame finish -> release stops/releases codec -> detachSurfaceBlocking wakes up.
        allowFrameToFinish.countDown()
        assertTrue(detachReturned.await(2_000L, TimeUnit.MILLISECONDS))
        detachThread.join(1_000L)
        assertTrue(codecStoppedWhenDetachReturned.get())
        assertTrue(executor.awaitShutdown())
    }

    @Test
    fun `detachSurfaceBlocking jumps ahead of queued frame backlog and invalidates queued attachSurface`() {
        val detachPosted = CountDownLatch(1)
        val executor = ThreadedDecoderExecutor(onFrontOfQueuePosted = { detachPosted.countDown() })
        val firstFrameEntered = CountDownLatch(1)
        val allowFirstFrameToFinish = CountDownLatch(1)
        val codecInstances = CopyOnWriteArrayList<FakeCodecInstance>()
        val firstDequeueTriggered = AtomicBoolean(false)

        val decoder = RemoteDesktopVideoDecoder(
            onVideoSizeChanged = { _, _ -> },
            onHardwareFrameRendered = {},
            onJpegFrameDecoded = { _, _, _ -> },
            onHardwareDecoderUnavailable = {},
            executor = executor,
            codecFactory = VideoCodecFactory { _, config ->
                FakeCodecInstance(
                    config = config,
                    slotCount = 4,
                    inputCapacity = 4_096,
                    onDequeueInputHook = {
                        if (firstDequeueTriggered.compareAndSet(false, true)) {
                            firstFrameEntered.countDown()
                            allowFirstFrameToFinish.await(2_000L, TimeUnit.MILLISECONDS)
                        }
                    },
                ).also { codecInstances.add(it) }
            },
            detachTimeoutMs = 2_000L,
        )

        val configDone = CountDownLatch(1)
        decoder.attachDecoderSurface(FakeSurface(), 1280, 720)
        decoder.submitFrame(makeFrame(RemoteDesktopFrameKind.CONFIG, seq = 1, data = buildValidAvcC())) { _, _, _ ->
            configDone.countDown()
        }
        assertTrue(configDone.await(2_000L, TimeUnit.MILLISECONDS))
        assertEquals(1, codecInstances.size)
        val firstCodec = codecInstances[0]

        // Block decoder thread on frame #2.
        decoder.submitFrame(makeFrame(RemoteDesktopFrameKind.KEY, seq = 2, data = buildAvccAccessUnit(64))) { _, _, _ -> }
        assertTrue(firstFrameEntered.await(2_000L, TimeUnit.MILLISECONDS))

        // Enqueue a backlog of frames AND a stale attachSurface behind frame #2.
        val backlogProcessed = CountDownLatch(10)
        for (seq in 3..12) {
            decoder.submitFrame(
                makeFrame(RemoteDesktopFrameKind.DELTA, seq = seq, data = buildAvccAccessUnit(64, nalHeader = 0x41)),
            ) { _, _, _ -> backlogProcessed.countDown() }
        }
        decoder.attachDecoderSurface(FakeSurface(), 1280, 720)

        // Detach surface synchronously from another thread: must jump ahead of backlog + stale attach.
        val detachDone = CountDownLatch(1)
        val queuedCountAtDetach = AtomicInteger(-1)
        val detachThread = Thread {
            decoder.detachSurfaceBlocking()
            queuedCountAtDetach.set(firstCodec.queuedInputs.size)
            detachDone.countDown()
        }.apply { start() }

        // Wait deterministically until detachSurfaceBlocking has enqueued at front, then release frame #2.
        assertTrue(detachPosted.await(2_000L, TimeUnit.MILLISECONDS))
        allowFirstFrameToFinish.countDown()

        assertTrue(detachDone.await(2_000L, TimeUnit.MILLISECONDS))
        detachThread.join(1_000L)
        assertTrue(firstCodec.stopped)
        assertTrue(firstCodec.released)
        // Only frame #2 was ever queued before detach stopped the codec.
        assertEquals(1, queuedCountAtDetach.get())

        // Drain the remaining queued callbacks and ensure the stale attachSurface did NOT recreate a codec.
        assertTrue(backlogProcessed.await(2_000L, TimeUnit.MILLISECONDS))
        decoder.release()
        assertTrue(executor.awaitShutdown())
        assertEquals(1, codecInstances.size)
        assertEquals(1, firstCodec.queuedInputs.size)
    }

    @Test
    fun `release cancels queued unexecuted frames, decrements pendingDecodeCount synchronously, and settles callbacks once`() {
        val executor = ThreadedDecoderExecutor()
        val firstFrameEntered = CountDownLatch(1)
        val allowFirstFrameToFinish = CountDownLatch(1)
        lateinit var fakeCodec: FakeCodecInstance

        val decoder = RemoteDesktopVideoDecoder(
            onVideoSizeChanged = { _, _ -> },
            onHardwareFrameRendered = {},
            onJpegFrameDecoded = { _, _, _ -> },
            onHardwareDecoderUnavailable = {},
            executor = executor,
            codecFactory = VideoCodecFactory { _, config ->
                FakeCodecInstance(
                    config = config,
                    slotCount = 4,
                    inputCapacity = 4_096,
                    onDequeueInputHook = {
                        firstFrameEntered.countDown()
                        allowFirstFrameToFinish.await(2_000L, TimeUnit.MILLISECONDS)
                    },
                ).also { fakeCodec = it }
            },
        )

        val configDone = CountDownLatch(1)
        decoder.attachDecoderSurface(FakeSurface(), 1280, 720)
        decoder.submitFrame(makeFrame(RemoteDesktopFrameKind.CONFIG, seq = 1, data = buildValidAvcC())) { _, _, _ ->
            configDone.countDown()
        }
        assertTrue(configDone.await(2_000L, TimeUnit.MILLISECONDS))

        val processedSeqs = CopyOnWriteArrayList<Int>()
        val firstFrameDone = CountDownLatch(1)

        // Frame #2 starts running and blocks on latch.
        decoder.submitFrame(makeFrame(RemoteDesktopFrameKind.KEY, seq = 2, data = buildAvccAccessUnit(64))) { seq, _, _ ->
            processedSeqs.add(seq)
            firstFrameDone.countDown()
        }
        assertTrue(firstFrameEntered.await(2_000L, TimeUnit.MILLISECONDS))

        // Queue 4 more frames (#3..#6) behind frame #2.
        for (seq in 3..6) {
            decoder.submitFrame(
                makeFrame(RemoteDesktopFrameKind.DELTA, seq = seq, data = buildAvccAccessUnit(64, nalHeader = 0x41)),
            ) { s, _, _ -> processedSeqs.add(s) }
        }
        assertEquals(5, decoder.pendingDecodeCount)

        // release() must synchronously cancel #3..#6 and decrement pendingDecodeCount from 5 -> 1 immediately.
        decoder.release()
        assertEquals(1, decoder.pendingDecodeCount)
        assertEquals(setOf(3, 4, 5, 6), processedSeqs.toSet())
        assertEquals(4, processedSeqs.size)

        // Allow in-flight frame #2 to finish and verify clean shutdown with exact-once callback accounting.
        allowFirstFrameToFinish.countDown()
        assertTrue(firstFrameDone.await(2_000L, TimeUnit.MILLISECONDS))
        assertTrue(executor.awaitShutdown())
        assertEquals(0, decoder.pendingDecodeCount)
        assertEquals(5, processedSeqs.size)
        assertEquals(setOf(2, 3, 4, 5, 6), processedSeqs.toSet())
        assertEquals(1, fakeCodec.queuedInputs.size)
        assertTrue(fakeCodec.stopped)
        assertTrue(fakeCodec.released)
    }
}
