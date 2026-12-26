// Browser and renderer fallback audio playback for built-in notification sound presets using the
// Web Audio API and the shared PCM synthesizer.

import {
  isPlayableNotificationSoundPreset,
  NOTIFICATION_SOUND_SAMPLE_RATE,
  synthesizeNotificationSoundPcm,
  type NotificationSoundPreset,
  type PlayableNotificationSoundPreset,
} from '@shared/notification-sounds'

type WebkitAudioWindow = Window & { webkitAudioContext?: typeof AudioContext }

const RESUME_TIMEOUT_MS = 100
const PLAYBACK_GRACE_MS = 500
const FALLBACK_TIMEOUT_MS = 1_000

let sharedContext: AudioContext | null = null
let stopActive: (() => void) | null = null
const bufferCache = new Map<PlayableNotificationSoundPreset, AudioBuffer>()

function getAudioContext(): AudioContext | null {
  if (typeof window === 'undefined') return null
  if (sharedContext && sharedContext.state !== 'closed') return sharedContext
  const Ctor = window.AudioContext ?? (window as WebkitAudioWindow).webkitAudioContext
  if (!Ctor) return null
  try {
    sharedContext = new Ctor()
    bufferCache.clear()
    return sharedContext
  } catch {
    return null
  }
}

function getAudioBuffer(
  context: AudioContext,
  preset: PlayableNotificationSoundPreset,
): AudioBuffer {
  const cached = bufferCache.get(preset)
  if (cached && cached.sampleRate === NOTIFICATION_SOUND_SAMPLE_RATE) return cached
  const samples = synthesizeNotificationSoundPcm(preset, NOTIFICATION_SOUND_SAMPLE_RATE)
  const buffer = context.createBuffer(1, samples.length, NOTIFICATION_SOUND_SAMPLE_RATE)
  buffer.copyToChannel(samples as Float32Array<ArrayBuffer>, 0)
  bufferCache.set(preset, buffer)
  return buffer
}

function playbackTimeoutMs(buffer: AudioBuffer): number {
  return Number.isFinite(buffer.duration) && buffer.duration > 0
    ? Math.ceil(buffer.duration * 1000) + PLAYBACK_GRACE_MS
    : FALLBACK_TIMEOUT_MS
}

export function stopWebNotificationSound(): void {
  stopActive?.()
}

function playSound(
  load: (context: AudioContext) => AudioBuffer | Promise<AudioBuffer>,
): Promise<boolean> {
  stopWebNotificationSound()
  const context = getAudioContext()
  if (!context) return Promise.resolve(false)

  return new Promise<boolean>((resolve) => {
    let source: AudioBufferSourceNode | undefined
    let timer: ReturnType<typeof setTimeout> | undefined

    // A deliberate stop also cancels pending decodes and must not trigger the caller's fallback.
    const stop = (): void => finish(true)
    const onStateChange = (): void => {
      if (context.state !== 'running') finish(false)
    }
    const finish = (played: boolean, ended = false): void => {
      if (stopActive !== stop) return
      stopActive = null
      clearTimeout(timer)
      context.removeEventListener?.('statechange', onStateChange)
      if (source) {
        source.onended = null
        if (!ended) {
          try {
            source.stop()
          } catch {
            // start() may have failed.
          }
        }
        try {
          source.disconnect()
        } catch {
          // An interrupted device may already have disconnected the source.
        }
      }
      resolve(played)
    }

    const start = async (): Promise<void> => {
      if (context.state !== 'running') {
        // WebKit can leave resume() pending while the device is locked or audio is interrupted.
        timer = setTimeout(() => finish(false), RESUME_TIMEOUT_MS)
        await context.resume()
        if (stopActive !== stop) return
        clearTimeout(timer)
      }
      if (context.state !== 'running') return finish(false)
      context.addEventListener?.('statechange', onStateChange)
      const buffer = await load(context)
      if (stopActive !== stop) return
      if (context.state !== 'running') return finish(false)
      source = context.createBufferSource()
      source.buffer = buffer
      source.connect(context.destination)
      source.onended = () => finish(true, true)
      // An interrupted device can drop both the state change and the ended event.
      timer = setTimeout(() => finish(false), playbackTimeoutMs(buffer))
      source.start()
    }
    stopActive = stop
    void start().catch(() => finish(false))
  })
}

/** Superseded previews count as played. Interruption or unavailable audio returns false. */
export async function playWebNotificationSound(preset: NotificationSoundPreset): Promise<boolean> {
  if (!isPlayableNotificationSoundPreset(preset)) {
    stopWebNotificationSound()
    return false
  }
  return playSound((context) => getAudioBuffer(context, preset))
}

/** A failed theme clip lets the caller fall back to the built-in sound. */
export function playWebAudioBytes(bytes: Uint8Array): Promise<boolean> {
  return playSound((context) => context.decodeAudioData(bytes.slice().buffer))
}
