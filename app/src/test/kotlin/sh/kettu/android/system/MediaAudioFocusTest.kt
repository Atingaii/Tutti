package cn.sparkon.tutti.system

import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test
import java.io.File

class MediaAudioFocusTest {

    @Test
    fun `start request denied or delayed never starts playback, registers noisy receiver, or reports playing`() {
        val sm = AudioFocusStateMachine(supportsDucking = true)

        val deniedActions = sm.onStartRequested { AudioFocusRequestResult.FAILED }
        assertEquals(emptyList<AudioFocusAction>(), deniedActions)
        assertFalse(sm.isPlaying)
        assertFalse(sm.hasFocusRequest)
        assertFalse(sm.isNoisyReceiverRegistered)

        val delayedActions = sm.onStartRequested { AudioFocusRequestResult.DELAYED }
        assertEquals(listOf(AudioFocusAction.ABANDON_FOCUS), delayedActions)
        assertFalse(sm.isPlaying)
        assertFalse(sm.hasFocusRequest)
        assertFalse(sm.isNoisyReceiverRegistered)
    }

    @Test
    fun `permanent focus loss pauses, unregisters noisy receiver, abandons focus, and does not auto-resume`() {
        val sm = AudioFocusStateMachine(supportsDucking = true)
        assertEquals(
            listOf(AudioFocusAction.REGISTER_NOISY_RECEIVER, AudioFocusAction.START_PLAYBACK),
            sm.onStartRequested { AudioFocusRequestResult.GRANTED },
        )
        assertTrue(sm.isPlaying)
        assertTrue(sm.hasFocusRequest)
        assertTrue(sm.isNoisyReceiverRegistered)

        val lossActions = sm.onFocusChange(AudioFocusChange.LOSS)
        assertEquals(
            listOf(
                AudioFocusAction.PAUSE_PLAYBACK,
                AudioFocusAction.UNREGISTER_NOISY_RECEIVER,
                AudioFocusAction.ABANDON_FOCUS,
            ),
            lossActions,
        )
        assertFalse(sm.isPlaying)
        assertFalse(sm.hasFocusRequest)
        assertFalse(sm.isNoisyReceiverRegistered)
        assertFalse(sm.pausedByTransientLoss)

        // Late GAIN after permanent loss must never resume playback.
        assertEquals(emptyList<AudioFocusAction>(), sm.onFocusChange(AudioFocusChange.GAIN))
        assertFalse(sm.isPlaying)
    }

    @Test
    fun `transient focus loss pauses and auto-resumes on gain only when user did not pause`() {
        val sm = AudioFocusStateMachine(supportsDucking = true)
        sm.onStartRequested { AudioFocusRequestResult.GRANTED }

        val transientActions = sm.onFocusChange(AudioFocusChange.LOSS_TRANSIENT)
        assertEquals(
            listOf(AudioFocusAction.PAUSE_PLAYBACK, AudioFocusAction.UNREGISTER_NOISY_RECEIVER),
            transientActions,
        )
        assertFalse(sm.isPlaying)
        assertTrue(sm.hasFocusRequest)
        assertTrue(sm.pausedByTransientLoss)
        assertFalse(sm.isNoisyReceiverRegistered)

        val gainActions = sm.onFocusChange(AudioFocusChange.GAIN)
        assertEquals(
            listOf(AudioFocusAction.REGISTER_NOISY_RECEIVER, AudioFocusAction.RESUME_PLAYBACK),
            gainActions,
        )
        assertTrue(sm.isPlaying)
        assertTrue(sm.hasFocusRequest)
        assertFalse(sm.pausedByTransientLoss)
        assertTrue(sm.isNoisyReceiverRegistered)

        // Now lose focus transiently again, and user explicitly presses pause during the interruption.
        sm.onFocusChange(AudioFocusChange.LOSS_TRANSIENT)
        assertTrue(sm.pausedByTransientLoss)
        val userPauseActions = sm.onUserPause()
        assertEquals(listOf(AudioFocusAction.ABANDON_FOCUS), userPauseActions)
        assertFalse(sm.pausedByTransientLoss)
        assertFalse(sm.hasFocusRequest)

        // Subsequent GAIN must not auto-resume.
        assertEquals(emptyList<AudioFocusAction>(), sm.onFocusChange(AudioFocusChange.GAIN))
        assertFalse(sm.isPlaying)
        assertFalse(sm.isNoisyReceiverRegistered)
    }

    @Test
    fun `duckable player ducks and restores volume on gain while non-duckable VideoView pauses and resumes`() {
        val audioSm = AudioFocusStateMachine(supportsDucking = true)
        audioSm.onStartRequested { AudioFocusRequestResult.GRANTED }

        assertEquals(
            listOf(AudioFocusAction.DUCK_VOLUME),
            audioSm.onFocusChange(AudioFocusChange.LOSS_TRANSIENT_CAN_DUCK),
        )
        assertTrue(audioSm.isPlaying)
        assertTrue(audioSm.isDucked)
        assertTrue(audioSm.isNoisyReceiverRegistered)

        assertEquals(
            listOf(AudioFocusAction.RESTORE_VOLUME),
            audioSm.onFocusChange(AudioFocusChange.GAIN),
        )
        assertTrue(audioSm.isPlaying)
        assertFalse(audioSm.isDucked)

        val videoSm = AudioFocusStateMachine(supportsDucking = false)
        videoSm.onStartRequested { AudioFocusRequestResult.GRANTED }

        assertEquals(
            listOf(AudioFocusAction.PAUSE_PLAYBACK, AudioFocusAction.UNREGISTER_NOISY_RECEIVER),
            videoSm.onFocusChange(AudioFocusChange.LOSS_TRANSIENT_CAN_DUCK),
        )
        assertFalse(videoSm.isPlaying)
        assertTrue(videoSm.pausedByTransientLoss)
        assertTrue(videoSm.hasFocusRequest)
        assertFalse(videoSm.isNoisyReceiverRegistered)

        assertEquals(
            listOf(AudioFocusAction.REGISTER_NOISY_RECEIVER, AudioFocusAction.RESUME_PLAYBACK),
            videoSm.onFocusChange(AudioFocusChange.GAIN),
        )
        assertTrue(videoSm.isPlaying)
        assertFalse(videoSm.pausedByTransientLoss)
        assertTrue(videoSm.isNoisyReceiverRegistered)
    }

    @Test
    fun `becoming noisy pauses playback, restores volume if ducked, unregisters receiver, and abandons focus`() {
        val sm = AudioFocusStateMachine(supportsDucking = true)
        // Ignored when not playing.
        assertEquals(emptyList<AudioFocusAction>(), sm.onBecomingNoisy())

        sm.onStartRequested { AudioFocusRequestResult.GRANTED }
        sm.onFocusChange(AudioFocusChange.LOSS_TRANSIENT_CAN_DUCK)
        assertTrue(sm.isDucked)

        assertEquals(
            listOf(
                AudioFocusAction.PAUSE_PLAYBACK,
                AudioFocusAction.RESTORE_VOLUME,
                AudioFocusAction.UNREGISTER_NOISY_RECEIVER,
                AudioFocusAction.ABANDON_FOCUS,
            ),
            sm.onBecomingNoisy(),
        )
        assertFalse(sm.isPlaying)
        assertFalse(sm.isDucked)
        assertFalse(sm.hasFocusRequest)
        assertFalse(sm.isNoisyReceiverRegistered)
    }

    @Test
    fun `pause, completion, error, displacement, and screen leave always abandon focus and unregister noisy receiver`() {
        // User pause while playing
        val sm1 = AudioFocusStateMachine(supportsDucking = true)
        sm1.onStartRequested { AudioFocusRequestResult.GRANTED }
        assertEquals(
            listOf(
                AudioFocusAction.PAUSE_PLAYBACK,
                AudioFocusAction.UNREGISTER_NOISY_RECEIVER,
                AudioFocusAction.ABANDON_FOCUS,
            ),
            sm1.onUserPause(),
        )
        assertFalse(sm1.hasFocusRequest)
        assertFalse(sm1.isNoisyReceiverRegistered)

        // Completion / error while playing
        val sm2 = AudioFocusStateMachine(supportsDucking = true)
        sm2.onStartRequested { AudioFocusRequestResult.GRANTED }
        assertEquals(
            listOf(AudioFocusAction.UNREGISTER_NOISY_RECEIVER, AudioFocusAction.ABANDON_FOCUS),
            sm2.onPlaybackEnded(),
        )
        assertFalse(sm2.isPlaying)
        assertFalse(sm2.hasFocusRequest)
        assertFalse(sm2.isNoisyReceiverRegistered)

        // Displaced by another player or leaving screen while playing
        val sm3 = AudioFocusStateMachine(supportsDucking = false)
        sm3.onStartRequested { AudioFocusRequestResult.GRANTED }
        assertEquals(
            listOf(
                AudioFocusAction.PAUSE_PLAYBACK,
                AudioFocusAction.UNREGISTER_NOISY_RECEIVER,
                AudioFocusAction.ABANDON_FOCUS,
            ),
            sm3.onDisplacedOrReleased(),
        )
        assertFalse(sm3.isPlaying)
        assertFalse(sm3.hasFocusRequest)
        assertFalse(sm3.isNoisyReceiverRegistered)

        // Leaving screen while transiently paused still abandons held focus
        val sm4 = AudioFocusStateMachine(supportsDucking = true)
        sm4.onStartRequested { AudioFocusRequestResult.GRANTED }
        sm4.onFocusChange(AudioFocusChange.LOSS_TRANSIENT)
        assertTrue(sm4.hasFocusRequest)
        assertEquals(listOf(AudioFocusAction.ABANDON_FOCUS), sm4.onDisplacedOrReleased())
        assertFalse(sm4.hasFocusRequest)
        assertFalse(sm4.pausedByTransientLoss)
    }

    @Test
    fun `background host stop releases video focus idempotently and allows fresh focus acquisition on return`() {
        val sm = AudioFocusStateMachine(supportsDucking = false)
        var requests = 0
        assertEquals(
            listOf(AudioFocusAction.REGISTER_NOISY_RECEIVER, AudioFocusAction.START_PLAYBACK),
            sm.onStartRequested {
                requests += 1
                AudioFocusRequestResult.GRANTED
            },
        )
        assertEquals(1, requests)

        // Pressing Home triggers surfaceDestroyed + ON_STOP; first call pauses & abandons, second is a no-op.
        assertEquals(
            listOf(
                AudioFocusAction.PAUSE_PLAYBACK,
                AudioFocusAction.UNREGISTER_NOISY_RECEIVER,
                AudioFocusAction.ABANDON_FOCUS,
            ),
            sm.onDisplacedOrReleased(),
        )
        assertEquals(emptyList<AudioFocusAction>(), sm.onDisplacedOrReleased())
        assertFalse(sm.isPlaying)
        assertFalse(sm.hasFocusRequest)
        assertFalse(sm.isNoisyReceiverRegistered)

        // Returning to the video requests audio focus again instead of treating stale state as playing.
        assertEquals(
            listOf(AudioFocusAction.REGISTER_NOISY_RECEIVER, AudioFocusAction.START_PLAYBACK),
            sm.onStartRequested {
                requests += 1
                AudioFocusRequestResult.GRANTED
            },
        )
        assertEquals(2, requests)
        assertTrue(sm.isPlaying)
        assertTrue(sm.hasFocusRequest)
        assertTrue(sm.isNoisyReceiverRegistered)
    }

    @Test
    fun `thread media playback and files inline preview wire shared audio focus controller and preserve media cache`() {
        val threadPlayback = locateSourceFile("app/src/main/kotlin/sh/kettu/android/ui/session/ThreadMediaPlayback.kt")
            .readText(Charsets.UTF_8)
        val filesScreen = locateSourceFile("app/src/main/kotlin/sh/kettu/android/ui/files/FilesScreen.kt")
            .readText(Charsets.UTF_8)
        val focusHelper = locateSourceFile("app/src/main/kotlin/sh/kettu/android/system/MediaAudioFocus.kt")
            .readText(Charsets.UTF_8)

        assertTrue(threadPlayback.contains("MediaAudioFocusController"))
        assertTrue(threadPlayback.contains("FocusManagedVideoView"))
        assertTrue(threadPlayback.contains("setAudioAttributes(focusController.audioAttributes)"))
        assertTrue(threadPlayback.contains("ThreadMediaCache.forContext"))
        assertTrue(threadPlayback.contains("Lifecycle.Event.ON_STOP"))
        assertTrue(filesScreen.contains("FocusManagedVideoView"))
        assertTrue(filesScreen.contains("Lifecycle.Event.ON_STOP"))
        assertTrue(focusHelper.contains("AUDIOFOCUS_GAIN_TRANSIENT"))
        assertTrue(focusHelper.contains("USAGE_MEDIA"))
        assertTrue(focusHelper.contains("ACTION_AUDIO_BECOMING_NOISY"))
        assertTrue(focusHelper.contains("AUDIOFOCUS_NONE"))
        assertTrue(focusHelper.contains("SurfaceHolder.Callback"))
        assertTrue(focusHelper.contains("surfaceDestroyed"))
        assertTrue(focusHelper.contains("fun onHostStopped()"))
    }

    private fun locateSourceFile(relativeFromRepoRoot: String): File {
        val direct = File(relativeFromRepoRoot)
        if (direct.exists()) return direct
        val fromAppModule = File("..", relativeFromRepoRoot)
        if (fromAppModule.exists()) return fromAppModule
        error("Could not locate $relativeFromRepoRoot from ${File(".").absolutePath}")
    }
}
