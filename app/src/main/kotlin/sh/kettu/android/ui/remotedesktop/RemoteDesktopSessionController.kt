package cn.sparkon.tutti.ui.remotedesktop

import android.graphics.Bitmap
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.view.Surface
import androidx.compose.runtime.Immutable
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.Job
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.channels.ReceiveChannel
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import cn.sparkon.tutti.app.HostModel
import cn.sparkon.tutti.app.KettuStrings
import sh.kettu.kit.core.HostRpcException
import sh.kettu.kit.model.RemoteDesktopAckCoalescer
import sh.kettu.kit.model.RemoteDesktopAgentOperator
import sh.kettu.kit.model.RemoteDesktopBinaryConstants
import sh.kettu.kit.model.RemoteDesktopBinaryInbound
import sh.kettu.kit.model.RemoteDesktopBinaryOpenParams
import sh.kettu.kit.model.RemoteDesktopBinarySession
import sh.kettu.kit.model.RemoteDesktopClipboardShare
import sh.kettu.kit.model.RemoteDesktopCodec
import sh.kettu.kit.model.RemoteDesktopControllerInfo
import sh.kettu.kit.model.RemoteDesktopCursorState
import sh.kettu.kit.model.RemoteDesktopDisplay
import sh.kettu.kit.model.RemoteDesktopEvent
import sh.kettu.kit.model.RemoteDesktopFrameKind
import sh.kettu.kit.model.RemoteDesktopHostToViewerControl
import sh.kettu.kit.model.RemoteDesktopInputCoalescer
import sh.kettu.kit.model.RemoteDesktopInputEvent
import sh.kettu.kit.model.RemoteDesktopMode
import sh.kettu.kit.model.RemoteDesktopNoticeEffect
import sh.kettu.kit.model.RemoteDesktopOpenEventBuffer
import sh.kettu.kit.model.RemoteDesktopPhoneClipboard
import sh.kettu.kit.model.RemoteDesktopQuality
import sh.kettu.kit.model.RemoteDesktopReceiveAckScheduler
import sh.kettu.kit.model.RemoteDesktopRouteKind
import sh.kettu.kit.model.RemoteDesktopSessionStats
import sh.kettu.kit.model.RemoteDesktopVideoPacket
import sh.kettu.kit.model.RemoteDesktopViewerToHostControl
import sh.kettu.kit.model.UNKNOWN_REMOTE_DESKTOP_NOTICE_MS
import sh.kettu.kit.model.remoteDesktopNoticeEffect
import sh.kettu.kit.model.remoteDesktopNoticeEndsWithPicture
import sh.kettu.kit.remote.ClientDataLane
import sh.kettu.kit.remote.HostReach
import sh.kettu.kit.remote.P2pFailureReason
import sh.kettu.kit.remote.RemoteChannel

/**
 * UI snapshot of a live or connecting Remote Desktop session, covering binary Data Lane streams,
 * WebRTC P2P negotiation/reconnection, official-relay hard-ban diagnostics, local cursor state,
 * and rolling + host-reported stream diagnostics.
 */
@Immutable
internal data class RemoteDesktopSessionUiState(
    val phase: Phase = Phase.Connecting,
    val viewerId: String? = null,
    val mode: RemoteDesktopMode = RemoteDesktopMode.CONTROL,
    val displays: List<RemoteDesktopDisplay> = emptyList(),
    val activeDisplayIndex: Int = 0,
    val quality: RemoteDesktopQuality = RemoteDesktopQuality.AUTO,
    val activeCodec: RemoteDesktopCodec = RemoteDesktopCodec.H264,
    val usingJpegFallback: Boolean = false,
    val videoWidth: Int = 1920,
    val videoHeight: Int = 1080,
    val hasRenderedVideo: Boolean = false,
    val fallbackBitmap: Bitmap? = null,
    val activeController: RemoteDesktopControllerInfo? = null,
    val agentOperator: RemoteDesktopAgentOperator? = null,
    val noticeCode: String? = null,
    val noticeMessage: String? = null,
    val cursorShape: String = "arrow",
    val cursorVisible: Boolean = true,
    val cursorIncluded: Boolean = true,
    val localCursorPreferred: Boolean = true,
    val routeKind: RemoteDesktopRouteKind? = null,
    val isBinaryDataLane: Boolean = false,
    val hardwareEncoded: Boolean = false,
    val e2eRttMs: Double? = null,
    val decodeMs: Double? = null,
    val localFps: Double? = null,
    val localBitrateBps: Double? = null,
    val localIdrPerMin: Int = 0,
    val localDroppedFrames: Int = 0,
    val sessionStats: RemoteDesktopSessionStats? = null,
    val takingOver: Boolean = false,
    val sharesClipboard: Boolean = false,
) {
    sealed interface Phase {
        data object Connecting : Phase
        data object ConnectingP2p : Phase
        data object ReconnectingP2p : Phase
        data object Live : Phase
        data object Paused : Phase
        data class Restricted(
            val p2pReason: P2pFailureReason? = null,
            val retryAfterMs: Int? = null,
            val message: String = "",
        ) : Phase
        data class Closed(val reason: String) : Phase
        data class Failed(val message: String) : Phase

        fun isActiveOrConnecting(): Boolean = when (this) {
            is Connecting,
            is ConnectingP2p,
            is ReconnectingP2p,
            is Live,
            is Paused,
            -> true
            is Restricted,
            is Closed,
            is Failed,
            -> false
        }
    }

    /** With a picture on screen, which ends a notice whose own end may never come. */
    fun withPicture(jpeg: Bitmap? = null): RemoteDesktopSessionUiState {
        val ends = remoteDesktopNoticeEndsWithPicture(noticeCode)
        if (hasRenderedVideo && fallbackBitmap === jpeg && !ends) return this
        return copy(
            hasRenderedVideo = true,
            fallbackBitmap = jpeg,
            noticeCode = noticeCode.takeUnless { ends },
            noticeMessage = noticeMessage.takeUnless { ends },
        )
    }

    /** With what the computer says now, or without what it says is over. */
    fun withNotice(code: String, effect: RemoteDesktopNoticeEffect, hostName: String): RemoteDesktopSessionUiState =
        when (effect) {
            RemoteDesktopNoticeEffect.SHOW, RemoteDesktopNoticeEffect.SHOW_BRIEFLY ->
                copy(noticeCode = code, noticeMessage = localizedNoticeMessage(code, hostName))
            RemoteDesktopNoticeEffect.CLEAR -> copy(noticeCode = null, noticeMessage = null)
            RemoteDesktopNoticeEffect.KEEP -> this
        }

    val displayRttMs: Double?
        get() = e2eRttMs ?: sessionStats?.rttMs?.takeIf { it.isFinite() && it > 0.0 }

    val displayFps: Double?
        get() = sessionStats?.fps?.takeIf { it.isFinite() && it > 0.0 }
            ?: localFps?.takeIf { it.isFinite() && it > 0.0 }

    val displayBitrateBps: Double?
        get() = sessionStats?.bitrateBps?.takeIf { it.isFinite() && it > 0.0 }
            ?: localBitrateBps?.takeIf { it.isFinite() && it > 0.0 }

    val displayEstimatedBandwidthBps: Double?
        get() = sessionStats?.estimatedBandwidthBps?.takeIf { it.isFinite() && it > 0.0 }

    val displayDecodeMs: Double?
        get() = decodeMs ?: sessionStats?.decodeMs?.takeIf { it.isFinite() && it > 0.0 }

    val displayEncodeMs: Double?
        get() = sessionStats?.timing?.encodeMs?.takeIf { it.isFinite() && it > 0.0 }

    val displayHardwareEncoded: Boolean
        get() = sessionStats?.hardware ?: hardwareEncoded

    val displayIdrPerMin: Int
        get() = sessionStats?.keyframesLastMinute?.takeIf { it > 0 } ?: localIdrPerMin

    val displayDroppedFrames: Int
        get() = sessionStats?.droppedFrames ?: localDroppedFrames

    val isActiveSession: Boolean
        get() = viewerId != null && (phase is Phase.Live || phase is Phase.Paused)

    fun shouldRenderLocalCursor(touchMode: RemoteDesktopTouchMode): Boolean =
        hasRenderedVideo &&
            phase is Phase.Live &&
            (touchMode == RemoteDesktopTouchMode.TRACKPAD || !cursorIncluded)
}

/** Minimal binary viewer session boundary so [RemoteDesktopSessionController] can be unit-tested on JVM. */
internal interface RemoteDesktopBinarySessionHandle {
    val viewerId: String
    val events: ReceiveChannel<RemoteDesktopBinaryInbound>
    val isClosed: Boolean
    fun send(message: RemoteDesktopViewerToHostControl)
    fun close()
}

private class RealRemoteDesktopBinarySessionHandle(
    private val delegate: RemoteDesktopBinarySession,
) : RemoteDesktopBinarySessionHandle {
    override val viewerId: String get() = delegate.viewerId
    override val events: ReceiveChannel<RemoteDesktopBinaryInbound> get() = delegate.events
    override val isClosed: Boolean get() = delegate.isClosed
    override fun send(message: RemoteDesktopViewerToHostControl) = delegate.send(message)
    override fun close() = delegate.close()
}

/** Minimal remote transport boundary used by [RemoteDesktopSessionController] for Data Lane & P2P hooks. */
internal interface RemoteDesktopRemoteTransport {
    val reachState: Flow<HostReach?>
    fun isOnBlockedRdRelay(): Boolean
    fun closeP2pConnections()
    fun openBinarySession(params: RemoteDesktopBinaryOpenParams): RemoteDesktopBinarySessionHandle
}

private class RealRemoteDesktopRemoteTransport(
    private val remote: RemoteChannel,
) : RemoteDesktopRemoteTransport {
    override val reachState: Flow<HostReach?> get() = remote.reachState
    override fun isOnBlockedRdRelay(): Boolean = remote.isOnBlockedRdRelay()
    override fun closeP2pConnections() = remote.closeP2pConnections()
    override fun openBinarySession(params: RemoteDesktopBinaryOpenParams): RemoteDesktopBinarySessionHandle =
        RealRemoteDesktopBinarySessionHandle(RemoteDesktopBinarySession.open(via = remote, params = params))
}

/**
 * Owns the Remote Desktop binary Data Lane (`rd/control` + `rd/video`), non-official-only legacy
 * RPC fallback, immediate monotonic receive-ack backpressure, frame-coalesced fire-and-forget
 * input, E2E RTT pinging, P2P auto-reconnection, lifecycle pause/resume, and MediaCodec decoder.
 */
internal class RemoteDesktopSessionController(
    private val host: HostModel,
    private val scope: CoroutineScope,
    private val onRemoteCursorUpdate: (RemoteDesktopCursorState) -> Unit,
    private val onToast: (String) -> Unit,
    phoneClipboard: RemoteDesktopPhoneClipboard? = null,
    private val remoteTransport: RemoteDesktopRemoteTransport? = host.remote?.let(::RealRemoteDesktopRemoteTransport),
    mainExecutor: ((() -> Unit) -> Unit)? = null,
    private val elapsedRealtimeMs: () -> Long = { SystemClock.elapsedRealtime() },
    private val elapsedRealtimeNanos: () -> Long = { SystemClock.elapsedRealtimeNanos() },
    decoderExecutor: DecoderExecutor? = null,
) {
    private val postToMain: (() -> Unit) -> Unit = mainExecutor ?: run {
        val handler = Handler(Looper.getMainLooper())
        val runner: (() -> Unit) -> Unit = { block -> handler.post(block) }
        runner
    }
    private val _uiState = MutableStateFlow(RemoteDesktopSessionUiState())
    val uiState: StateFlow<RemoteDesktopSessionUiState> = _uiState.asStateFlow()

    private var preferredCodec: RemoteDesktopCodec = RemoteDesktopCodec.H264
    private var generation: Int = 0
    private var pausedByLifecycle: Boolean = false
    private var wasActiveOrConnectingBeforePause: Boolean = false
    private var wasP2pBeforePause: Boolean = false
    private var needsReconnectOnResume: Boolean = false
    private var wasP2p: Boolean = false
    private var stopped: Boolean = false

    private var binarySession: RemoteDesktopBinarySessionHandle? = null
    private var usingLegacyRpc: Boolean = false
    private var sessionJob: Job? = null
    private var reachGuardJob: Job? = null
    private var pingJob: Job? = null
    private var watchdogJob: Job? = null
    private var ackDrainJob: Job? = null
    private var inputFlushJob: Job? = null
    private var p2pReconnectJob: Job? = null
    private var briefNoticeJob: Job? = null
    private var p2pReconnectAttempt: Int = 0
    private var nextPingId: Int = 1

    private val ackScheduler = RemoteDesktopReceiveAckScheduler()
    private val legacyAckCoalescer = RemoteDesktopAckCoalescer()
    private val inputCoalescer = RemoteDesktopInputCoalescer()
    private val clipboard = phoneClipboard?.let { phone ->
        RemoteDesktopClipboardShare(
            phone = phone,
            send = { binarySession?.send(RemoteDesktopViewerToHostControl.Clipboard(it)) },
            input = ::sendInput,
            say = { notice ->
                onToast(
                    when (notice) {
                        RemoteDesktopClipboardShare.Notice.TOO_LONG -> longClipboardText()
                        RemoteDesktopClipboardShare.Notice.NOT_TAKEN ->
                            KettuStrings.t("The text you copied there is too long for this phone’s clipboard.")
                    },
                )
            },
        )
    }

    private var lastKeyframeReqAtMs: Long = 0L
    private var lastVideoSeq: UInt? = null
    private val recentFrameTimesMs = ArrayDeque<Long>()
    private val recentByteSamples = ArrayDeque<Pair<Long, Int>>()
    private val recentIdrTimesMs = ArrayDeque<Long>()
    private var localDroppedFrames: Int = 0

    val decoder: RemoteDesktopVideoDecoder = createDecoder(decoderExecutor)

    private fun createDecoder(decoderExecutor: DecoderExecutor?): RemoteDesktopVideoDecoder {
        val onVideoSizeChanged: (Int, Int) -> Unit = { w, h ->
            postToMain {
                if (stopped) return@postToMain
                _uiState.update { it.copy(videoWidth = w, videoHeight = h) }
            }
        }
        val onHardwareFrameRendered: () -> Unit = {
            postToMain {
                if (stopped) return@postToMain
                _uiState.update { it.withPicture() }
            }
        }
        val onJpegFrameDecoded: (Bitmap, Int, Int) -> Unit = { bitmap, w, h ->
            postToMain {
                if (stopped) return@postToMain
                _uiState.update {
                    it.withPicture(bitmap).copy(videoWidth = w, videoHeight = h)
                }
            }
        }
        val onHardwareDecoderUnavailable: () -> Unit = {
            postToMain {
                if (stopped) return@postToMain
                if (preferredCodec == RemoteDesktopCodec.H264 && _uiState.value.viewerId != null) {
                    preferredCodec = RemoteDesktopCodec.JPEG
                    _uiState.update { it.copy(usingJpegFallback = true) }
                    reconnect(bypassBackoff = true)
                }
            }
        }
        val onKeyframeNeeded: () -> Unit = {
            postToMain {
                if (!stopped) requestFreshKeyframe()
            }
        }
        return if (decoderExecutor != null) {
            RemoteDesktopVideoDecoder(
                onVideoSizeChanged = onVideoSizeChanged,
                onHardwareFrameRendered = onHardwareFrameRendered,
                onJpegFrameDecoded = onJpegFrameDecoded,
                onHardwareDecoderUnavailable = onHardwareDecoderUnavailable,
                onKeyframeNeeded = onKeyframeNeeded,
                executor = decoderExecutor,
            )
        } else {
            RemoteDesktopVideoDecoder(
                onVideoSizeChanged = onVideoSizeChanged,
                onHardwareFrameRendered = onHardwareFrameRendered,
                onJpegFrameDecoded = onJpegFrameDecoded,
                onHardwareDecoderUnavailable = onHardwareDecoderUnavailable,
                onKeyframeNeeded = onKeyframeNeeded,
            )
        }
    }

    fun start() {
        if (stopped) return
        if (sessionJob == null && binarySession == null && !usingLegacyRpc) {
            openSession(bypassBackoff = false)
        }
    }

    fun attachSurface(surface: Surface, width: Int, height: Int) {
        decoder.attachSurface(surface, width, height)
    }

    fun detachSurfaceBlocking() {
        decoder.detachSurfaceBlocking()
    }

    fun reconnect(bypassBackoff: Boolean = true) {
        if (stopped) return
        p2pReconnectAttempt = 0
        wasP2p = false
        openSession(bypassBackoff = bypassBackoff)
    }

    /** Lifecycle transition (`ON_STOP` / `ON_START`). Closes P2P cleanly in background and reconnects on foreground. */
    fun setLifecyclePaused(paused: Boolean) {
        if (stopped || pausedByLifecycle == paused) return
        pausedByLifecycle = paused
        if (paused) {
            val currentState = _uiState.value
            val currentPhase = currentState.phase
            val isActiveOrConnecting = generation > 0 && currentPhase.isActiveOrConnecting()
            wasActiveOrConnectingBeforePause = isActiveOrConnecting
            needsReconnectOnResume = false
            val route = currentState.routeKind
            wasP2pBeforePause = isActiveOrConnecting && route == RemoteDesktopRouteKind.P2P

            val hadPendingP2pReconnect = p2pReconnectJob?.isActive == true
            p2pReconnectJob?.cancel()
            p2pReconnectJob = null
            if (hadPendingP2pReconnect) {
                needsReconnectOnResume = true
            }

            if (isActiveOrConnecting) {
                if (usingLegacyRpc) {
                    val vid = currentState.viewerId
                    if (vid != null && currentPhase is RemoteDesktopSessionUiState.Phase.Live) {
                        scope.launch { runCatching { host.remoteDesktop.pause(vid, true) } }
                    }
                } else {
                    if (currentPhase is RemoteDesktopSessionUiState.Phase.Live) {
                        binarySession?.send(RemoteDesktopViewerToHostControl.VideoPause(true))
                    }
                    if (wasP2pBeforePause) {
                        needsReconnectOnResume = true
                        tearDownSession(closeRemoteViewer = false, resetPhase = false)
                        remoteTransport?.closeP2pConnections()
                    } else if (hadPendingP2pReconnect && wasP2p) {
                        remoteTransport?.closeP2pConnections()
                    }
                }
                if (currentPhase is RemoteDesktopSessionUiState.Phase.Live) {
                    _uiState.update { it.copy(phase = RemoteDesktopSessionUiState.Phase.Paused) }
                }
            }
        } else {
            val wasActiveOrConnecting = wasActiveOrConnectingBeforePause
            val wasP2pPaused = wasP2pBeforePause
            val needsReconnect = needsReconnectOnResume
            wasActiveOrConnectingBeforePause = false
            wasP2pBeforePause = false
            needsReconnectOnResume = false

            val currentState = _uiState.value
            val currentPhase = currentState.phase
            if (!wasActiveOrConnecting || !currentPhase.isActiveOrConnecting()) {
                return
            }

            val missingLiveTransport = if (usingLegacyRpc) {
                currentState.viewerId == null && sessionJob?.isActive != true
            } else {
                val bin = binarySession
                bin == null || bin.isClosed
            }

            if (wasP2pPaused || needsReconnect || missingLiveTransport) {
                reconnect(bypassBackoff = true)
            } else if (usingLegacyRpc) {
                val vid = currentState.viewerId
                if (vid != null && currentPhase is RemoteDesktopSessionUiState.Phase.Paused) {
                    _uiState.update { it.copy(phase = RemoteDesktopSessionUiState.Phase.Live) }
                    scope.launch {
                        runCatching { host.remoteDesktop.pause(vid, false) }.onFailure { err ->
                            if (err is HostRpcException && err.isOfficialRelayRestricted) {
                                enterRestricted(err)
                            }
                        }
                    }
                    if (!currentState.hasRenderedVideo) {
                        startFirstFrameWatchdog(generation)
                    }
                }
            } else {
                val bin = binarySession
                if (currentPhase is RemoteDesktopSessionUiState.Phase.Paused && bin != null && !bin.isClosed) {
                    _uiState.update { it.copy(phase = RemoteDesktopSessionUiState.Phase.Live) }
                    bin.send(RemoteDesktopViewerToHostControl.VideoPause(false))
                    requestFreshKeyframe(force = true)
                    if (!currentState.hasRenderedVideo) {
                        startFirstFrameWatchdog(generation)
                    }
                }
            }
        }
    }

    /** Enqueues a pointer, scroll, key, or text event with per-frame coalescing and zero-drop discrete edges. */
    fun sendInput(event: RemoteDesktopInputEvent) {
        if (stopped) return
        val state = _uiState.value
        if (state.viewerId == null || state.phase !is RemoteDesktopSessionUiState.Phase.Live || state.mode != RemoteDesktopMode.CONTROL) {
            return
        }
        val immediate = inputCoalescer.push(event)
        for (ev in immediate) {
            dispatchSingleInput(ev)
        }
        if (inputCoalescer.hasPending && inputFlushJob?.isActive != true) {
            inputFlushJob = scope.launch {
                delay(INPUT_COALESCE_INTERVAL_MS)
                val batched = inputCoalescer.flush()
                for (ev in batched) {
                    dispatchSingleInput(ev)
                }
            }
        }
    }

    /** The user pasted. Gives false when the computer is to paste what its own clipboard holds. */
    fun pasteFromPhone(): Boolean {
        val state = _uiState.value
        if (stopped || !state.sharesClipboard) return false
        if (state.phase !is RemoteDesktopSessionUiState.Phase.Live || state.mode != RemoteDesktopMode.CONTROL) return false
        return clipboard?.paste() == true
    }

    private fun longClipboardText(): String =
        KettuStrings.t("The text you copied is too long to carry over. The limit is a million characters.")

    fun setQuality(quality: RemoteDesktopQuality) {
        if (stopped) return
        _uiState.update { it.copy(quality = quality) }
        val bin = binarySession
        if (bin != null && !bin.isClosed) {
            bin.send(RemoteDesktopViewerToHostControl.SessionSetQuality(quality))
            return
        }
        val vid = _uiState.value.viewerId ?: return
        if (usingLegacyRpc) {
            scope.launch {
                runCatching { host.remoteDesktop.setQuality(vid, quality) }
                    .onSuccess { applied -> _uiState.update { it.copy(quality = applied) } }
            }
        }
    }

    fun selectDisplay(displayIndex: Int) {
        if (stopped) return
        val bin = binarySession
        if (bin != null && !bin.isClosed) {
            _uiState.update { it.copy(activeDisplayIndex = displayIndex) }
            bin.send(RemoteDesktopViewerToHostControl.SessionSelectDisplay(displayIndex))
            return
        }
        val vid = _uiState.value.viewerId ?: return
        if (usingLegacyRpc) {
            scope.launch {
                runCatching { host.remoteDesktop.selectDisplay(vid, displayIndex) }
                    .onSuccess { res ->
                        _uiState.update { cur ->
                            cur.copy(
                                activeDisplayIndex = res.activeDisplayIndex,
                                videoWidth = res.display?.width?.takeIf { it > 0 } ?: cur.videoWidth,
                                videoHeight = res.display?.height?.takeIf { it > 0 } ?: cur.videoHeight,
                            )
                        }
                    }
                    .onFailure { err ->
                        onToast(err.message ?: KettuStrings.t("Couldn't switch display"))
                    }
            }
        }
    }

    fun setLocalCursor(enabled: Boolean) {
        if (stopped) return
        _uiState.update { it.copy(localCursorPreferred = enabled) }
        val bin = binarySession
        if (bin != null && !bin.isClosed) {
            bin.send(RemoteDesktopViewerToHostControl.SessionSetLocalCursor(enabled))
        }
    }

    fun takeOver() {
        if (stopped || _uiState.value.takingOver) return
        val bin = binarySession
        if (bin != null && !bin.isClosed) {
            _uiState.update { it.copy(takingOver = true) }
            bin.send(RemoteDesktopViewerToHostControl.SessionTakeOver)
            scope.launch {
                delay(1_500L)
                _uiState.update { it.copy(takingOver = false) }
            }
            return
        }
        val vid = _uiState.value.viewerId ?: return
        if (usingLegacyRpc) {
            _uiState.update { it.copy(takingOver = true) }
            scope.launch {
                runCatching { host.remoteDesktop.takeOver(vid) }
                    .onSuccess { res ->
                        _uiState.update {
                            it.copy(
                                mode = res.mode,
                                activeController = res.activeController,
                                takingOver = false,
                            )
                        }
                    }
                    .onFailure { err ->
                        _uiState.update { it.copy(takingOver = false) }
                        onToast(err.message ?: KettuStrings.t("Couldn't take over control"))
                    }
            }
        }
    }

    fun requestControl() {
        if (stopped || _uiState.value.takingOver) return
        val bin = binarySession
        if (bin != null && !bin.isClosed) {
            _uiState.update { it.copy(takingOver = true) }
            bin.send(RemoteDesktopViewerToHostControl.SessionSetMode(RemoteDesktopMode.CONTROL))
            scope.launch {
                delay(1_500L)
                _uiState.update { it.copy(takingOver = false) }
            }
            return
        }
        val vid = _uiState.value.viewerId ?: return
        if (usingLegacyRpc) {
            _uiState.update { it.copy(takingOver = true) }
            scope.launch {
                runCatching { host.remoteDesktop.setMode(vid, RemoteDesktopMode.CONTROL) }
                    .onSuccess { res ->
                        _uiState.update {
                            it.copy(
                                mode = res.mode,
                                activeController = res.activeController,
                                takingOver = false,
                            )
                        }
                    }
                    .onFailure { err ->
                        _uiState.update { it.copy(takingOver = false) }
                        onToast(err.message ?: KettuStrings.t("Couldn't switch to control mode"))
                    }
            }
        }
    }

    private fun takeNotice(code: String, message: String) {
        val effect = remoteDesktopNoticeEffect(shown = _uiState.value.noticeCode, code = code, message = message)
        if (effect == RemoteDesktopNoticeEffect.KEEP) return
        briefNoticeJob?.cancel()
        _uiState.update { it.withNotice(code, effect, host.state.value.name) }
        if (effect == RemoteDesktopNoticeEffect.SHOW_BRIEFLY) {
            briefNoticeJob = scope.launch {
                delay(UNKNOWN_REMOTE_DESKTOP_NOTICE_MS)
                dismissNotice()
            }
        }
    }

    fun dismissNotice() {
        briefNoticeJob?.cancel()
        _uiState.update { it.copy(noticeCode = null, noticeMessage = null) }
    }

    /** Stops the session permanently, closes remote viewer/Data Lane, and releases the MediaCodec decoder. */
    fun closeAndRelease() {
        if (stopped) return
        stopped = true
        clearLifecycleAndReconnectState()
        tearDownSession(closeRemoteViewer = true, resetPhase = false)
        decoder.release()
    }

    // ==================== Session Opening & Protocol Loops ====================

    private fun openSession(bypassBackoff: Boolean) {
        val gen = ++generation
        val preserveP2pContext = p2pReconnectAttempt > 0
        val previousRouteWasP2p = _uiState.value.routeKind == RemoteDesktopRouteKind.P2P
        tearDownSession(closeRemoteViewer = true, resetPhase = false)
        wasP2p = if (preserveP2pContext) {
            wasP2p || previousRouteWasP2p
        } else {
            false
        }
        needsReconnectOnResume = false
        wasP2pBeforePause = false
        wasActiveOrConnectingBeforePause = pausedByLifecycle

        val remote = remoteTransport
        val initialPhase = when {
            preserveP2pContext -> RemoteDesktopSessionUiState.Phase.ReconnectingP2p
            remote?.isOnBlockedRdRelay() == true -> RemoteDesktopSessionUiState.Phase.ConnectingP2p
            else -> RemoteDesktopSessionUiState.Phase.Connecting
        }

        _uiState.update { cur ->
            cur.copy(
                phase = initialPhase,
                viewerId = null,
                hasRenderedVideo = false,
                fallbackBitmap = null,
                noticeCode = null,
                noticeMessage = null,
                routeKind = null,
                isBinaryDataLane = false,
                e2eRttMs = null,
                decodeMs = null,
                localFps = null,
                localBitrateBps = null,
                localIdrPerMin = 0,
                localDroppedFrames = 0,
                sessionStats = null,
                takingOver = false,
                sharesClipboard = false,
                cursorIncluded = true,
            )
        }

        if (remote == null) {
            // Fixture/demo channel without RemoteChannel -> direct legacy RPC path.
            startLegacyRpcSession(gen = gen, routeKind = RemoteDesktopRouteKind.LOCAL)
            return
        }

        val current = _uiState.value
        val openParams = RemoteDesktopBinaryOpenParams(
            mode = RemoteDesktopMode.CONTROL,
            takeOver = false,
            quality = current.quality,
            codec = preferredCodec,
            displayIndex = current.activeDisplayIndex.takeIf { current.displays.isNotEmpty() },
            mapPrimaryModifier = true,
            localCursor = current.localCursorPreferred,
            clipboard = clipboard != null,
            bypassP2pBackoff = bypassBackoff,
        )

        val session = remote.openBinarySession(openParams)
        binarySession = session
        usingLegacyRpc = false
        clipboard?.reset()

        sessionJob = scope.launch {
            for (event in session.events) {
                if (stopped || generation != gen || binarySession !== session) return@launch
                when (event) {
                    is RemoteDesktopBinaryInbound.PhaseChanged -> {
                        if (event.routeKind == RemoteDesktopRouteKind.P2P) {
                            wasP2p = true
                        }
                        when (event.phase) {
                            RemoteDesktopBinaryInbound.Phase.CONNECTING -> {
                                val nextPhase = if (p2pReconnectAttempt > 0) {
                                    RemoteDesktopSessionUiState.Phase.ReconnectingP2p
                                } else {
                                    RemoteDesktopSessionUiState.Phase.Connecting
                                }
                                _uiState.update { cur ->
                                    cur.copy(
                                        phase = nextPhase,
                                        routeKind = event.routeKind ?: cur.routeKind,
                                        isBinaryDataLane = true,
                                    )
                                }
                            }
                            RemoteDesktopBinaryInbound.Phase.P2P -> {
                                val nextPhase = if (p2pReconnectAttempt > 0) {
                                    RemoteDesktopSessionUiState.Phase.ReconnectingP2p
                                } else {
                                    RemoteDesktopSessionUiState.Phase.ConnectingP2p
                                }
                                _uiState.update { cur ->
                                    cur.copy(
                                        phase = nextPhase,
                                        routeKind = event.routeKind ?: cur.routeKind,
                                        isBinaryDataLane = true,
                                    )
                                }
                            }
                            RemoteDesktopBinaryInbound.Phase.LIVE -> {
                                p2pReconnectAttempt = 0
                                val liveRoute = event.routeKind ?: _uiState.value.routeKind
                                wasP2p = liveRoute == RemoteDesktopRouteKind.P2P
                                if (pausedByLifecycle) {
                                    session.send(RemoteDesktopViewerToHostControl.VideoPause(true))
                                    if (liveRoute == RemoteDesktopRouteKind.P2P) {
                                        wasP2pBeforePause = true
                                        needsReconnectOnResume = true
                                        _uiState.update { cur ->
                                            cur.copy(
                                                phase = RemoteDesktopSessionUiState.Phase.Paused,
                                                viewerId = null,
                                                routeKind = liveRoute,
                                                isBinaryDataLane = true,
                                            )
                                        }
                                        tearDownSession(closeRemoteViewer = false, resetPhase = false)
                                        remote.closeP2pConnections()
                                        return@launch
                                    }
                                    startPingLoop(gen, session)
                                    _uiState.update { cur ->
                                        cur.copy(
                                            phase = RemoteDesktopSessionUiState.Phase.Paused,
                                            viewerId = cur.viewerId ?: session.viewerId,
                                            routeKind = liveRoute,
                                            isBinaryDataLane = true,
                                        )
                                    }
                                } else {
                                    startPingLoop(gen, session)
                                    startFirstFrameWatchdog(gen)
                                    _uiState.update { cur ->
                                        cur.copy(
                                            phase = RemoteDesktopSessionUiState.Phase.Live,
                                            viewerId = cur.viewerId ?: session.viewerId,
                                            routeKind = liveRoute,
                                            isBinaryDataLane = true,
                                        )
                                    }
                                }
                            }
                        }
                    }

                    is RemoteDesktopBinaryInbound.Control -> {
                        handleBinaryControl(event.message, gen)
                    }

                    is RemoteDesktopBinaryInbound.Video -> {
                        handleBinaryVideo(event.packet, session, gen)
                    }

                    is RemoteDesktopBinaryInbound.FallbackRpc -> {
                        // Strict fail-closed: NEVER allow legacy RPC fallback over blocked RD relay tiers (community / main).
                        if (remote.isOnBlockedRdRelay()) {
                            enterRestricted(
                                ClientDataLane.officialRelayRestrictedError(p2pReason = P2pFailureReason.UNSUPPORTED),
                            )
                            return@launch
                        }
                        if (binarySession === session) binarySession = null
                        session.close()
                        p2pReconnectAttempt = 0
                        wasP2p = false
                        startLegacyRpcSession(gen = gen, routeKind = event.routeKind)
                        return@launch
                    }

                    is RemoteDesktopBinaryInbound.Error -> {
                        if (binarySession === session) binarySession = null
                        session.close()
                        pingJob?.cancel()
                        pingJob = null
                        watchdogJob?.cancel()
                        watchdogJob = null

                        val retryable = isRetryableTransientError(event.error)
                        if (pausedByLifecycle && retryable) {
                            needsReconnectOnResume = true
                            return@launch
                        }
                        if (!pausedByLifecycle &&
                            retryable &&
                            wasP2p &&
                            p2pReconnectAttempt in 1 until P2P_RECONNECT_DELAYS_MS.size
                        ) {
                            scheduleP2pAutoReconnect(gen)
                            return@launch
                        }
                        if (event.error.isOfficialRelayRestricted) {
                            enterRestricted(event.error)
                        } else {
                            enterFailed(
                                event.error.message.ifBlank { KettuStrings.t("Couldn't start remote desktop") },
                            )
                        }
                        return@launch
                    }

                    is RemoteDesktopBinaryInbound.Closed -> {
                        if (binarySession === session) binarySession = null
                        session.close()
                        pingJob?.cancel()
                        pingJob = null
                        watchdogJob?.cancel()
                        watchdogJob = null

                        if (pausedByLifecycle) {
                            needsReconnectOnResume = true
                            return@launch
                        }
                        val isP2pDrop = event.routeKind == RemoteDesktopRouteKind.P2P ||
                            (wasP2p && event.routeKind == null)
                        if (event.transportDropped && isP2pDrop) {
                            wasP2p = true
                            scheduleP2pAutoReconnect(gen)
                            return@launch
                        }
                        enterClosed(event.reason ?: "host_disconnected")
                        return@launch
                    }
                }
            }
        }
    }

    private fun handleBinaryControl(message: RemoteDesktopHostToViewerControl, gen: Int) {
        if (stopped || generation != gen) return
        when (message) {
            is RemoteDesktopHostToViewerControl.SessionReady -> {
                if (message.width > 0 && message.height > 0) {
                    decoder.updateDimensionsHint(message.width, message.height)
                }
                _uiState.update { cur ->
                    cur.copy(
                        viewerId = message.viewerId,
                        mode = message.mode ?: cur.mode,
                        displays = message.displays,
                        activeDisplayIndex = message.activeDisplayIndex,
                        activeCodec = message.codec,
                        usingJpegFallback = message.codec == RemoteDesktopCodec.JPEG,
                        hardwareEncoded = message.hardware,
                        videoWidth = message.width.takeIf { it > 0 } ?: cur.videoWidth,
                        videoHeight = message.height.takeIf { it > 0 } ?: cur.videoHeight,
                        activeController = message.activeController,
                        agentOperator = message.agentOperator,
                        sharesClipboard = message.clipboard,
                    )
                }
            }

            is RemoteDesktopHostToViewerControl.DisplaysChanged -> {
                _uiState.update { cur ->
                    cur.copy(
                        displays = message.displays,
                        activeDisplayIndex = message.activeDisplayIndex,
                    )
                }
            }

            is RemoteDesktopHostToViewerControl.CursorState -> {
                _uiState.update { cur ->
                    cur.copy(
                        cursorShape = message.cursor.shape,
                        cursorVisible = message.cursor.visible,
                    )
                }
                onRemoteCursorUpdate(message.cursor)
            }

            is RemoteDesktopHostToViewerControl.ModeChanged -> {
                _uiState.update { cur ->
                    cur.copy(
                        mode = message.mode,
                        activeController = message.activeController,
                        takingOver = false,
                    )
                }
            }

            is RemoteDesktopHostToViewerControl.Notice -> {
                takeNotice(message.code, message.message)
            }

            is RemoteDesktopHostToViewerControl.SessionStats -> {
                _uiState.update { cur ->
                    cur.copy(
                        sessionStats = message.stats,
                        hardwareEncoded = message.stats.hardware,
                    )
                }
            }

            is RemoteDesktopHostToViewerControl.SessionClosed -> {
                enterClosed(message.reason)
            }

            is RemoteDesktopHostToViewerControl.SessionPong -> {
                val nowMs = elapsedRealtimeMs()
                val sampleMs = (nowMs - message.sentAtMs).coerceAtLeast(0L).toDouble()
                _uiState.update { cur ->
                    val prev = cur.e2eRttMs
                    val smoothed = if (prev == null) sampleMs else prev * 0.7 + sampleMs * 0.3
                    cur.copy(e2eRttMs = smoothed)
                }
            }

            is RemoteDesktopHostToViewerControl.Clipboard -> clipboard?.receive(message.part)

            is RemoteDesktopHostToViewerControl.ClipboardLong -> onToast(longClipboardText())

            is RemoteDesktopHostToViewerControl.Unknown -> Unit
        }
    }

    private fun handleBinaryVideo(
        packet: RemoteDesktopVideoPacket,
        session: RemoteDesktopBinarySessionHandle,
        gen: Int,
    ) {
        if (stopped || generation != gen) return

        val recvAtUs = elapsedRealtimeNanos() / 1_000L
        val nowMs = recvAtUs / 1_000L
        val wireBytes = packet.wireByteCount

        // Track sequence gaps and rolling local FPS / bitrate / IDR/min telemetry.
        recordLocalPacketMetrics(packet.kind, packet.seq, wireBytes, nowMs)

        // Update cursorIncluded & hardwareEncoded immediately from the 24-byte header flags.
        val curState = _uiState.value
        if (curState.cursorIncluded != packet.cursorIncluded || curState.hardwareEncoded != packet.hardwareEncoded) {
            _uiState.update {
                it.copy(
                    cursorIncluded = packet.cursorIncluded,
                    hardwareEncoded = packet.hardwareEncoded,
                )
            }
        }

        // Immediate monotonic receive-ack; defer ONLY when decoder queue backlog > 2 frames.
        val queueDepth = decoder.pendingDecodeCount
        val immediateAcks = ackScheduler.onPacketReceived(
            seq = packet.seq.toInt(),
            recvAtUs = recvAtUs,
            bytes = wireBytes,
            decoderQueueDepth = queueDepth,
        )
        for (ack in immediateAcks) {
            session.send(
                RemoteDesktopViewerToHostControl.VideoAck(
                    seq = ack.seq,
                    recvAtUs = ack.recvAtUs,
                    bytes = ack.bytes,
                ),
            )
        }

        val activeViewerId = _uiState.value.viewerId ?: session.viewerId
        decoder.submitFrame(packet.asFrame(activeViewerId)) { seq, decodeMs, _ ->
            postToMain {
                if (stopped || generation != gen) return@postToMain
                val activeBin = binarySession ?: return@postToMain
                // Flush any deferred receive-acks once decoder backlog drops to <= 2.
                val drained = ackScheduler.onDecoderQueueDrained(decoder.pendingDecodeCount)
                for (ack in drained) {
                    activeBin.send(
                        RemoteDesktopViewerToHostControl.VideoAck(
                            seq = ack.seq,
                            recvAtUs = ack.recvAtUs,
                            bytes = ack.bytes,
                        ),
                    )
                }
                if (decodeMs != null && decodeMs.isFinite() && decodeMs >= 0.0) {
                    _uiState.update { cur ->
                        val prev = cur.decodeMs
                        val smoothed = if (prev == null) decodeMs else prev * 0.75 + decodeMs * 0.25
                        cur.copy(decodeMs = smoothed)
                    }
                    activeBin.send(RemoteDesktopViewerToHostControl.VideoAck(seq = seq, decodeMs = decodeMs))
                }
            }
        }
    }

    private fun startLegacyRpcSession(gen: Int, routeKind: RemoteDesktopRouteKind) {
        val remote = remoteTransport
        if (remote?.isOnBlockedRdRelay() == true) {
            enterRestricted(
                ClientDataLane.officialRelayRestrictedError(p2pReason = P2pFailureReason.UNSUPPORTED),
            )
            return
        }

        usingLegacyRpc = true
        _uiState.update {
            it.copy(
                phase = RemoteDesktopSessionUiState.Phase.Connecting,
                routeKind = routeKind,
                isBinaryDataLane = false,
            )
        }

        // Guard: if the legacy Control Lane roams onto a blocked RD relay tier (community/main) mid-session, tear down immediately.
        if (remote != null) {
            reachGuardJob?.cancel()
            reachGuardJob = scope.launch {
                remote.reachState.collect { reach ->
                    if (stopped || generation != gen || !usingLegacyRpc) return@collect
                    if (reach is HostReach.Relay && remote.isOnBlockedRdRelay()) {
                        tearDownSession(closeRemoteViewer = true, resetPhase = false)
                        enterRestricted(
                            ClientDataLane.officialRelayRestrictedError(p2pReason = P2pFailureReason.CLOSED),
                        )
                    }
                }
            }
        }

        sessionJob = scope.launch {
            val openBuffer = RemoteDesktopOpenEventBuffer()
            var resolvedViewerId: String? = null

            fun applyEvent(ev: RemoteDesktopEvent) {
                if (stopped || generation != gen) return
                val currentId = resolvedViewerId ?: return
                when (ev) {
                    is RemoteDesktopEvent.Frame -> {
                        val frame = ev.frame
                        if (frame.viewerId != currentId) return
                        val nowMs = elapsedRealtimeMs()
                        recordLocalPacketMetrics(frame.kind, frame.seq.toUInt(), frame.data.size, nowMs)
                        _uiState.update {
                            it.copy(
                                cursorIncluded = frame.cursorIncluded,
                                hardwareEncoded = frame.hardwareEncoded,
                            )
                        }
                        decoder.submitFrame(frame) { seq, decodeMs, _ ->
                            if (decodeMs != null && decodeMs.isFinite() && decodeMs >= 0.0) {
                                postToMain {
                                    if (stopped || generation != gen) return@postToMain
                                    _uiState.update { cur ->
                                        val prev = cur.decodeMs
                                        val smoothed = if (prev == null) decodeMs else prev * 0.75 + decodeMs * 0.25
                                        cur.copy(decodeMs = smoothed)
                                    }
                                }
                            }
                            if (legacyAckCoalescer.record(seq, decodeMs)) {
                                postToMain { scheduleLegacyAckDrain(gen) }
                            }
                        }
                    }

                    is RemoteDesktopEvent.Cursor -> {
                        if (ev.viewerId != currentId) return
                        _uiState.update {
                            it.copy(cursorShape = ev.cursor.shape, cursorVisible = ev.cursor.visible)
                        }
                        onRemoteCursorUpdate(ev.cursor)
                    }

                    is RemoteDesktopEvent.Displays -> {
                        if (ev.viewerId != currentId) return
                        _uiState.update {
                            it.copy(displays = ev.displays, activeDisplayIndex = ev.activeDisplayIndex)
                        }
                    }

                    is RemoteDesktopEvent.ModeChanged -> {
                        if (ev.viewerId != currentId) return
                        _uiState.update {
                            it.copy(mode = ev.mode, activeController = ev.activeController, takingOver = false)
                        }
                    }

                    is RemoteDesktopEvent.Notice -> {
                        if (ev.viewerId != currentId) return
                        takeNotice(ev.code, ev.message)
                    }

                    is RemoteDesktopEvent.Stats -> {
                        if (ev.viewerId != currentId) return
                        _uiState.update {
                            it.copy(sessionStats = ev.stats, hardwareEncoded = ev.stats.hardware)
                        }
                    }

                    is RemoteDesktopEvent.Closed -> {
                        if (ev.viewerId != currentId) return
                        openBuffer.clear()
                        resolvedViewerId = null
                        legacyAckCoalescer.reset()
                        enterClosed(ev.reason)
                    }

                    is RemoteDesktopEvent.Status -> {
                        _uiState.update { it.copy(agentOperator = ev.status.agentOperator) }
                    }
                }
            }

            val eventJob = launch(start = CoroutineStart.UNDISPATCHED) {
                host.remoteDesktop.events.collect { ev ->
                    openBuffer.push(ev, ::applyEvent)
                }
            }

            val cur = _uiState.value
            val result = runCatching {
                host.remoteDesktop.open(
                    mode = RemoteDesktopMode.CONTROL,
                    takeOver = false,
                    quality = cur.quality,
                    codec = preferredCodec,
                    displayIndex = cur.activeDisplayIndex.takeIf { cur.displays.isNotEmpty() },
                    mapPrimaryModifier = true,
                    localCursor = cur.localCursorPreferred,
                )
            }

            result.onSuccess { opened ->
                if (stopped || generation != gen) {
                    eventJob.cancel()
                    withContext(NonCancellable) { runCatching { host.remoteDesktop.close(opened.viewerId) } }
                    return@onSuccess
                }
                resolvedViewerId = opened.viewerId
                if (opened.width > 0 && opened.height > 0) {
                    decoder.updateDimensionsHint(opened.width, opened.height)
                }
                val nextPhase = if (pausedByLifecycle) {
                    RemoteDesktopSessionUiState.Phase.Paused
                } else {
                    RemoteDesktopSessionUiState.Phase.Live
                }
                _uiState.update { state ->
                    state.copy(
                        phase = nextPhase,
                        viewerId = opened.viewerId,
                        mode = opened.mode,
                        displays = opened.displays,
                        activeDisplayIndex = opened.activeDisplayIndex,
                        activeCodec = opened.codec,
                        usingJpegFallback = opened.codec == RemoteDesktopCodec.JPEG,
                        hardwareEncoded = opened.hardwareEncoder,
                        videoWidth = opened.width.takeIf { it > 0 } ?: state.videoWidth,
                        videoHeight = opened.height.takeIf { it > 0 } ?: state.videoHeight,
                        activeController = opened.activeController,
                    )
                }
                if (pausedByLifecycle) {
                    scope.launch { runCatching { host.remoteDesktop.pause(opened.viewerId, true) } }
                } else {
                    startFirstFrameWatchdog(gen)
                }
                openBuffer.resolve(opened.viewerId, ::applyEvent)
                eventJob.join()
            }.onFailure { err ->
                openBuffer.clear()
                resolvedViewerId = null
                eventJob.cancel()
                if (stopped || generation != gen) return@onFailure
                val retryable = err !is HostRpcException || isRetryableTransientError(err)
                if (pausedByLifecycle && retryable) {
                    needsReconnectOnResume = true
                    return@onFailure
                }
                if (err is HostRpcException && err.isOfficialRelayRestricted) {
                    enterRestricted(err)
                } else {
                    enterFailed(err.message?.ifBlank { null } ?: KettuStrings.t("Couldn't start remote desktop"))
                }
            }
        }
    }

    private fun scheduleP2pAutoReconnect(gen: Int) {
        if (stopped || generation != gen || pausedByLifecycle) return
        if (p2pReconnectAttempt >= P2P_RECONNECT_DELAYS_MS.size) {
            enterRestricted(
                ClientDataLane.officialRelayRestrictedError(p2pReason = P2pFailureReason.CLOSED),
            )
            return
        }
        val delayMs = P2P_RECONNECT_DELAYS_MS[p2pReconnectAttempt]
        p2pReconnectAttempt += 1
        _uiState.update {
            it.copy(
                phase = RemoteDesktopSessionUiState.Phase.ReconnectingP2p,
                viewerId = null,
            )
        }
        p2pReconnectJob?.cancel()
        p2pReconnectJob = scope.launch {
            delay(delayMs)
            if (stopped || generation != gen || pausedByLifecycle) return@launch
            if (p2pReconnectJob === coroutineContext[Job]) {
                p2pReconnectJob = null
            }
            openSession(bypassBackoff = true)
        }
    }

    private fun startPingLoop(gen: Int, session: RemoteDesktopBinarySessionHandle) {
        pingJob?.cancel()
        pingJob = scope.launch {
            while (!stopped && generation == gen && !session.isClosed) {
                if (!pausedByLifecycle) {
                    val id = nextPingId++
                    val sentAtMs = elapsedRealtimeMs()
                    session.send(RemoteDesktopViewerToHostControl.SessionPing(id = id, sentAtMs = sentAtMs))
                }
                delay(PING_INTERVAL_MS)
            }
        }
    }

    private fun startFirstFrameWatchdog(gen: Int) {
        watchdogJob?.cancel()
        watchdogJob = scope.launch {
            delay(1_500L)
            if (stopped || generation != gen || pausedByLifecycle || _uiState.value.hasRenderedVideo) return@launch
            requestFreshKeyframe()
            delay(2_500L)
            if (stopped || generation != gen || pausedByLifecycle || _uiState.value.hasRenderedVideo) return@launch
            requestFreshKeyframe()
        }
    }

    private fun requestFreshKeyframe(force: Boolean = false) {
        if (stopped || pausedByLifecycle) return
        val now = elapsedRealtimeMs()
        if (!force && (now - lastKeyframeReqAtMs) < RemoteDesktopBinaryConstants.KEYFRAME_RECOVERY_MIN_GAP_MS) {
            return
        }
        lastKeyframeReqAtMs = now
        val bin = binarySession
        if (bin != null && !bin.isClosed) {
            bin.send(RemoteDesktopViewerToHostControl.VideoRequestKeyframe)
            return
        }
        val vid = _uiState.value.viewerId ?: return
        if (usingLegacyRpc) {
            scope.launch {
                runCatching { host.remoteDesktop.requestKeyframe(vid) }.onFailure { err ->
                    if (err is HostRpcException && err.isOfficialRelayRestricted) {
                        enterRestricted(err)
                        return@onFailure
                    }
                    runCatching {
                        host.remoteDesktop.pause(vid, true)
                        if (_uiState.value.viewerId == vid) {
                            host.remoteDesktop.pause(vid, false)
                        }
                    }.onFailure { fallbackErr ->
                        if (fallbackErr is HostRpcException && fallbackErr.isOfficialRelayRestricted) {
                            enterRestricted(fallbackErr)
                        }
                    }
                }
            }
        }
    }

    private fun scheduleLegacyAckDrain(gen: Int) {
        if (ackDrainJob?.isActive == true) return
        ackDrainJob = scope.launch {
            while (!stopped && generation == gen && usingLegacyRpc) {
                val payload = legacyAckCoalescer.take() ?: break
                val vid = _uiState.value.viewerId ?: break
                runCatching {
                    host.remoteDesktop.ack(vid, payload.seq, payload.decodeMs)
                }.onFailure { err ->
                    if (generation == gen && err is HostRpcException && err.isOfficialRelayRestricted) {
                        enterRestricted(err)
                        return@launch
                    }
                }
            }
        }
    }

    private fun dispatchSingleInput(event: RemoteDesktopInputEvent) {
        val bin = binarySession
        if (bin != null && !bin.isClosed) {
            bin.send(RemoteDesktopViewerToHostControl.Input(event))
            return
        }
        val vid = _uiState.value.viewerId ?: return
        if (usingLegacyRpc) {
            scope.launch {
                runCatching { host.remoteDesktop.input(vid, event) }
            }
        }
    }

    private fun recordLocalPacketMetrics(
        kind: RemoteDesktopFrameKind,
        seq: UInt,
        wireBytes: Int,
        nowMs: Long,
    ) {
        if (kind != RemoteDesktopFrameKind.CONFIG) {
            val prev = lastVideoSeq
            if (prev != null && seq > prev + 1u) {
                val gap = (seq - prev - 1u).toInt().coerceIn(0, 1000)
                localDroppedFrames += gap
            }
            lastVideoSeq = seq

            recentFrameTimesMs.addLast(nowMs)
            val fpsCutoff = nowMs - 2_000L
            while (recentFrameTimesMs.isNotEmpty() && recentFrameTimesMs.first() < fpsCutoff) {
                recentFrameTimesMs.removeFirst()
            }
        }
        if (kind == RemoteDesktopFrameKind.KEY) {
            recentIdrTimesMs.addLast(nowMs)
        }
        val idrCutoff = nowMs - 60_000L
        while (recentIdrTimesMs.isNotEmpty() && recentIdrTimesMs.first() < idrCutoff) {
            recentIdrTimesMs.removeFirst()
        }

        recentByteSamples.addLast(nowMs to wireBytes)
        val brCutoff = nowMs - 2_000L
        while (recentByteSamples.isNotEmpty() && recentByteSamples.first().first < brCutoff) {
            recentByteSamples.removeFirst()
        }

        val fpsSpanSec = if (recentFrameTimesMs.size >= 2) {
            maxOf(0.5, (nowMs - recentFrameTimesMs.first()) / 1_000.0)
        } else {
            1.0
        }
        val localFps = if (recentFrameTimesMs.isNotEmpty()) recentFrameTimesMs.size / fpsSpanSec else null
        val totalBytes = recentByteSamples.sumOf { it.second }
        val brSpanSec = if (recentByteSamples.size >= 2) {
            maxOf(0.5, (nowMs - recentByteSamples.first().first) / 1_000.0)
        } else {
            1.0
        }
        val localBitrateBps = if (totalBytes > 0) (totalBytes * 8.0) / brSpanSec else null

        _uiState.update { cur ->
            cur.copy(
                localFps = localFps,
                localBitrateBps = localBitrateBps,
                localIdrPerMin = recentIdrTimesMs.size,
                localDroppedFrames = localDroppedFrames,
            )
        }
    }

    private fun clearLifecycleAndReconnectState() {
        p2pReconnectAttempt = 0
        wasP2p = false
        wasActiveOrConnectingBeforePause = false
        wasP2pBeforePause = false
        needsReconnectOnResume = false
    }

    private fun enterRestricted(err: HostRpcException) {
        clearLifecycleAndReconnectState()
        tearDownSession(closeRemoteViewer = false, resetPhase = false)
        _uiState.update {
            it.copy(
                phase = RemoteDesktopSessionUiState.Phase.Restricted(
                    p2pReason = err.p2pReason,
                    retryAfterMs = err.retryAfterMs,
                    message = err.message,
                ),
                viewerId = null,
                takingOver = false,
            )
        }
    }

    private fun enterFailed(message: String) {
        clearLifecycleAndReconnectState()
        tearDownSession(closeRemoteViewer = false, resetPhase = false)
        _uiState.update {
            it.copy(
                phase = RemoteDesktopSessionUiState.Phase.Failed(message),
                viewerId = null,
                takingOver = false,
            )
        }
    }

    private fun enterClosed(reason: String) {
        clearLifecycleAndReconnectState()
        tearDownSession(closeRemoteViewer = false, resetPhase = false)
        _uiState.update {
            it.copy(
                phase = RemoteDesktopSessionUiState.Phase.Closed(reason),
                viewerId = null,
                takingOver = false,
            )
        }
    }

    private fun tearDownSession(closeRemoteViewer: Boolean, resetPhase: Boolean) {
        sessionJob?.cancel()
        sessionJob = null
        reachGuardJob?.cancel()
        reachGuardJob = null
        pingJob?.cancel()
        pingJob = null
        watchdogJob?.cancel()
        watchdogJob = null
        ackDrainJob?.cancel()
        ackDrainJob = null
        inputFlushJob?.cancel()
        inputFlushJob = null
        p2pReconnectJob?.cancel()
        p2pReconnectJob = null

        val activeBin = binarySession
        binarySession = null
        activeBin?.close()

        val wasLegacy = usingLegacyRpc
        usingLegacyRpc = false
        val closingViewerId = _uiState.value.viewerId

        ackScheduler.reset()
        legacyAckCoalescer.reset()
        inputCoalescer.reset()
        lastKeyframeReqAtMs = 0L
        lastVideoSeq = null
        recentFrameTimesMs.clear()
        recentByteSamples.clear()
        recentIdrTimesMs.clear()
        localDroppedFrames = 0
        decoder.reset()

        if (closeRemoteViewer && wasLegacy && closingViewerId != null) {
            scope.launch {
                withContext(NonCancellable) {
                    runCatching { host.remoteDesktop.close(closingViewerId) }
                }
            }
        }
        if (resetPhase) {
            _uiState.update { it.copy(viewerId = null) }
        }
    }

    internal companion object {
        private const val INPUT_COALESCE_INTERVAL_MS: Long = 16L
        private const val PING_INTERVAL_MS: Long = 2_000L
        internal val P2P_RECONNECT_DELAYS_MS = longArrayOf(1_500L, 3_000L, 6_000L)

        private val NON_RETRYABLE_ERROR_CODES = setOf(
            "forbidden",
            "permission_denied",
            "unauthorized",
            "restricted",
            "unsupported",
            "disabled",
            "not_installed",
            "invalid_params",
            "invalid_request",
        )

        private val NON_RETRYABLE_ERROR_REASONS = setOf(
            "forbidden",
            "permission_denied",
            "permission_lost",
            "permissions_missing",
            "unauthorized",
            "restricted",
            "unsupported",
            "disabled",
            "not_installed",
            "kicked_by_owner",
            "removed",
            "other_account",
            "official_relay_restricted",
            "main_relay_restricted",
        )

        /**
         * Returns true when [error] represents a transient transport/dial failure eligible for
         * P2P auto-reconnect backoff or foreground resume retry, strictly excluding explicit
         * permission denials, disabled/unsupported errors, and terminal official-relay restrictions.
         */
        internal fun isRetryableTransientError(error: HostRpcException): Boolean {
            if (error.isOfficialRelayRestricted) {
                return when (error.p2pReason) {
                    P2pFailureReason.ICE_FAILED,
                    P2pFailureReason.TIMEOUT,
                    P2pFailureReason.CLOSED,
                    -> true
                    P2pFailureReason.SYMMETRIC_NAT,
                    P2pFailureReason.UDP_BLOCKED,
                    P2pFailureReason.RATE_LIMITED,
                    P2pFailureReason.UNSUPPORTED,
                    null,
                    -> false
                }
            }
            val code = error.code.lowercase()
            val reason = error.reason?.lowercase()
            return code !in NON_RETRYABLE_ERROR_CODES && (reason == null || reason !in NON_RETRYABLE_ERROR_REASONS)
        }
    }
}
