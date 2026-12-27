// Adapted from https://github.com/KettuAI/android/blob/v0.0.36/app/src/main/kotlin/sh/kettu/android/system/WebRtcPeerSystem.kt
package cn.sparkon.tutti.system

import android.content.Context
import org.webrtc.DataChannel
import org.webrtc.IceCandidate
import org.webrtc.MediaConstraints
import org.webrtc.MediaStream
import org.webrtc.PeerConnection
import org.webrtc.PeerConnectionFactory
import org.webrtc.RtpReceiver
import org.webrtc.SdpObserver
import org.webrtc.SessionDescription
import sh.kettu.kit.remote.P2PConstants
import sh.kettu.kit.remote.P2PPeerSystem
import sh.kettu.kit.remote.P2PValidation
import sh.kettu.kit.remote.PeerConnectionState
import sh.kettu.kit.remote.PeerDataChannel
import sh.kettu.kit.remote.PeerIceCandidate
import sh.kettu.kit.remote.PeerIceState
import sh.kettu.kit.remote.PeerSessionDescription
import java.nio.ByteBuffer
import java.util.concurrent.Executor
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicInteger
import java.util.concurrent.atomic.AtomicReference
import java.util.concurrent.locks.ReentrantLock
import sh.kettu.kit.remote.PeerConnection as KettuPeerConnection

/**
 * Android WebRTC ICE/DTLS/SCTP DataChannel backend implementing [P2PPeerSystem] via
 * `io.getstream:stream-webrtc-android`.
 *
 * Guarantees:
 * - Strictly STUN-only (`P2PValidation.selectStunServers`); TURN is never configured.
 * - Lazy one-time `PeerConnectionFactory` initialization so app startup pays zero WebRTC cost.
 * - All `PeerConnection` and `DataChannel` native teardowns share a single serial cleanup executor
 *   so previously queued `DataChannel` disposals always finish before `PeerConnection.dispose()`,
 *   and tearing down from inside WebRTC signaling-thread observer callbacks never deadlocks.
 * - Every native call is guarded by a non-blocking-on-dispose [NativeDisposeGuard] so `dispose()`
 *   waits for in-flight native calls without introducing signaling-thread AB-BA deadlocks.
 */
class WebRtcPeerSystem(
    context: Context,
    private val stunProvider: suspend () -> List<String>,
) : P2PPeerSystem {
    private val appContext: Context = context.applicationContext

    override suspend fun stunServers(): List<String> = stunProvider()

    override fun createPeerConnection(iceServers: List<String>): KettuPeerConnection {
        val factory = ensureFactory(appContext)
        // Defense-in-depth: strip TURN and invalid entries even if caller passed raw strings.
        val stunOnlyUrls = P2PValidation.selectStunServers(iceServers)
        val servers = stunOnlyUrls.map { url ->
            PeerConnection.IceServer.builder(url).createIceServer()
        }
        val config = PeerConnection.RTCConfiguration(servers).apply {
            sdpSemantics = PeerConnection.SdpSemantics.UNIFIED_PLAN
            iceTransportsType = PeerConnection.IceTransportsType.ALL
            bundlePolicy = PeerConnection.BundlePolicy.MAXBUNDLE
            rtcpMuxPolicy = PeerConnection.RtcpMuxPolicy.REQUIRE
        }
        return AndroidWebRtcPeerConnection(cleanupExecutor = WebRtcCleanup.executor) { observer ->
            val nativePc = factory.createPeerConnection(config, adaptPeerConnectionObserver(observer))
                ?: throw IllegalStateException("Failed to create WebRTC PeerConnection")
            StreamWebRtcPeerConnection(nativePc)
        }
    }

    private companion object {
        private val initLock = Any()

        @Volatile
        private var factory: PeerConnectionFactory? = null

        private fun ensureFactory(context: Context): PeerConnectionFactory {
            factory?.let { return it }
            return synchronized(initLock) {
                factory?.let { return it }
                PeerConnectionFactory.initialize(
                    PeerConnectionFactory.InitializationOptions.builder(context)
                        .setEnableInternalTracer(false)
                        .createInitializationOptions(),
                )
                PeerConnectionFactory.builder()
                    .createPeerConnectionFactory()
                    .also { factory = it }
            }
        }
    }
}

/**
 * Coordinates concurrent native WebRTC calls against a single terminal `dispose()`.
 *
 * Unlike a blocking mutex or `ReentrantReadWriteLock`, [tryEnter] immediately returns `false`
 * once [beginDispose] sets the disposing bit instead of blocking behind a waiting disposer.
 * This prevents AB-BA and three-thread writer-preference deadlocks when a WebRTC signaling-thread
 * callback (such as `onStateChange` or `onCreateSuccess`) executes while another thread holds a
 * native call marshaling to the signaling thread and the cleanup executor begins disposal.
 */
internal class NativeDisposeGuard {
    private val state = AtomicInteger(0)
    private val waitLock = ReentrantLock()
    private val allExited = waitLock.newCondition()

    fun tryEnter(): Boolean {
        while (true) {
            val cur = state.get()
            if (cur < 0 || cur == ACTIVE_MASK) return false
            if (state.compareAndSet(cur, cur + 1)) return true
        }
    }

    fun exit() {
        val after = state.decrementAndGet()
        if (after == DISPOSING_BIT) {
            waitLock.lock()
            try {
                allExited.signalAll()
            } finally {
                waitLock.unlock()
            }
        }
    }

    inline fun <R> withNative(onDisposed: () -> R, block: () -> R): R {
        if (!tryEnter()) return onDisposed()
        return try {
            block()
        } finally {
            exit()
        }
    }

    /**
     * Marks the native handle as disposing so no new callers can enter, then waits uninterruptibly
     * until all already-entered in-flight native calls have exited.
     *
     * Returns `true` for the single caller that wins disposal, `false` if already disposing/disposed.
     */
    fun beginDispose(): Boolean {
        while (true) {
            val cur = state.get()
            if (cur < 0) return false
            if (state.compareAndSet(cur, cur or DISPOSING_BIT)) break
        }
        waitLock.lock()
        try {
            while ((state.get() and ACTIVE_MASK) != 0) {
                allExited.awaitUninterruptibly()
            }
        } finally {
            waitLock.unlock()
        }
        return true
    }

    private companion object {
        private const val DISPOSING_BIT = Int.MIN_VALUE
        private const val ACTIVE_MASK = Int.MAX_VALUE
    }
}

internal interface NativeDataChannel {
    fun label(): String
    fun state(): DataChannel.State
    fun bufferedAmount(): Long
    fun registerObserver(observer: DataChannel.Observer)
    fun unregisterObserver()
    fun send(buffer: DataChannel.Buffer): Boolean
    fun close()
    fun dispose()
}

internal interface NativePeerConnectionObserver {
    fun onIceConnectionChange(newState: PeerConnection.IceConnectionState?)
    fun onStandardizedIceConnectionChange(newState: PeerConnection.IceConnectionState?)
    fun onConnectionChange(newState: PeerConnection.PeerConnectionState?)
    fun onIceCandidate(candidate: IceCandidate?)
    fun onDataChannel(dataChannel: NativeDataChannel?)
}

internal interface NativePeerConnection {
    fun createDataChannel(label: String, init: DataChannel.Init): NativeDataChannel?
    fun createOffer(observer: SdpObserver, constraints: MediaConstraints)
    fun createAnswer(observer: SdpObserver, constraints: MediaConstraints)
    fun setLocalDescription(observer: SdpObserver, sdp: SessionDescription)
    fun setRemoteDescription(observer: SdpObserver, sdp: SessionDescription)
    fun addIceCandidate(candidate: IceCandidate): Boolean
    fun close()
    fun dispose()
}

private class StreamWebRtcDataChannel(
    private val dc: DataChannel,
) : NativeDataChannel {
    override fun label(): String = dc.label()
    override fun state(): DataChannel.State = dc.state()
    override fun bufferedAmount(): Long = dc.bufferedAmount()
    override fun registerObserver(observer: DataChannel.Observer) = dc.registerObserver(observer)
    override fun unregisterObserver() = dc.unregisterObserver()
    override fun send(buffer: DataChannel.Buffer): Boolean = dc.send(buffer)
    override fun close() = dc.close()
    override fun dispose() = dc.dispose()
}

private class StreamWebRtcPeerConnection(
    private val pc: PeerConnection,
) : NativePeerConnection {
    override fun createDataChannel(label: String, init: DataChannel.Init): NativeDataChannel? =
        pc.createDataChannel(label, init)?.let(::StreamWebRtcDataChannel)

    override fun createOffer(observer: SdpObserver, constraints: MediaConstraints) =
        pc.createOffer(observer, constraints)

    override fun createAnswer(observer: SdpObserver, constraints: MediaConstraints) =
        pc.createAnswer(observer, constraints)

    override fun setLocalDescription(observer: SdpObserver, sdp: SessionDescription) =
        pc.setLocalDescription(observer, sdp)

    override fun setRemoteDescription(observer: SdpObserver, sdp: SessionDescription) =
        pc.setRemoteDescription(observer, sdp)

    override fun addIceCandidate(candidate: IceCandidate): Boolean =
        pc.addIceCandidate(candidate)

    override fun close() = pc.close()

    override fun dispose() = pc.dispose()
}

private fun adaptPeerConnectionObserver(observer: NativePeerConnectionObserver): PeerConnection.Observer =
    object : PeerConnection.Observer {
        override fun onSignalingChange(newState: PeerConnection.SignalingState?) = Unit

        override fun onIceConnectionChange(newState: PeerConnection.IceConnectionState?) =
            observer.onIceConnectionChange(newState)

        override fun onStandardizedIceConnectionChange(newState: PeerConnection.IceConnectionState?) =
            observer.onStandardizedIceConnectionChange(newState)

        override fun onConnectionChange(newState: PeerConnection.PeerConnectionState?) =
            observer.onConnectionChange(newState)

        override fun onIceConnectionReceivingChange(receiving: Boolean) = Unit

        override fun onIceGatheringChange(newState: PeerConnection.IceGatheringState?) = Unit

        override fun onIceCandidate(candidate: IceCandidate?) =
            observer.onIceCandidate(candidate)

        override fun onIceCandidatesRemoved(candidates: Array<out IceCandidate>?) = Unit

        override fun onAddStream(stream: MediaStream?) = Unit

        override fun onRemoveStream(stream: MediaStream?) = Unit

        override fun onDataChannel(dataChannel: DataChannel?) =
            observer.onDataChannel(dataChannel?.let(::StreamWebRtcDataChannel))

        override fun onRenegotiationNeeded() = Unit

        override fun onAddTrack(receiver: RtpReceiver?, mediaStreams: Array<out MediaStream>?) = Unit
    }

internal class AndroidWebRtcPeerConnection(
    private val cleanupExecutor: Executor = WebRtcCleanup.executor,
    createNative: (NativePeerConnectionObserver) -> NativePeerConnection,
) : KettuPeerConnection {
    private class Callbacks(
        val onLocalDescription: ((PeerSessionDescription) -> Unit)? = null,
        val onIceCandidate: ((PeerIceCandidate) -> Unit)? = null,
        val onDataChannel: ((PeerDataChannel) -> Unit)? = null,
        val onConnectionStateChange: ((PeerConnectionState) -> Unit)? = null,
        val onIceStateChange: ((PeerIceState) -> Unit)? = null,
    )

    private val nativeGuard = NativeDisposeGuard()
    private val callbacks = AtomicReference(Callbacks())
    private val closed = AtomicBoolean(false)
    private val currentConnState = AtomicReference(PeerConnectionState.NEW)
    private val currentIceState = AtomicReference(PeerIceState.NEW)
    private val currentLocalDesc = AtomicReference<PeerSessionDescription?>(null)
    private val pc: NativePeerConnection

    init {
        val observer = object : NativePeerConnectionObserver {
            override fun onIceConnectionChange(newState: PeerConnection.IceConnectionState?) {
                val mapped = mapIceState(newState)
                currentIceState.set(mapped)
                if (!closed.get()) {
                    callbacks.get().onIceStateChange?.invoke(mapped)
                }
            }

            override fun onStandardizedIceConnectionChange(newState: PeerConnection.IceConnectionState?) {
                val mapped = mapIceState(newState)
                currentIceState.set(mapped)
                if (!closed.get()) {
                    callbacks.get().onIceStateChange?.invoke(mapped)
                }
            }

            override fun onConnectionChange(newState: PeerConnection.PeerConnectionState?) {
                val mapped = mapConnState(newState)
                currentConnState.set(mapped)
                if (!closed.get()) {
                    callbacks.get().onConnectionStateChange?.invoke(mapped)
                }
            }

            override fun onIceCandidate(candidate: IceCandidate?) {
                if (closed.get() || candidate == null) return
                val sdp = candidate.sdp ?: return
                val mid = candidate.sdpMid ?: "0"
                callbacks.get().onIceCandidate?.invoke(PeerIceCandidate(candidate = sdp, sdpMid = mid))
            }

            override fun onDataChannel(dataChannel: NativeDataChannel?) {
                if (dataChannel == null) return
                if (closed.get()) {
                    disposeChannelAsync(dataChannel, cleanupExecutor)
                    return
                }
                val onChannel = callbacks.get().onDataChannel
                if (onChannel == null) {
                    disposeChannelAsync(dataChannel, cleanupExecutor)
                    return
                }
                val channel = AndroidWebRtcDataChannel(dataChannel, cleanupExecutor)
                if (closed.get()) {
                    channel.close()
                    return
                }
                try {
                    onChannel.invoke(channel)
                } catch (t: Throwable) {
                    channel.close()
                    throw t
                }
            }
        }

        pc = createNative(observer)
    }

    override val connectionState: PeerConnectionState
        get() = if (closed.get()) PeerConnectionState.CLOSED else currentConnState.get()

    override val iceConnectionState: PeerIceState
        get() = if (closed.get()) PeerIceState.CLOSED else currentIceState.get()

    override val localDescription: PeerSessionDescription?
        get() = currentLocalDesc.get()

    override fun setCallbacks(
        onLocalDescription: ((PeerSessionDescription) -> Unit)?,
        onIceCandidate: ((PeerIceCandidate) -> Unit)?,
        onDataChannel: ((PeerDataChannel) -> Unit)?,
        onConnectionStateChange: ((PeerConnectionState) -> Unit)?,
        onIceStateChange: ((PeerIceState) -> Unit)?,
    ) {
        if (closed.get()) {
            callbacks.set(Callbacks())
            return
        }
        val next = Callbacks(
            onLocalDescription = onLocalDescription,
            onIceCandidate = onIceCandidate,
            onDataChannel = onDataChannel,
            onConnectionStateChange = onConnectionStateChange,
            onIceStateChange = onIceStateChange,
        )
        callbacks.set(next)
        if (closed.get()) {
            callbacks.compareAndSet(next, Callbacks())
        }
    }

    override fun createDataChannel(label: String, ordered: Boolean): PeerDataChannel {
        val init = DataChannel.Init().apply {
            this.ordered = ordered
        }
        val dc = nativeGuard.withNative(
            onDisposed = { throw IllegalStateException("PeerConnection is closed") },
        ) {
            check(!closed.get()) { "PeerConnection is closed" }
            pc.createDataChannel(label, init)
                ?: throw IllegalStateException("Failed to create WebRTC DataChannel '$label'")
        }
        if (closed.get()) {
            disposeChannelAsync(dc, cleanupExecutor)
            throw IllegalStateException("PeerConnection is closed")
        }
        return AndroidWebRtcDataChannel(dc, cleanupExecutor)
    }

    override fun setLocalDescription(type: PeerSessionDescription.Kind) {
        if (closed.get()) return
        val constraints = MediaConstraints()
        val createObserver = object : SdpObserver {
            override fun onCreateSuccess(sdp: SessionDescription?) {
                if (closed.get() || sdp == null) return
                val mapped = PeerSessionDescription(type = type, sdp = sdp.description)
                val setObserver = object : SdpObserver {
                    override fun onCreateSuccess(p0: SessionDescription?) = Unit
                    override fun onCreateFailure(p0: String?) = Unit
                    override fun onSetSuccess() {
                        if (closed.get()) return
                        currentLocalDesc.set(mapped)
                        if (!closed.get()) {
                            callbacks.get().onLocalDescription?.invoke(mapped)
                        }
                    }

                    override fun onSetFailure(error: String?) {
                        notifyFailure()
                    }
                }
                val failed = nativeGuard.withNative(onDisposed = { false }) {
                    if (closed.get()) {
                        false
                    } else {
                        runCatching { pc.setLocalDescription(setObserver, sdp) }.isFailure
                    }
                }
                if (failed) {
                    notifyFailure()
                }
            }

            override fun onCreateFailure(error: String?) {
                notifyFailure()
            }

            override fun onSetSuccess() = Unit
            override fun onSetFailure(error: String?) = Unit
        }

        nativeGuard.withNative(onDisposed = {}) {
            if (closed.get()) return@withNative
            when (type) {
                PeerSessionDescription.Kind.OFFER -> pc.createOffer(createObserver, constraints)
                PeerSessionDescription.Kind.ANSWER -> pc.createAnswer(createObserver, constraints)
            }
        }
    }

    override fun setRemoteDescription(description: PeerSessionDescription) {
        if (closed.get()) return
        val sdpType = when (description.type) {
            PeerSessionDescription.Kind.OFFER -> SessionDescription.Type.OFFER
            PeerSessionDescription.Kind.ANSWER -> SessionDescription.Type.ANSWER
        }
        val sdp = SessionDescription(sdpType, description.sdp)
        val observer = object : SdpObserver {
            override fun onCreateSuccess(p0: SessionDescription?) = Unit
            override fun onCreateFailure(p0: String?) = Unit
            override fun onSetSuccess() = Unit
            override fun onSetFailure(error: String?) {
                notifyFailure()
            }
        }
        nativeGuard.withNative(onDisposed = {}) {
            if (closed.get()) return@withNative
            pc.setRemoteDescription(observer, sdp)
        }
    }

    override fun addIceCandidate(candidate: PeerIceCandidate) {
        if (closed.get()) return
        val mid = candidate.sdpMid.ifEmpty { "0" }
        val mLineIndex = mid.toIntOrNull() ?: 0
        val iceCandidate = IceCandidate(mid, mLineIndex, candidate.candidate)
        nativeGuard.withNative(onDisposed = {}) {
            if (closed.get()) return@withNative
            pc.addIceCandidate(iceCandidate)
        }
    }

    override fun close() {
        if (!closed.compareAndSet(false, true)) return
        callbacks.set(Callbacks())
        currentConnState.set(PeerConnectionState.CLOSED)
        currentIceState.set(PeerIceState.CLOSED)
        cleanupExecutor.execute {
            if (!nativeGuard.beginDispose()) return@execute
            runCatching { pc.close() }
            runCatching { pc.dispose() }
        }
    }

    private fun notifyFailure() {
        if (closed.get()) return
        currentConnState.set(PeerConnectionState.FAILED)
        if (!closed.get()) {
            callbacks.get().onConnectionStateChange?.invoke(PeerConnectionState.FAILED)
        }
    }
}

internal class AndroidWebRtcDataChannel(
    private val dc: NativeDataChannel,
    private val cleanupExecutor: Executor = WebRtcCleanup.executor,
) : PeerDataChannel {
    private class Callbacks(
        val onOpen: (() -> Unit)? = null,
        val onMessage: ((ByteArray) -> Unit)? = null,
        val onClose: (() -> Unit)? = null,
        val onError: ((String) -> Unit)? = null,
        val onBufferedAmountLow: (() -> Unit)? = null,
    )

    private val nativeGuard = NativeDisposeGuard()
    private val callbacks = AtomicReference(Callbacks())
    private val lowWaterBytes = AtomicInteger(P2PConstants.DRAIN_LOW_WATER_BYTES)
    private val openNotified = AtomicBoolean(false)
    private val closeNotified = AtomicBoolean(false)
    private val closed = AtomicBoolean(false)
    private val cachedLabel: String = runCatching { dc.label() }.getOrDefault("")

    init {
        dc.registerObserver(
            object : DataChannel.Observer {
                override fun onBufferedAmountChange(previousAmount: Long) {
                    if (closed.get()) return
                    val current = nativeGuard.withNative(onDisposed = { null }) {
                        if (closed.get()) null else runCatching { dc.bufferedAmount() }.getOrDefault(0L)
                    } ?: return
                    if (!closed.get() && current <= lowWaterBytes.get().toLong()) {
                        callbacks.get().onBufferedAmountLow?.invoke()
                    }
                }

                override fun onStateChange() {
                    if (closed.get()) return
                    val state = nativeGuard.withNative(onDisposed = { null }) {
                        if (closed.get()) null else runCatching { dc.state() }.getOrNull() ?: DataChannel.State.CLOSED
                    } ?: return
                    if (closed.get()) return
                    when (state) {
                        DataChannel.State.OPEN -> {
                            val cb = callbacks.get().onOpen ?: return
                            if (openNotified.compareAndSet(false, true)) {
                                cb.invoke()
                            }
                        }
                        DataChannel.State.CLOSED -> {
                            val cb = callbacks.get().onClose ?: return
                            if (closeNotified.compareAndSet(false, true)) {
                                cb.invoke()
                            }
                        }
                        DataChannel.State.CONNECTING, DataChannel.State.CLOSING -> Unit
                    }
                }

                override fun onMessage(buffer: DataChannel.Buffer?) {
                    if (closed.get() || buffer == null) return
                    val data = buffer.data ?: return
                    val bytes = ByteArray(data.remaining())
                    data.get(bytes)
                    if (!closed.get()) {
                        callbacks.get().onMessage?.invoke(bytes)
                    }
                }
            },
        )
    }

    override val label: String
        get() = cachedLabel

    override val isOpen: Boolean
        get() = !closed.get() && nativeGuard.withNative(onDisposed = { false }) {
            !closed.get() && runCatching { dc.state() == DataChannel.State.OPEN }.getOrDefault(false)
        }

    override val isClosed: Boolean
        get() = closed.get() || nativeGuard.withNative(onDisposed = { true }) {
            closed.get() || runCatching {
                val st = dc.state()
                st == DataChannel.State.CLOSING || st == DataChannel.State.CLOSED
            }.getOrDefault(true)
        }

    override val bufferedAmount: Int
        get() = if (closed.get()) {
            0
        } else {
            nativeGuard.withNative(onDisposed = { 0 }) {
                if (closed.get()) {
                    0
                } else {
                    runCatching { dc.bufferedAmount().coerceIn(0L, Int.MAX_VALUE.toLong()).toInt() }.getOrDefault(0)
                }
            }
        }

    override fun setBufferedAmountLowThreshold(bytes: Int) {
        lowWaterBytes.set(bytes.coerceAtLeast(0))
    }

    override fun setCallbacks(
        onOpen: (() -> Unit)?,
        onMessage: ((ByteArray) -> Unit)?,
        onClose: (() -> Unit)?,
        onError: ((String) -> Unit)?,
        onBufferedAmountLow: (() -> Unit)?,
    ) {
        if (closed.get()) {
            callbacks.set(Callbacks())
            return
        }
        val next = Callbacks(
            onOpen = onOpen,
            onMessage = onMessage,
            onClose = onClose,
            onError = onError,
            onBufferedAmountLow = onBufferedAmountLow,
        )
        callbacks.set(next)
        if (closed.get()) {
            callbacks.compareAndSet(next, Callbacks())
            return
        }
        // If the channel opened before callbacks were attached, replay onOpen immediately.
        if (onOpen != null && callbacks.get() === next && !closed.get() && isOpen &&
            openNotified.compareAndSet(false, true)
        ) {
            onOpen.invoke()
        }
        // If the channel already closed/closing before callbacks were attached, replay onClose.
        if (onClose != null && callbacks.get() === next && !closed.get() && isClosed &&
            closeNotified.compareAndSet(false, true)
        ) {
            onClose.invoke()
        }
    }

    override fun send(data: ByteArray) {
        if (closed.get()) throw IllegalStateException("DataChannel is closed")
        val ok = nativeGuard.withNative(
            onDisposed = { throw IllegalStateException("DataChannel is closed") },
        ) {
            if (closed.get()) throw IllegalStateException("DataChannel is closed")
            dc.send(DataChannel.Buffer(ByteBuffer.wrap(data), true))
        }
        if (!ok) {
            throw IllegalStateException("WebRTC DataChannel.send returned false")
        }
    }

    override fun close() {
        if (!closed.compareAndSet(false, true)) return
        callbacks.set(Callbacks())
        cleanupExecutor.execute {
            if (!nativeGuard.beginDispose()) return@execute
            runCatching { dc.unregisterObserver() }
            runCatching { dc.close() }
            runCatching { dc.dispose() }
        }
    }
}

private fun disposeChannelAsync(
    dc: NativeDataChannel,
    cleanupExecutor: Executor = WebRtcCleanup.executor,
) {
    cleanupExecutor.execute {
        runCatching { dc.unregisterObserver() }
        runCatching { dc.close() }
        runCatching { dc.dispose() }
    }
}

internal object WebRtcCleanup {
    val executor: ExecutorService = Executors.newSingleThreadExecutor { runnable ->
        Thread(runnable, "kettu-webrtc-cleanup").apply { isDaemon = true }
    }
}

private fun mapConnState(state: PeerConnection.PeerConnectionState?): PeerConnectionState = when (state) {
    PeerConnection.PeerConnectionState.NEW -> PeerConnectionState.NEW
    PeerConnection.PeerConnectionState.CONNECTING -> PeerConnectionState.CONNECTING
    PeerConnection.PeerConnectionState.CONNECTED -> PeerConnectionState.CONNECTED
    PeerConnection.PeerConnectionState.DISCONNECTED -> PeerConnectionState.DISCONNECTED
    PeerConnection.PeerConnectionState.FAILED -> PeerConnectionState.FAILED
    PeerConnection.PeerConnectionState.CLOSED, null -> PeerConnectionState.CLOSED
}

private fun mapIceState(state: PeerConnection.IceConnectionState?): PeerIceState = when (state) {
    PeerConnection.IceConnectionState.NEW -> PeerIceState.NEW
    PeerConnection.IceConnectionState.CHECKING -> PeerIceState.CHECKING
    PeerConnection.IceConnectionState.CONNECTED -> PeerIceState.CONNECTED
    PeerConnection.IceConnectionState.COMPLETED -> PeerIceState.COMPLETED
    PeerConnection.IceConnectionState.FAILED -> PeerIceState.FAILED
    PeerConnection.IceConnectionState.DISCONNECTED -> PeerIceState.DISCONNECTED
    PeerConnection.IceConnectionState.CLOSED, null -> PeerIceState.CLOSED
}
