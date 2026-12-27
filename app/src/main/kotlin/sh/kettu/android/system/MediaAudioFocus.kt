package cn.sparkon.tutti.system

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.media.AudioAttributes
import android.media.AudioFocusRequest
import android.media.AudioManager
import android.media.MediaPlayer
import android.os.Handler
import android.os.Looper
import android.view.SurfaceHolder
import android.widget.VideoView
import androidx.core.content.ContextCompat

/** Platform-agnostic result of requesting transient audio focus. */
internal enum class AudioFocusRequestResult {
    GRANTED,
    FAILED,
    DELAYED,
}

/** Platform-agnostic audio focus change events delivered by the system. */
internal enum class AudioFocusChange {
    GAIN,
    LOSS,
    LOSS_TRANSIENT,
    LOSS_TRANSIENT_CAN_DUCK,
}

/** Side effects emitted by [AudioFocusStateMachine] for the Android host layer to execute. */
internal enum class AudioFocusAction {
    START_PLAYBACK,
    RESUME_PLAYBACK,
    PAUSE_PLAYBACK,
    DUCK_VOLUME,
    RESTORE_VOLUME,
    REGISTER_NOISY_RECEIVER,
    UNREGISTER_NOISY_RECEIVER,
    ABANDON_FOCUS,
}

/**
 * Pure-Kotlin state machine governing transient media audio focus, volume ducking, and
 * becoming-noisy pause semantics without depending on Android framework classes.
 */
internal class AudioFocusStateMachine(
    private val supportsDucking: Boolean,
) {
    var isPlaying: Boolean = false
        private set

    var hasFocusRequest: Boolean = false
        private set

    var isDucked: Boolean = false
        private set

    var pausedByTransientLoss: Boolean = false
        private set

    var isNoisyReceiverRegistered: Boolean = false
        private set

    fun onStartRequested(requestFocus: () -> AudioFocusRequestResult): List<AudioFocusAction> {
        if (isPlaying && hasFocusRequest) return emptyList()
        val result = requestFocus()
        val actions = mutableListOf<AudioFocusAction>()
        if (result == AudioFocusRequestResult.GRANTED) {
            hasFocusRequest = true
            pausedByTransientLoss = false
            if (isDucked) {
                isDucked = false
                actions += AudioFocusAction.RESTORE_VOLUME
            }
            if (!isNoisyReceiverRegistered) {
                isNoisyReceiverRegistered = true
                actions += AudioFocusAction.REGISTER_NOISY_RECEIVER
            }
            isPlaying = true
            actions += AudioFocusAction.START_PLAYBACK
            return actions
        }

        // Denied (or unexpected delayed focus for transient preview): never start playback or report playing.
        isPlaying = false
        pausedByTransientLoss = false
        if (isDucked) {
            isDucked = false
            actions += AudioFocusAction.RESTORE_VOLUME
        }
        if (isNoisyReceiverRegistered) {
            isNoisyReceiverRegistered = false
            actions += AudioFocusAction.UNREGISTER_NOISY_RECEIVER
        }
        if (hasFocusRequest || result == AudioFocusRequestResult.DELAYED) {
            hasFocusRequest = false
            actions += AudioFocusAction.ABANDON_FOCUS
        }
        return actions
    }

    fun onFocusChange(change: AudioFocusChange): List<AudioFocusAction> {
        if (!hasFocusRequest) return emptyList()
        return when (change) {
            AudioFocusChange.LOSS -> stopAndAbandon(emitPauseIfPlaying = true)

            AudioFocusChange.LOSS_TRANSIENT -> {
                val actions = mutableListOf<AudioFocusAction>()
                if (isPlaying) {
                    isPlaying = false
                    pausedByTransientLoss = true
                    actions += AudioFocusAction.PAUSE_PLAYBACK
                }
                if (isDucked) {
                    isDucked = false
                    actions += AudioFocusAction.RESTORE_VOLUME
                }
                if (isNoisyReceiverRegistered) {
                    isNoisyReceiverRegistered = false
                    actions += AudioFocusAction.UNREGISTER_NOISY_RECEIVER
                }
                // Keep hasFocusRequest = true so the system notifies us when focus returns.
                actions
            }

            AudioFocusChange.LOSS_TRANSIENT_CAN_DUCK -> {
                if (!isPlaying) return emptyList()
                if (supportsDucking) {
                    if (!isDucked) {
                        isDucked = true
                        listOf(AudioFocusAction.DUCK_VOLUME)
                    } else {
                        emptyList()
                    }
                } else {
                    val actions = mutableListOf<AudioFocusAction>()
                    isPlaying = false
                    pausedByTransientLoss = true
                    actions += AudioFocusAction.PAUSE_PLAYBACK
                    if (isNoisyReceiverRegistered) {
                        isNoisyReceiverRegistered = false
                        actions += AudioFocusAction.UNREGISTER_NOISY_RECEIVER
                    }
                    actions
                }
            }

            AudioFocusChange.GAIN -> {
                val actions = mutableListOf<AudioFocusAction>()
                if (isDucked) {
                    isDucked = false
                    actions += AudioFocusAction.RESTORE_VOLUME
                }
                if (pausedByTransientLoss) {
                    pausedByTransientLoss = false
                    isPlaying = true
                    if (!isNoisyReceiverRegistered) {
                        isNoisyReceiverRegistered = true
                        actions += AudioFocusAction.REGISTER_NOISY_RECEIVER
                    }
                    actions += AudioFocusAction.RESUME_PLAYBACK
                }
                actions
            }
        }
    }

    fun onBecomingNoisy(): List<AudioFocusAction> {
        if (!isPlaying) return emptyList()
        return stopAndAbandon(emitPauseIfPlaying = true)
    }

    fun onUserPause(): List<AudioFocusAction> = stopAndAbandon(emitPauseIfPlaying = true)

    fun onPlaybackEnded(): List<AudioFocusAction> = stopAndAbandon(emitPauseIfPlaying = false)

    fun onDisplacedOrReleased(): List<AudioFocusAction> = stopAndAbandon(emitPauseIfPlaying = true)

    private fun stopAndAbandon(emitPauseIfPlaying: Boolean): List<AudioFocusAction> {
        val actions = mutableListOf<AudioFocusAction>()
        pausedByTransientLoss = false
        if (isPlaying) {
            isPlaying = false
            if (emitPauseIfPlaying) {
                actions += AudioFocusAction.PAUSE_PLAYBACK
            }
        }
        if (isDucked) {
            isDucked = false
            actions += AudioFocusAction.RESTORE_VOLUME
        }
        if (isNoisyReceiverRegistered) {
            isNoisyReceiverRegistered = false
            actions += AudioFocusAction.UNREGISTER_NOISY_RECEIVER
        }
        if (hasFocusRequest) {
            hasFocusRequest = false
            actions += AudioFocusAction.ABANDON_FOCUS
        }
        return actions
    }
}

/** Coordinates in-app media players so starting one pauses and abandons focus for any previous player. */
private object MediaPlaybackCoordinator {
    private var active: MediaAudioFocusController? = null

    fun claim(controller: MediaAudioFocusController) {
        val previous: MediaAudioFocusController?
        synchronized(this) {
            if (active === controller) return
            previous = active
            active = controller
        }
        previous?.onDisplaced()
    }

    fun release(controller: MediaAudioFocusController) {
        synchronized(this) {
            if (active === controller) active = null
        }
    }
}

/**
 * Shared Android audio-focus and becoming-noisy controller for in-app thread audio and file
 * audio/video preview players.
 */
internal class MediaAudioFocusController(
    context: Context,
    isVideo: Boolean,
    private val supportsDucking: Boolean,
    private val onPause: () -> Unit,
    private val onResume: () -> Unit,
    private val onDuck: () -> Unit = {},
    private val onRestoreVolume: () -> Unit = {},
) {
    private val appContext = context.applicationContext
    private val audioManager = appContext.getSystemService(AudioManager::class.java)
    private val mainHandler = Handler(Looper.getMainLooper())
    private val stateMachine = AudioFocusStateMachine(supportsDucking = supportsDucking)

    val audioAttributes: AudioAttributes = AudioAttributes.Builder()
        .setUsage(AudioAttributes.USAGE_MEDIA)
        .setContentType(if (isVideo) AudioAttributes.CONTENT_TYPE_MOVIE else AudioAttributes.CONTENT_TYPE_MUSIC)
        .build()

    private val focusChangeListener = AudioManager.OnAudioFocusChangeListener { focusChange ->
        val mapped = when (focusChange) {
            AudioManager.AUDIOFOCUS_GAIN,
            AudioManager.AUDIOFOCUS_GAIN_TRANSIENT,
            AudioManager.AUDIOFOCUS_GAIN_TRANSIENT_MAY_DUCK,
            AudioManager.AUDIOFOCUS_GAIN_TRANSIENT_EXCLUSIVE,
            -> AudioFocusChange.GAIN
            AudioManager.AUDIOFOCUS_LOSS -> AudioFocusChange.LOSS
            AudioManager.AUDIOFOCUS_LOSS_TRANSIENT -> AudioFocusChange.LOSS_TRANSIENT
            AudioManager.AUDIOFOCUS_LOSS_TRANSIENT_CAN_DUCK -> AudioFocusChange.LOSS_TRANSIENT_CAN_DUCK
            else -> return@OnAudioFocusChangeListener
        }
        applyActions(stateMachine.onFocusChange(mapped))
    }

    private val focusRequest: AudioFocusRequest = AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN_TRANSIENT)
        .setAudioAttributes(audioAttributes)
        .setAcceptsDelayedFocusGain(false)
        .setWillPauseWhenDucked(!supportsDucking)
        .setOnAudioFocusChangeListener(focusChangeListener, mainHandler)
        .build()

    private var noisyReceiverRegistered = false
    private val noisyReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context?, intent: Intent?) {
            if (intent?.action == AudioManager.ACTION_AUDIO_BECOMING_NOISY) {
                applyActions(stateMachine.onBecomingNoisy())
            }
        }
    }

    /** Claims in-app playback exclusivity and requests transient system audio focus before starting. */
    fun requestStart(): Boolean {
        MediaPlaybackCoordinator.claim(this)
        val actions = stateMachine.onStartRequested { requestPlatformFocus() }
        applyActions(actions)
        val started = AudioFocusAction.START_PLAYBACK in actions || stateMachine.isPlaying
        if (!started) {
            MediaPlaybackCoordinator.release(this)
        }
        return started
    }

    fun onUserPause() {
        applyActions(stateMachine.onUserPause())
        MediaPlaybackCoordinator.release(this)
    }

    fun onPlaybackCompleted() {
        applyActions(stateMachine.onPlaybackEnded())
        MediaPlaybackCoordinator.release(this)
    }

    fun onPlaybackError() {
        applyActions(stateMachine.onPlaybackEnded())
        MediaPlaybackCoordinator.release(this)
    }

    fun release() {
        applyActions(stateMachine.onDisplacedOrReleased())
        MediaPlaybackCoordinator.release(this)
    }

    internal fun onDisplaced() {
        applyActions(stateMachine.onDisplacedOrReleased())
    }

    private fun requestPlatformFocus(): AudioFocusRequestResult {
        val manager = audioManager ?: return AudioFocusRequestResult.FAILED
        return when (manager.requestAudioFocus(focusRequest)) {
            AudioManager.AUDIOFOCUS_REQUEST_GRANTED -> AudioFocusRequestResult.GRANTED
            AudioManager.AUDIOFOCUS_REQUEST_DELAYED -> AudioFocusRequestResult.DELAYED
            else -> AudioFocusRequestResult.FAILED
        }
    }

    private fun applyActions(actions: List<AudioFocusAction>) {
        for (action in actions) {
            when (action) {
                AudioFocusAction.START_PLAYBACK -> Unit
                AudioFocusAction.RESUME_PLAYBACK -> onResume()
                AudioFocusAction.PAUSE_PLAYBACK -> onPause()
                AudioFocusAction.DUCK_VOLUME -> onDuck()
                AudioFocusAction.RESTORE_VOLUME -> onRestoreVolume()
                AudioFocusAction.REGISTER_NOISY_RECEIVER -> registerNoisyReceiver()
                AudioFocusAction.UNREGISTER_NOISY_RECEIVER -> unregisterNoisyReceiver()
                AudioFocusAction.ABANDON_FOCUS -> abandonPlatformFocus()
            }
        }
    }

    private fun registerNoisyReceiver() {
        if (noisyReceiverRegistered) return
        val registered = runCatching {
            ContextCompat.registerReceiver(
                appContext,
                noisyReceiver,
                IntentFilter(AudioManager.ACTION_AUDIO_BECOMING_NOISY),
                ContextCompat.RECEIVER_NOT_EXPORTED,
            )
            true
        }.getOrDefault(false)
        noisyReceiverRegistered = registered
    }

    private fun unregisterNoisyReceiver() {
        if (!noisyReceiverRegistered) return
        noisyReceiverRegistered = false
        runCatching { appContext.unregisterReceiver(noisyReceiver) }
    }

    private fun abandonPlatformFocus() {
        runCatching { audioManager?.abandonAudioFocusRequest(focusRequest) }
        MediaPlaybackCoordinator.release(this)
    }

    companion object {
        const val DUCK_VOLUME: Float = 0.2f
        const val FULL_VOLUME: Float = 1.0f
    }
}

/**
 * [VideoView] subclass that delegates system audio focus and becoming-noisy handling to
 * [MediaAudioFocusController] instead of VideoView's built-in internal focus handling.
 */
internal class FocusManagedVideoView(
    context: Context,
    isVideo: Boolean,
    private val onPlaybackStateChanged: (Boolean) -> Unit = {},
) : VideoView(context) {
    private var internalTransition = false
    private var externalCompletionListener: MediaPlayer.OnCompletionListener? = null
    private var externalErrorListener: MediaPlayer.OnErrorListener? = null

    private val focusController: MediaAudioFocusController = MediaAudioFocusController(
        context = context,
        isVideo = isVideo,
        supportsDucking = false,
        onPause = {
            internalTransition = true
            try {
                runCatching { if (isPlaying) super.pause() }
                onPlaybackStateChanged(false)
            } finally {
                internalTransition = false
            }
        },
        onResume = {
            internalTransition = true
            try {
                runCatching {
                    super.start()
                    onPlaybackStateChanged(true)
                }.onFailure {
                    onPlaybackStateChanged(false)
                    focusController.onPlaybackError()
                }
            } finally {
                internalTransition = false
            }
        },
    )

    private val surfaceCallback = object : SurfaceHolder.Callback {
        override fun surfaceCreated(holder: SurfaceHolder) = Unit
        override fun surfaceChanged(holder: SurfaceHolder, format: Int, width: Int, height: Int) = Unit
        override fun surfaceDestroyed(holder: SurfaceHolder) {
            onHostStopped()
        }
    }

    init {
        setAudioFocusRequest(AudioManager.AUDIOFOCUS_NONE)
        setAudioAttributes(focusController.audioAttributes)
        holder.addCallback(surfaceCallback)
        super.setOnCompletionListener { mp ->
            onPlaybackStateChanged(false)
            focusController.onPlaybackCompleted()
            externalCompletionListener?.onCompletion(mp)
        }
        super.setOnErrorListener { mp, what, extra ->
            onPlaybackStateChanged(false)
            focusController.onPlaybackError()
            externalErrorListener?.onError(mp, what, extra) ?: false
        }
    }

    override fun setOnCompletionListener(l: MediaPlayer.OnCompletionListener?) {
        externalCompletionListener = l
    }

    override fun setOnErrorListener(l: MediaPlayer.OnErrorListener?) {
        externalErrorListener = l
    }

    override fun start() {
        if (internalTransition) {
            super.start()
            onPlaybackStateChanged(true)
            return
        }
        if (!focusController.requestStart()) {
            onPlaybackStateChanged(false)
            return
        }
        runCatching {
            super.start()
            onPlaybackStateChanged(true)
        }.onFailure {
            onPlaybackStateChanged(false)
            focusController.onPlaybackError()
        }
    }

    override fun pause() {
        runCatching { super.pause() }
        onPlaybackStateChanged(false)
        if (!internalTransition) {
            focusController.onUserPause()
        }
    }

    override fun stopPlayback() {
        runCatching { super.stopPlayback() }
        onPlaybackStateChanged(false)
        focusController.release()
    }

    override fun suspend() {
        runCatching { super.suspend() }
        onPlaybackStateChanged(false)
        focusController.release()
    }

    /**
     * Releases audio focus and clears playing state when the video surface is destroyed or the
     * hosting screen stops (VideoView tears down its internal MediaPlayer on surface destruction
     * without invoking [pause] or [stopPlayback]).
     */
    fun onHostStopped() {
        internalTransition = true
        try {
            runCatching { if (isPlaying) super.pause() }
            onPlaybackStateChanged(false)
        } finally {
            internalTransition = false
        }
        focusController.release()
    }

    fun releaseAudioFocus() {
        focusController.release()
    }

    override fun onDetachedFromWindow() {
        focusController.release()
        super.onDetachedFromWindow()
    }
}
