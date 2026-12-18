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
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicInteger
import java.util.concurrent.atomic.AtomicReference
import sh.kettu.kit.remote.PeerConnection as KettuPeerConnection

/**
 * Android WebRTC ICE/DTLS/SCTP DataChannel backend implementing [P2PPeerSystem] via
 * `io.getstream:stream-webrtc-android`.
 *
 * Guarantees:
 * - Strictly STUN-only (`P2PValidation.selectStunServers`); TURN is never configured.
 * - Lazy one-time `PeerConnectionFactory` initialization so app startup pays zero WebRTC cost.
 * - Native `dispose()` calls are always dispatched onto a dedicated cleanup executor so tearing
 *   down from inside WebRTC signaling-thread observer callbacks never deadlocks.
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
        return AndroidWebRtcPeerConnection(factory, config)
    }

    private companion object {
        private val initLock = Any()

        @Volatile
        private var factory: PeerConnectionFactory? = null

        private val cleanupExecutor = Executors.newSingleThreadExecutor { runnable ->
            Thread(runnable, "tutti-webrtc-cleanup").apply { isDaemon = true }
        }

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

    private class AndroidWebRtcPeerConnection(
        factory: PeerConnectionFactory,
        config: PeerConnection.RTCConfiguration,
    ) : KettuPeerConnection {
        private class Callbacks(
            val onLocalDescription: ((PeerSessionDescription) -> Unit)? = null,
            val onIceCandidate: ((PeerIceCandidate) -> Unit)? = null,
            val onDataChannel: ((PeerDataChannel) -> Unit)? = null,
            val onConnectionStateChange: ((PeerConnectionState) -> Unit)? = null,
            val onIceStateChange: ((PeerIceState) -> Unit)? = null,
        )

        private val callbacks = AtomicReference(Callbacks())
        private val closed = AtomicBoolean(false)
        private val currentConnState = AtomicReference(PeerConnectionState.NEW)
        private val currentIceState = AtomicReference(PeerIceState.NEW)
        private val currentLocalDesc = AtomicReference<PeerSessionDescription?>(null)
        private val pc: PeerConnection

        init {
            val observer = object : PeerConnection.Observer {
                override fun onSignalingChange(newState: PeerConnection.SignalingState?) = Unit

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

                override fun onIceConnectionReceivingChange(receiving: Boolean) = Unit

                override fun onIceGatheringChange(newState: PeerConnection.IceGatheringState?) = Unit

                override fun onIceCandidate(candidate: IceCandidate?) {
                    if (closed.get() || candidate == null) return
                    val sdp = candidate.sdp ?: return
                    val mid = candidate.sdpMid ?: "0"
                    callbacks.get().onIceCandidate?.invoke(PeerIceCandidate(candidate = sdp, sdpMid = mid))
                }

                override fun onIceCandidatesRemoved(candidates: Array<out IceCandidate>?) = Unit

                override fun onAddStream(stream: MediaStream?) = Unit

                override fun onRemoveStream(stream: MediaStream?) = Unit

                override fun onDataChannel(dataChannel: DataChannel?) {
                    if (closed.get() || dataChannel == null) {
                        dataChannel?.let { disposeChannelAsync(it) }
                        return
                    }
                    callbacks.get().onDataChannel?.invoke(AndroidWebRtcDataChannel(dataChannel))
                }

                override fun onRenegotiationNeeded() = Unit

                override fun onAddTrack(receiver: RtpReceiver?, mediaStreams: Array<out MediaStream>?) = Unit
            }

            pc = factory.createPeerConnection(config, observer)
                ?: throw IllegalStateException("Failed to create WebRTC PeerConnection")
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
            callbacks.set(
                Callbacks(
                    onLocalDescription = onLocalDescription,
                    onIceCandidate = onIceCandidate,
                    onDataChannel = onDataChannel,
                    onConnectionStateChange = onConnectionStateChange,
                    onIceStateChange = onIceStateChange,
                ),
            )
        }

        override fun createDataChannel(label: String, ordered: Boolean): PeerDataChannel {
            check(!closed.get()) { "PeerConnection is closed" }
            val init = DataChannel.Init().apply {
                this.ordered = ordered
            }
            val dc = pc.createDataChannel(label, init)
                ?: throw IllegalStateException("Failed to create WebRTC DataChannel '$label'")
            return AndroidWebRtcDataChannel(dc)
        }

        override fun setLocalDescription(type: PeerSessionDescription.Kind) {
            if (closed.get()) return
            val constraints = MediaConstraints()
            val createObserver = object : SdpObserver {
                override fun onCreateSuccess(sdp: SessionDescription?) {
                    if (closed.get() || sdp == null) return
                    val mapped = PeerSessionDescription(type = type, sdp = sdp.description)
                    pc.setLocalDescription(
                        object : SdpObserver {
                            override fun onCreateSuccess(p0: SessionDescription?) = Unit
                            override fun onCreateFailure(p0: String?) = Unit
                            override fun onSetSuccess() {
                                currentLocalDesc.set(mapped)
                                if (!closed.get()) {
                                    callbacks.get().onLocalDescription?.invoke(mapped)
                                }
                            }

                            override fun onSetFailure(error: String?) {
                                currentConnState.set(PeerConnectionState.FAILED)
                                if (!closed.get()) {
                                    callbacks.get().onConnectionStateChange?.invoke(PeerConnectionState.FAILED)
                                }
                            }
                        },
                        sdp,
                    )
                }

                override fun onCreateFailure(error: String?) {
                    currentConnState.set(PeerConnectionState.FAILED)
                    if (!closed.get()) {
                        callbacks.get().onConnectionStateChange?.invoke(PeerConnectionState.FAILED)
                    }
                }

                override fun onSetSuccess() = Unit
                override fun onSetFailure(error: String?) = Unit
            }

            when (type) {
                PeerSessionDescription.Kind.OFFER -> pc.createOffer(createObserver, constraints)
                PeerSessionDescription.Kind.ANSWER -> pc.createAnswer(createObserver, constraints)
            }
        }

        override fun setRemoteDescription(description: PeerSessionDescription) {
            if (closed.get()) return
            val sdpType = when (description.type) {
                PeerSessionDescription.Kind.OFFER -> SessionDescription.Type.OFFER
                PeerSessionDescription.Kind.ANSWER -> SessionDescription.Type.ANSWER
            }
            pc.setRemoteDescription(
                object : SdpObserver {
                    override fun onCreateSuccess(p0: SessionDescription?) = Unit
                    override fun onCreateFailure(p0: String?) = Unit
                    override fun onSetSuccess() = Unit
                    override fun onSetFailure(error: String?) {
                        currentConnState.set(PeerConnectionState.FAILED)
                        if (!closed.get()) {
                            callbacks.get().onConnectionStateChange?.invoke(PeerConnectionState.FAILED)
                        }
                    }
                },
                SessionDescription(sdpType, description.sdp),
            )
        }

        override fun addIceCandidate(candidate: PeerIceCandidate) {
            if (closed.get()) return
            val mid = candidate.sdpMid.ifEmpty { "0" }
            val mLineIndex = mid.toIntOrNull() ?: 0
            pc.addIceCandidate(IceCandidate(mid, mLineIndex, candidate.candidate))
        }

        override fun close() {
            if (!closed.compareAndSet(false, true)) return
            callbacks.set(Callbacks())
            currentConnState.set(PeerConnectionState.CLOSED)
            currentIceState.set(PeerIceState.CLOSED)
            cleanupExecutor.execute {
                runCatching { pc.close() }
                runCatching { pc.dispose() }
            }
        }
    }

    private class AndroidWebRtcDataChannel(
        private val dc: DataChannel,
    ) : PeerDataChannel {
        private class Callbacks(
            val onOpen: (() -> Unit)? = null,
            val onMessage: ((ByteArray) -> Unit)? = null,
            val onClose: (() -> Unit)? = null,
            val onError: ((String) -> Unit)? = null,
            val onBufferedAmountLow: (() -> Unit)? = null,
        )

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
                        val current = runCatching { dc.bufferedAmount() }.getOrDefault(0L)
                        if (current <= lowWaterBytes.get().toLong()) {
                            callbacks.get().onBufferedAmountLow?.invoke()
                        }
                    }

                    override fun onStateChange() {
                        if (closed.get()) return
                        val state = runCatching { dc.state() }.getOrNull() ?: DataChannel.State.CLOSED
                        when (state) {
                            DataChannel.State.OPEN -> {
                                if (openNotified.compareAndSet(false, true)) {
                                    callbacks.get().onOpen?.invoke()
                                }
                            }
                            DataChannel.State.CLOSED -> {
                                if (closeNotified.compareAndSet(false, true)) {
                                    callbacks.get().onClose?.invoke()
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
                        callbacks.get().onMessage?.invoke(bytes)
                    }
                },
            )
        }

        override val label: String
            get() = cachedLabel

        override val isOpen: Boolean
            get() = !closed.get() && runCatching { dc.state() == DataChannel.State.OPEN }.getOrDefault(false)

        override val isClosed: Boolean
            get() = closed.get() || runCatching {
                val st = dc.state()
                st == DataChannel.State.CLOSING || st == DataChannel.State.CLOSED
            }.getOrDefault(true)

        override val bufferedAmount: Int
            get() = if (closed.get()) {
                0
            } else {
                runCatching { dc.bufferedAmount().coerceIn(0L, Int.MAX_VALUE.toLong()).toInt() }.getOrDefault(0)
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
            callbacks.set(
                Callbacks(
                    onOpen = onOpen,
                    onMessage = onMessage,
                    onClose = onClose,
                    onError = onError,
                    onBufferedAmountLow = onBufferedAmountLow,
                ),
            )
            // If the channel opened before callbacks were attached, notify onOpen immediately.
            if (onOpen != null && !closed.get() && isOpen && openNotified.compareAndSet(false, true)) {
                onOpen.invoke()
            }
        }

        override fun send(data: ByteArray) {
            if (closed.get()) throw IllegalStateException("DataChannel is closed")
            val ok = dc.send(DataChannel.Buffer(ByteBuffer.wrap(data), true))
            if (!ok) {
                throw IllegalStateException("WebRTC DataChannel.send returned false")
            }
        }

        override fun close() {
            if (!closed.compareAndSet(false, true)) return
            callbacks.set(Callbacks())
            disposeChannelAsync(dc)
        }
    }
}

private fun disposeChannelAsync(dc: DataChannel) {
    val exec = runCatching { WebRtcCleanup.executor }.getOrNull()
    if (exec != null) {
        exec.execute {
            runCatching { dc.unregisterObserver() }
            runCatching { dc.close() }
            runCatching { dc.dispose() }
        }
    } else {
        runCatching { dc.unregisterObserver() }
        runCatching { dc.close() }
        runCatching { dc.dispose() }
    }
}

private object WebRtcCleanup {
    val executor = Executors.newSingleThreadExecutor { runnable ->
        Thread(runnable, "kettu-webrtc-dc-cleanup").apply { isDaemon = true }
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
