package cn.sparkon.tutti.ui.remotedesktop

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.media.MediaCodec
import android.media.MediaFormat
import android.os.Build
import android.os.Handler
import android.os.HandlerThread
import android.view.Surface
import sh.kettu.kit.model.AvccConfig
import sh.kettu.kit.model.AvccConverter
import sh.kettu.kit.model.RemoteDesktopFrame
import sh.kettu.kit.model.RemoteDesktopFrameGate
import sh.kettu.kit.model.RemoteDesktopFrameKind
import java.nio.ByteBuffer
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicInteger
import java.util.concurrent.atomic.AtomicLong

/** Serial execution boundary for [RemoteDesktopVideoDecoder] so tests can run deterministically on JVM. */
internal interface DecoderExecutor {
    val isCurrentThread: Boolean
    fun post(task: Runnable): Boolean
    fun postAtFrontOfQueue(task: Runnable): Boolean
    fun removeCallbacks(task: Runnable)
    fun quitSafely()
}

private class HandlerThreadDecoderExecutor : DecoderExecutor {
    private val thread = HandlerThread("kettu-rd-decoder").apply { start() }
    private val handler = Handler(thread.looper)

    override val isCurrentThread: Boolean
        get() = Thread.currentThread() === thread

    override fun post(task: Runnable): Boolean = handler.post(task)

    override fun postAtFrontOfQueue(task: Runnable): Boolean = handler.postAtFrontOfQueue(task)

    override fun removeCallbacks(task: Runnable) {
        handler.removeCallbacks(task)
    }

    override fun quitSafely() {
        thread.quitSafely()
    }
}

/** Platform-neutral surface handle preserving reference identity semantics for Android [Surface]. */
internal interface DecoderSurface {
    val isValid: Boolean
}

private class AndroidDecoderSurface(val surface: Surface) : DecoderSurface {
    override val isValid: Boolean
        get() = surface.isValid

    override fun equals(other: Any?): Boolean =
        other is AndroidDecoderSurface && surface === other.surface

    override fun hashCode(): Int = System.identityHashCode(surface)
}

/** Configuration parameters applied when creating and starting a hardware H.264 decoder instance. */
internal data class VideoCodecConfig(
    val width: Int,
    val height: Int,
    val csd0: ByteArray,
    val csd1: ByteArray,
    val enableLowLatencyExtras: Boolean,
    val maxInputSize: Int?,
) {
    override fun equals(other: Any?): Boolean {
        if (this === other) return true
        if (other !is VideoCodecConfig) return false
        return width == other.width &&
            height == other.height &&
            csd0.contentEquals(other.csd0) &&
            csd1.contentEquals(other.csd1) &&
            enableLowLatencyExtras == other.enableLowLatencyExtras &&
            maxInputSize == other.maxInputSize
    }

    override fun hashCode(): Int {
        var r = width
        r = 31 * r + height
        r = 31 * r + csd0.contentHashCode()
        r = 31 * r + csd1.contentHashCode()
        r = 31 * r + enableLowLatencyExtras.hashCode()
        r = 31 * r + (maxInputSize ?: 0)
        return r
    }
}

internal data class VideoOutputFrame(
    val index: Int,
    val size: Int,
)

internal sealed interface VideoOutputPollResult {
    data class Buffer(val frame: VideoOutputFrame) : VideoOutputPollResult
    data class FormatChanged(val width: Int, val height: Int) : VideoOutputPollResult
    data object TryAgainLater : VideoOutputPollResult
}

internal interface VideoCodecInstance {
    fun dequeueInputBuffer(timeoutUs: Long): Int
    fun getInputBuffer(index: Int): ByteBuffer?
    fun queueInputBuffer(
        index: Int,
        offset: Int,
        size: Int,
        presentationTimeUs: Long,
        isKeyFrame: Boolean,
    )
    fun dequeueOutput(timeoutUs: Long): VideoOutputPollResult
    fun releaseOutputBuffer(index: Int, render: Boolean)
    fun stop()
    fun release()
}

internal fun interface VideoCodecFactory {
    fun createAndStart(surface: DecoderSurface, config: VideoCodecConfig): VideoCodecInstance?
}

private class AndroidMediaCodecInstance(
    private val codec: MediaCodec,
) : VideoCodecInstance {
    private val bufferInfo = MediaCodec.BufferInfo()

    override fun dequeueInputBuffer(timeoutUs: Long): Int = codec.dequeueInputBuffer(timeoutUs)

    override fun getInputBuffer(index: Int): ByteBuffer? = codec.getInputBuffer(index)

    override fun queueInputBuffer(
        index: Int,
        offset: Int,
        size: Int,
        presentationTimeUs: Long,
        isKeyFrame: Boolean,
    ) {
        val flags = if (isKeyFrame) MediaCodec.BUFFER_FLAG_KEY_FRAME else 0
        codec.queueInputBuffer(index, offset, size, presentationTimeUs, flags)
    }

    override fun dequeueOutput(timeoutUs: Long): VideoOutputPollResult {
        val outIndex = codec.dequeueOutputBuffer(bufferInfo, timeoutUs)
        return when {
            outIndex >= 0 -> VideoOutputPollResult.Buffer(VideoOutputFrame(outIndex, bufferInfo.size))
            outIndex == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED -> {
                val outFormat = codec.outputFormat
                val (w, h) = extractOutputSize(outFormat)
                VideoOutputPollResult.FormatChanged(w, h)
            }
            else -> VideoOutputPollResult.TryAgainLater
        }
    }

    override fun releaseOutputBuffer(index: Int, render: Boolean) {
        codec.releaseOutputBuffer(index, render)
    }

    override fun stop() {
        codec.stop()
    }

    override fun release() {
        codec.release()
    }

    private fun extractOutputSize(outFormat: MediaFormat): Pair<Int, Int> {
        val cropLeft = runCatching { outFormat.getInteger("crop-left") }.getOrNull()
        val cropRight = runCatching { outFormat.getInteger("crop-right") }.getOrNull()
        val cropTop = runCatching { outFormat.getInteger("crop-top") }.getOrNull()
        val cropBottom = runCatching { outFormat.getInteger("crop-bottom") }.getOrNull()

        val w = if (cropLeft != null && cropRight != null && cropRight >= cropLeft) {
            cropRight - cropLeft + 1
        } else {
            runCatching { outFormat.getInteger(MediaFormat.KEY_WIDTH) }.getOrDefault(0)
        }
        val h = if (cropTop != null && cropBottom != null && cropBottom >= cropTop) {
            cropBottom - cropTop + 1
        } else {
            runCatching { outFormat.getInteger(MediaFormat.KEY_HEIGHT) }.getOrDefault(0)
        }
        return w to h
    }
}

private object AndroidMediaCodecFactory : VideoCodecFactory {
    override fun createAndStart(surface: DecoderSurface, config: VideoCodecConfig): VideoCodecInstance? {
        val androidSurface = (surface as? AndroidDecoderSurface)?.surface ?: return null
        var instance: MediaCodec? = null
        return runCatching {
            val format = MediaFormat.createVideoFormat(
                MediaFormat.MIMETYPE_VIDEO_AVC,
                config.width,
                config.height,
            )
            format.setByteBuffer("csd-0", ByteBuffer.wrap(config.csd0))
            format.setByteBuffer("csd-1", ByteBuffer.wrap(config.csd1))
            if (config.maxInputSize != null && config.maxInputSize > 0) {
                format.setInteger(MediaFormat.KEY_MAX_INPUT_SIZE, config.maxInputSize)
            }
            if (config.enableLowLatencyExtras) {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                    format.setInteger(MediaFormat.KEY_LOW_LATENCY, 1)
                }
                format.setInteger(MediaFormat.KEY_OPERATING_RATE, Short.MAX_VALUE.toInt())
                format.setInteger(MediaFormat.KEY_PRIORITY, 0)
            }
            instance = MediaCodec.createDecoderByType(MediaFormat.MIMETYPE_VIDEO_AVC)
            instance!!.configure(format, androidSurface, null, 0)
            instance!!.start()
            AndroidMediaCodecInstance(instance!!)
        }.onFailure {
            runCatching { instance?.stop() }
            runCatching { instance?.release() }
        }.getOrNull()
    }
}

/**
 * Low-latency hardware `MediaCodec` H.264 decoder with software JPEG fallback for Remote Desktop.
 *
 * All `MediaCodec` configuration, input submission, output rendering, and release work executes
 * serially on a dedicated background [HandlerThread] so the Compose UI thread is never blocked.
 */
internal class RemoteDesktopVideoDecoder internal constructor(
    private val onVideoSizeChanged: (width: Int, height: Int) -> Unit,
    private val onHardwareFrameRendered: () -> Unit,
    private val onJpegFrameDecoded: (bitmap: Bitmap, width: Int, height: Int) -> Unit,
    private val onHardwareDecoderUnavailable: () -> Unit,
    private val onKeyframeNeeded: () -> Unit = {},
    private val executor: DecoderExecutor = HandlerThreadDecoderExecutor(),
    private val codecFactory: VideoCodecFactory = AndroidMediaCodecFactory,
    private val detachTimeoutMs: Long = DEFAULT_DETACH_TIMEOUT_MS,
) {
    private val released = AtomicBoolean(false)
    private val pendingFrames = AtomicInteger(0)
    private val latestJpegSeq = AtomicInteger(Int.MIN_VALUE)
    private val surfaceGeneration = AtomicLong(0L)
    private val releaseFinishedLatch = CountDownLatch(1)
    private val pendingFrameTasks = ConcurrentHashMap.newKeySet<PendingFrameTask>()
    private val frameGate = RemoteDesktopFrameGate()

    /** Number of video frames currently queued or decoding on the decoder thread. */
    val pendingDecodeCount: Int
        get() = pendingFrames.get().coerceAtLeast(0)

    private var surface: DecoderSurface? = null
    private var avccConfig: AvccConfig? = null
    private var codec: VideoCodecInstance? = null
    private var widthHint: Int = 1280
    private var heightHint: Int = 720
    private var outputWidth: Int = 0
    private var outputHeight: Int = 0
    private var syntheticPtsUs: Long = 0L
    private var maxInputSizeHint: Int = 0
    private var configuredMaxInputSize: Int = 0
    private var maxInputSizeRejected: Boolean = false

    private inner class PendingFrameTask(
        private val seq: Int,
        private val onProcessed: (seq: Int, decodeMs: Double?, rendered: Boolean) -> Unit,
        private val block: () -> Unit,
    ) : Runnable {
        private val settled = AtomicBoolean(false)

        fun cancelBeforeRun(): Boolean {
            if (!settled.compareAndSet(false, true)) return false
            pendingFrameTasks.remove(this)
            pendingFrames.decrementAndGet()
            onProcessed(seq, null, false)
            return true
        }

        override fun run() {
            pendingFrameTasks.remove(this)
            if (!settled.compareAndSet(false, true)) return
            try {
                if (released.get()) {
                    onProcessed(seq, null, false)
                    return
                }
                block()
            } finally {
                pendingFrames.decrementAndGet()
            }
        }
    }

    private data class DecodeOutcome(
        val inputQueued: Boolean,
        val rendered: Boolean,
        val recoveryTriggered: Boolean = false,
    )

    private data class DrainOutcome(
        val drainedAny: Boolean,
        val rendered: Boolean,
    )

    private enum class InputSubmitResult {
        Queued,
        BufferUnavailable,
        Recovered,
    }

    /** Updates expected encoded dimensions before the first output format change arrives. */
    fun updateDimensionsHint(width: Int, height: Int) {
        if (released.get() || width <= 0 || height <= 0) return
        executor.post {
            if (released.get()) return@post
            widthHint = width
            heightHint = height
        }
    }

    /** Attaches a valid [Surface] from `SurfaceView` and starts decoding if config is ready. */
    fun attachSurface(newSurface: Surface, width: Int, height: Int) {
        attachDecoderSurface(AndroidDecoderSurface(newSurface), width, height)
    }

    internal fun attachDecoderSurface(newSurface: DecoderSurface, width: Int, height: Int) {
        if (released.get()) return
        val gen = surfaceGeneration.incrementAndGet()
        executor.post {
            if (released.get() || surfaceGeneration.get() != gen) return@post
            if (width > 0 && height > 0 && widthHint <= 0) {
                widthHint = width
                heightHint = height
            }
            if (surface == newSurface && codec != null) return@post
            stopCodecLocked()
            surface = newSurface
            frameGate.onSurfaceOrCodecReset(preserveConfig = true)
            if (avccConfig != null) {
                startCodecLocked()
                onKeyframeNeeded()
            }
        }
    }

    /**
     * Detaches the `SurfaceView` surface synchronously before Android destroys it so `MediaCodec`
     * never renders onto an abandoned `Surface`.
     *
     * Uses front-of-queue dispatch to bypass queued frames, and awaits an in-flight [release] if
     * teardown has already started.
     */
    fun detachSurfaceBlocking() {
        surfaceGeneration.incrementAndGet()
        if (executor.isCurrentThread) {
            stopCodecLocked()
            surface = null
            frameGate.onSurfaceOrCodecReset(preserveConfig = true)
            return
        }
        if (released.get()) {
            runCatching { releaseFinishedLatch.await(detachTimeoutMs, TimeUnit.MILLISECONDS) }
            return
        }
        val latch = CountDownLatch(1)
        val posted = executor.postAtFrontOfQueue {
            try {
                stopCodecLocked()
                surface = null
                frameGate.onSurfaceOrCodecReset(preserveConfig = true)
            } finally {
                latch.countDown()
            }
        }
        if (posted) {
            runCatching { latch.await(detachTimeoutMs, TimeUnit.MILLISECONDS) }
        } else if (released.get()) {
            runCatching { releaseFinishedLatch.await(detachTimeoutMs, TimeUnit.MILLISECONDS) }
        }
    }

    /**
     * Processes one [RemoteDesktopFrame] (`config`, `key`, `delta`, or `jpeg`) on the decoder
     * thread and notifies [onProcessed] with `(seq, decodeMs, rendered)` for ACK coalescing.
     */
    fun submitFrame(
        frame: RemoteDesktopFrame,
        onProcessed: (seq: Int, decodeMs: Double?, rendered: Boolean) -> Unit,
    ) {
        if (released.get()) {
            onProcessed(frame.seq, null, false)
            return
        }
        val payloadCopy = frame.data.copyOf()
        if (frame.kind == RemoteDesktopFrameKind.JPEG) {
            while (true) {
                val cur = latestJpegSeq.get()
                if (frame.seq <= cur || latestJpegSeq.compareAndSet(cur, frame.seq)) break
            }
        }
        pendingFrames.incrementAndGet()
        val task = PendingFrameTask(frame.seq, onProcessed) {
            when (frame.kind) {
                RemoteDesktopFrameKind.CONFIG -> {
                    val startNs = System.nanoTime()
                    configureLocked(payloadCopy, frame.width, frame.height)
                    val elapsedMs = (System.nanoTime() - startNs) / 1_000_000.0
                    onProcessed(frame.seq, elapsedMs, false)
                }

                RemoteDesktopFrameKind.JPEG -> {
                    // Drop stale queued JPEG frames immediately so only the newest frame decodes.
                    if (frame.seq < latestJpegSeq.get()) {
                        onProcessed(frame.seq, null, false)
                        return@PendingFrameTask
                    }
                    val startNs = System.nanoTime()
                    val bitmap = runCatching {
                        BitmapFactory.decodeByteArray(payloadCopy, 0, payloadCopy.size)
                    }.getOrNull()
                    val elapsedMs = (System.nanoTime() - startNs) / 1_000_000.0
                    if (bitmap != null) {
                        val w = if (frame.width > 0) frame.width else bitmap.width
                        val h = if (frame.height > 0) frame.height else bitmap.height
                        if (w != outputWidth || h != outputHeight) {
                            outputWidth = w
                            outputHeight = h
                            onVideoSizeChanged(w, h)
                        }
                        onJpegFrameDecoded(bitmap, w, h)
                        onProcessed(frame.seq, elapsedMs, true)
                    } else {
                        onProcessed(frame.seq, elapsedMs, false)
                    }
                }

                RemoteDesktopFrameKind.KEY, RemoteDesktopFrameKind.DELTA -> {
                    if (!frameGate.shouldDecode(frame.kind)) {
                        onProcessed(frame.seq, null, false)
                        onKeyframeNeeded()
                        return@PendingFrameTask
                    }
                    val startNs = System.nanoTime()
                    val outcome = decodeAvccLocked(
                        accessUnit = payloadCopy,
                        isKeyFrame = frame.kind == RemoteDesktopFrameKind.KEY,
                        timestampUs = frame.timestampUs,
                        frameWidth = frame.width,
                        frameHeight = frame.height,
                    )
                    if (!outcome.inputQueued && !outcome.recoveryTriggered) {
                        frameGate.onSurfaceOrCodecReset(preserveConfig = avccConfig != null)
                        onKeyframeNeeded()
                    }
                    val elapsedMs = (System.nanoTime() - startNs) / 1_000_000.0
                    val decodeMs = if (outcome.inputQueued || outcome.rendered) elapsedMs else null
                    onProcessed(frame.seq, decodeMs, outcome.rendered)
                }
            }
        }
        pendingFrameTasks.add(task)
        val posted = executor.post(task)
        if (!posted || released.get()) {
            executor.removeCallbacks(task)
            task.cancelBeforeRun()
        }
    }

    /** Clears decoder state across display switches or pause/resume transitions. */
    fun reset() {
        if (released.get()) return
        latestJpegSeq.set(Int.MIN_VALUE)
        executor.post {
            if (released.get()) return@post
            stopCodecLocked()
            avccConfig = null
            outputWidth = 0
            outputHeight = 0
            maxInputSizeHint = 0
            maxInputSizeRejected = false
            frameGate.onSurfaceOrCodecReset(preserveConfig = false)
        }
    }

    /** Permanently releases the `MediaCodec` instance and stops the background decoder thread. */
    fun release() {
        if (!released.compareAndSet(false, true)) return
        surfaceGeneration.incrementAndGet()
        latestJpegSeq.set(Int.MIN_VALUE)
        cancelPendingFrameTasks()
        if (executor.isCurrentThread) {
            finishReleaseLocked()
            return
        }
        val posted = executor.postAtFrontOfQueue {
            finishReleaseLocked()
        }
        if (!posted) {
            cancelPendingFrameTasks()
            releaseFinishedLatch.countDown()
        }
    }

    private fun finishReleaseLocked() {
        try {
            cancelPendingFrameTasks()
            stopCodecLocked()
            avccConfig = null
            surface = null
            maxInputSizeHint = 0
            maxInputSizeRejected = false
            frameGate.onSurfaceOrCodecReset(preserveConfig = false)
        } finally {
            releaseFinishedLatch.countDown()
            executor.quitSafely()
        }
    }

    private fun cancelPendingFrameTasks() {
        val iterator = pendingFrameTasks.iterator()
        while (iterator.hasNext()) {
            val task = iterator.next()
            executor.removeCallbacks(task)
            task.cancelBeforeRun()
        }
    }

    private fun configureLocked(avccBytes: ByteArray, width: Int, height: Int) {
        stopCodecLocked()
        if (width > 0 && height > 0) {
            widthHint = width
            heightHint = height
        }
        val parsed = AvccConverter.parseAvcC(avccBytes)
        avccConfig = parsed
        if (parsed == null) {
            frameGate.onSurfaceOrCodecReset(preserveConfig = false)
            onHardwareDecoderUnavailable()
            return
        }
        frameGate.onConfigReceived()
        if (surface != null) {
            startCodecLocked()
        }
    }

    private fun startCodecLocked() {
        stopCodecLocked()
        val targetSurface = surface ?: return
        val config = avccConfig ?: return
        if (!targetSurface.isValid) return

        val w = widthHint.coerceAtLeast(16)
        val h = heightHint.coerceAtLeast(16)
        val desiredMaxInputSize = if (maxInputSizeRejected) {
            null
        } else {
            maxOf(computeInitialMaxInputSize(w, h), maxInputSizeHint)
        }

        var appliedMaxInputSize = 0
        var started = if (desiredMaxInputSize != null) {
            tryConfigureAndStart(
                targetSurface = targetSurface,
                config = config,
                width = w,
                height = h,
                enableLowLatencyExtras = true,
                maxInputSize = desiredMaxInputSize,
            ) ?: tryConfigureAndStart(
                targetSurface = targetSurface,
                config = config,
                width = w,
                height = h,
                enableLowLatencyExtras = false,
                maxInputSize = desiredMaxInputSize,
            )
        } else {
            null
        }

        if (started != null && desiredMaxInputSize != null) {
            appliedMaxInputSize = desiredMaxInputSize
        } else if (started == null) {
            // Fall back without explicit KEY_MAX_INPUT_SIZE if the device codec rejects it.
            started = tryConfigureAndStart(
                targetSurface = targetSurface,
                config = config,
                width = w,
                height = h,
                enableLowLatencyExtras = true,
                maxInputSize = null,
            ) ?: tryConfigureAndStart(
                targetSurface = targetSurface,
                config = config,
                width = w,
                height = h,
                enableLowLatencyExtras = false,
                maxInputSize = null,
            )
            if (started != null && desiredMaxInputSize != null) {
                maxInputSizeRejected = true
            }
        }

        if (started != null) {
            codec = started
            configuredMaxInputSize = appliedMaxInputSize
            if (outputWidth != w || outputHeight != h) {
                outputWidth = w
                outputHeight = h
                onVideoSizeChanged(w, h)
            }
        } else {
            stopCodecLocked()
            onHardwareDecoderUnavailable()
        }
    }

    private fun tryConfigureAndStart(
        targetSurface: DecoderSurface,
        config: AvccConfig,
        width: Int,
        height: Int,
        enableLowLatencyExtras: Boolean,
        maxInputSize: Int?,
    ): VideoCodecInstance? = codecFactory.createAndStart(
        surface = targetSurface,
        config = VideoCodecConfig(
            width = width,
            height = height,
            csd0 = config.csd0,
            csd1 = config.csd1,
            enableLowLatencyExtras = enableLowLatencyExtras,
            maxInputSize = maxInputSize,
        ),
    )

    private fun decodeAvccLocked(
        accessUnit: ByteArray,
        isKeyFrame: Boolean,
        timestampUs: Long,
        frameWidth: Int,
        frameHeight: Int,
    ): DecodeOutcome {
        val config = avccConfig ?: return DecodeOutcome(inputQueued = false, rendered = false)
        if (frameWidth > 0 && frameHeight > 0 && (frameWidth != widthHint || frameHeight != heightHint)) {
            widthHint = frameWidth
            heightHint = frameHeight
        }
        if (codec == null && surface != null) {
            startCodecLocked()
        }
        val instance = codec ?: return DecodeOutcome(inputQueued = false, rendered = false)
        val annexB = AvccConverter.avccAccessUnitToAnnexB(accessUnit, config.nalLengthSize)
            ?: return DecodeOutcome(inputQueued = false, rendered = false)

        return runCatching {
            var inputQueued = false
            val inputIndex = instance.dequeueInputBuffer(INPUT_DEQUEUE_TIMEOUT_US)
            if (inputIndex >= 0) {
                when (submitToInputBufferLocked(instance, inputIndex, annexB, isKeyFrame, timestampUs)) {
                    InputSubmitResult.Queued -> inputQueued = true
                    InputSubmitResult.BufferUnavailable -> {
                        return@runCatching DecodeOutcome(inputQueued = false, rendered = false)
                    }
                    InputSubmitResult.Recovered -> {
                        return@runCatching DecodeOutcome(
                            inputQueued = false,
                            rendered = false,
                            recoveryTriggered = true,
                        )
                    }
                }
            }

            val drain = drainOutputsLocked(instance, firstTryTimeoutUs = OUTPUT_DEQUEUE_TIMEOUT_US)
            var rendered = drain.rendered

            // If input slots were transiently full and draining freed output buffers, retry input once.
            if (!inputQueued && drain.drainedAny) {
                val retryIndex = instance.dequeueInputBuffer(0L)
                if (retryIndex >= 0) {
                    when (submitToInputBufferLocked(instance, retryIndex, annexB, isKeyFrame, timestampUs)) {
                        InputSubmitResult.Queued -> {
                            inputQueued = true
                            val followUp = drainOutputsLocked(instance, firstTryTimeoutUs = 0L)
                            if (followUp.rendered) rendered = true
                        }
                        InputSubmitResult.BufferUnavailable -> {
                            return@runCatching DecodeOutcome(inputQueued = false, rendered = rendered)
                        }
                        InputSubmitResult.Recovered -> {
                            return@runCatching DecodeOutcome(
                                inputQueued = false,
                                rendered = rendered,
                                recoveryTriggered = true,
                            )
                        }
                    }
                }
            }

            DecodeOutcome(inputQueued = inputQueued, rendered = rendered)
        }.getOrElse {
            recoverCodecFailureLocked()
            DecodeOutcome(inputQueued = false, rendered = false, recoveryTriggered = true)
        }
    }

    private fun submitToInputBufferLocked(
        instance: VideoCodecInstance,
        inputIndex: Int,
        annexB: ByteArray,
        isKeyFrame: Boolean,
        timestampUs: Long,
    ): InputSubmitResult {
        val inputBuf = instance.getInputBuffer(inputIndex)
        if (inputBuf == null) {
            val returned = runCatching {
                instance.queueInputBuffer(inputIndex, 0, 0, 0L, isKeyFrame = false)
            }
            if (returned.isFailure) {
                recoverCodecFailureLocked()
                return InputSubmitResult.Recovered
            }
            return InputSubmitResult.BufferUnavailable
        }
        inputBuf.clear()
        if (inputBuf.remaining() < annexB.size) {
            runCatching {
                instance.queueInputBuffer(inputIndex, 0, 0, 0L, isKeyFrame = false)
            }
            handleOversizedInputLocked(annexB.size)
            return InputSubmitResult.Recovered
        }
        inputBuf.put(annexB)
        val pts = if (timestampUs > 0L) {
            syntheticPtsUs = maxOf(syntheticPtsUs + 1L, timestampUs)
            syntheticPtsUs
        } else {
            syntheticPtsUs += 16_667L
            syntheticPtsUs
        }
        instance.queueInputBuffer(inputIndex, 0, annexB.size, pts, isKeyFrame = isKeyFrame)
        return InputSubmitResult.Queued
    }

    private fun handleOversizedInputLocked(requiredBytes: Int) {
        val currentConfigured = configuredMaxInputSize
        val nextHint = computeExpandedMaxInputSize(
            width = widthHint,
            height = heightHint,
            requiredBytes = requiredBytes,
            currentMaxInputSize = maxOf(currentConfigured, maxInputSizeHint),
        )
        if (!maxInputSizeRejected && nextHint > currentConfigured) {
            maxInputSizeHint = nextHint
            startCodecLocked()
        }
        frameGate.onSurfaceOrCodecReset(preserveConfig = avccConfig != null)
        onKeyframeNeeded()
    }

    private fun drainOutputsLocked(
        instance: VideoCodecInstance,
        firstTryTimeoutUs: Long,
    ): DrainOutcome {
        // Drain all ready output buffers and render ONLY the newest frame when queued.
        val readyIndices = ArrayList<Int>(4)
        var drainedAny = false
        var drainTries = 0
        while (drainTries < 8) {
            drainTries++
            val timeoutUs = if (drainTries == 1) firstTryTimeoutUs else 0L
            when (val poll = instance.dequeueOutput(timeoutUs)) {
                is VideoOutputPollResult.Buffer -> {
                    drainedAny = true
                    if (poll.frame.size > 0) {
                        readyIndices.add(poll.frame.index)
                    } else {
                        instance.releaseOutputBuffer(poll.frame.index, false)
                    }
                }

                is VideoOutputPollResult.FormatChanged -> {
                    updateOutputSize(poll.width, poll.height)
                }

                VideoOutputPollResult.TryAgainLater -> break
            }
        }
        if (readyIndices.isEmpty()) {
            return DrainOutcome(drainedAny = drainedAny, rendered = false)
        }
        val lastIdx = readyIndices.lastIndex
        for (i in 0 until lastIdx) {
            instance.releaseOutputBuffer(readyIndices[i], false)
        }
        instance.releaseOutputBuffer(readyIndices[lastIdx], true)
        onHardwareFrameRendered()
        return DrainOutcome(drainedAny = true, rendered = true)
    }

    private fun updateOutputSize(w: Int, h: Int) {
        if (w > 0 && h > 0 && (w != outputWidth || h != outputHeight)) {
            outputWidth = w
            outputHeight = h
            onVideoSizeChanged(w, h)
        }
    }

    private fun recoverCodecFailureLocked() {
        stopCodecLocked()
        frameGate.onSurfaceOrCodecReset(preserveConfig = avccConfig != null)
        onKeyframeNeeded()
    }

    private fun stopCodecLocked() {
        val current = codec
        codec = null
        configuredMaxInputSize = 0
        if (current == null) return
        runCatching { current.stop() }
        runCatching { current.release() }
    }

    companion object {
        internal const val MIN_INPUT_BUFFER_BYTES: Int = 256 * 1024
        internal const val MAX_INPUT_BUFFER_BYTES: Int = 8 * 1024 * 1024
        internal const val DEFAULT_DETACH_TIMEOUT_MS: Long = 300L
        private const val INPUT_DEQUEUE_TIMEOUT_US: Long = 15_000L
        private const val OUTPUT_DEQUEUE_TIMEOUT_US: Long = 12_000L

        internal fun computeInitialMaxInputSize(width: Int, height: Int): Int {
            val pixels = width.coerceAtLeast(16).toLong() * height.coerceAtLeast(16).toLong()
            return pixels.coerceIn(MIN_INPUT_BUFFER_BYTES.toLong(), MAX_INPUT_BUFFER_BYTES.toLong()).toInt()
        }

        internal fun computeExpandedMaxInputSize(
            width: Int,
            height: Int,
            requiredBytes: Int,
            currentMaxInputSize: Int,
        ): Int {
            val pixels = width.coerceAtLeast(16).toLong() * height.coerceAtLeast(16).toLong()
            val doubledRequired = requiredBytes.toLong().coerceAtLeast(0L) * 2L
            val doubledCurrent = if (currentMaxInputSize > 0) currentMaxInputSize.toLong() * 2L else 0L
            val target = maxOf(pixels, doubledRequired, doubledCurrent, MIN_INPUT_BUFFER_BYTES.toLong())
            return target.coerceAtMost(MAX_INPUT_BUFFER_BYTES.toLong()).toInt()
        }
    }
}
