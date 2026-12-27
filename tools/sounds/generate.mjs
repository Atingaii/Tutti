// Generates the 5 built-in iOS alert sound assets (.caf, 16-bit LE Linear PCM, 44.1 kHz mono)
// matching Kettu desktop's notification sound presets (glass, pop, tink, chime, basso).
// Usage: node tools/sounds/generate.mjs

import { mkdirSync, writeFileSync } from 'node:fs'
import { join } from 'node:path'
import { fileURLToPath } from 'node:url'

const SAMPLE_RATE = 44_100
const TWO_PI = Math.PI * 2
const TAIL_FADE_SEC = 0.008

const DURATION_MS = {
  glass: 320,
  pop: 155,
  tink: 215,
  chime: 340,
  basso: 295,
}

const PRESET_TONES = {
  // Crisp crystalline two-note chime for approvals and confirmation prompts.
  glass: [
    {
      startSec: 0,
      durationSec: 0.21,
      freqStart: 1046.5,
      attackSec: 0.006,
      decayRate: 15,
      gain: 0.24,
      harmonics: [
        { ratio: 2, gain: 0.3 },
        { ratio: 3, gain: 0.08 },
      ],
    },
    {
      startSec: 0.072,
      durationSec: 0.24,
      freqStart: 1318.5,
      attackSec: 0.006,
      decayRate: 13,
      gain: 0.25,
      harmonics: [
        { ratio: 2, gain: 0.26 },
        { ratio: 3, gain: 0.06 },
      ],
    },
  ],
  // Soft rounded upward droplet for completed turns.
  pop: [
    {
      startSec: 0,
      durationSec: 0.145,
      freqStart: 440,
      freqEnd: 740,
      attackSec: 0.005,
      decayRate: 24,
      gain: 0.3,
      harmonics: [{ ratio: 2, gain: 0.14 }],
    },
  ],
  // Short delicate double-tink for Bot messages and summaries.
  tink: [
    {
      startSec: 0,
      durationSec: 0.085,
      freqStart: 1567.98,
      attackSec: 0.004,
      decayRate: 34,
      gain: 0.22,
      harmonics: [{ ratio: 2.756, gain: 0.11 }],
    },
    {
      startSec: 0.078,
      durationSec: 0.125,
      freqStart: 1975.53,
      attackSec: 0.004,
      decayRate: 26,
      gain: 0.23,
      harmonics: [{ ratio: 2.756, gain: 0.09 }],
    },
  ],
  // Warm subtle ascending triad for users who prefer a gentle bell chime.
  chime: [
    {
      startSec: 0,
      durationSec: 0.16,
      freqStart: 659.25,
      attackSec: 0.006,
      decayRate: 18,
      gain: 0.2,
      harmonics: [{ ratio: 2, gain: 0.18 }],
    },
    {
      startSec: 0.065,
      durationSec: 0.18,
      freqStart: 783.99,
      attackSec: 0.006,
      decayRate: 16,
      gain: 0.21,
      harmonics: [{ ratio: 2, gain: 0.18 }],
    },
    {
      startSec: 0.13,
      durationSec: 0.205,
      freqStart: 987.77,
      attackSec: 0.006,
      decayRate: 14,
      gain: 0.22,
      harmonics: [{ ratio: 2, gain: 0.16 }],
    },
  ],
  // Restrained low descending two-tone cue for errors and interruptions.
  basso: [
    {
      startSec: 0,
      durationSec: 0.14,
      freqStart: 261.63,
      attackSec: 0.008,
      decayRate: 17,
      gain: 0.27,
      harmonics: [
        { ratio: 2, gain: 0.22 },
        { ratio: 3, gain: 0.06 },
      ],
    },
    {
      startSec: 0.105,
      durationSec: 0.185,
      freqStart: 196,
      attackSec: 0.008,
      decayRate: 14,
      gain: 0.29,
      harmonics: [{ ratio: 2, gain: 0.2 }],
    },
  ],
}

function synthesizePcm(preset) {
  const durationSec = DURATION_MS[preset] / 1000
  const length = Math.max(1, Math.round(durationSec * SAMPLE_RATE))
  const buffer = new Float32Array(length)

  for (const tone of PRESET_TONES[preset]) {
    const startSample = Math.max(0, Math.floor(tone.startSec * SAMPLE_RATE))
    const endSample = Math.min(length, Math.ceil((tone.startSec + tone.durationSec) * SAMPLE_RATE))
    const freqEnd = tone.freqEnd ?? tone.freqStart
    let phase = 0

    for (let i = startSample; i < endSample; i++) {
      const localSec = (i - startSample) / SAMPLE_RATE
      const progress = Math.min(1, localSec / Math.max(tone.durationSec, 1e-6))
      const freq =
        freqEnd === tone.freqStart
          ? tone.freqStart
          : tone.freqStart * Math.pow(freqEnd / tone.freqStart, Math.min(1, progress * 2.2))
      phase += (TWO_PI * freq) / SAMPLE_RATE

      const attack =
        localSec < tone.attackSec ? 0.5 - 0.5 * Math.cos((Math.PI * localSec) / tone.attackSec) : 1
      const decay = Math.exp(-tone.decayRate * localSec)
      const tailRemain = tone.durationSec - localSec
      const release =
        tailRemain < TAIL_FADE_SEC
          ? Math.max(0, 0.5 - 0.5 * Math.cos((Math.PI * tailRemain) / TAIL_FADE_SEC))
          : 1
      const env = attack * decay * release * tone.gain

      let sample = Math.sin(phase)
      if (tone.harmonics) {
        for (const harmonic of tone.harmonics) {
          sample += Math.sin(phase * harmonic.ratio) * harmonic.gain
        }
      }
      buffer[i] += sample * env
    }
  }

  const fadeSamples = Math.min(length, Math.round(TAIL_FADE_SEC * SAMPLE_RATE))
  for (let i = 0; i < fadeSamples; i++) {
    const idx = length - 1 - i
    const scale = 0.5 - 0.5 * Math.cos((Math.PI * i) / Math.max(1, fadeSamples))
    buffer[idx] *= scale
  }
  for (let i = 0; i < length; i++) {
    if (buffer[i] > 0.95) buffer[i] = 0.95
    else if (buffer[i] < -0.95) buffer[i] = -0.95
  }
  return buffer
}

/** Encodes mono float PCM samples as Core Audio Format (.caf) 16-bit little-endian Linear PCM. */
function encodeCafPcm16(samples, sampleRate = SAMPLE_RATE) {
  const pcmBytes = samples.length * 2
  const headerSize = 8 // 'caff' + version + flags
  const descChunkSize = 12 + 32 // 'desc' + int64 size + 32-byte AudioDescription
  const dataChunkHeaderSize = 12 + 4 // 'data' + int64 size + uint32 editCount
  const buf = Buffer.alloc(headerSize + descChunkSize + dataChunkHeaderSize + pcmBytes)

  let offset = 0
  buf.write('caff', offset, 'ascii')
  offset += 4
  buf.writeUInt16BE(1, offset)
  offset += 2
  buf.writeUInt16BE(0, offset)
  offset += 2

  // Audio Description chunk ('desc')
  buf.write('desc', offset, 'ascii')
  offset += 4
  buf.writeBigInt64BE(32n, offset)
  offset += 8
  buf.writeDoubleBE(sampleRate, offset)
  offset += 8
  buf.write('lpcm', offset, 'ascii')
  offset += 4
  buf.writeUInt32BE(2, offset) // kCAFLinearPCMFormatFlagIsLittleEndian
  offset += 4
  buf.writeUInt32BE(2, offset) // bytes per packet
  offset += 4
  buf.writeUInt32BE(1, offset) // frames per packet
  offset += 4
  buf.writeUInt32BE(1, offset) // channels per frame
  offset += 4
  buf.writeUInt32BE(16, offset) // bits per channel
  offset += 4

  // Audio Data chunk ('data')
  buf.write('data', offset, 'ascii')
  offset += 4
  buf.writeBigInt64BE(BigInt(4 + pcmBytes), offset)
  offset += 8
  buf.writeUInt32BE(0, offset) // mEditCount
  offset += 4

  for (let i = 0; i < samples.length; i++) {
    const clamped = Math.max(-1, Math.min(1, samples[i]))
    const int16 = clamped < 0 ? Math.round(clamped * 0x8000) : Math.round(clamped * 0x7fff)
    buf.writeInt16LE(int16, offset)
    offset += 2
  }
  return buf
}

const outDir = fileURLToPath(new URL('../../Kettu/Resources/Sounds/', import.meta.url))
mkdirSync(outDir, { recursive: true })

for (const preset of Object.keys(PRESET_TONES)) {
  const pcm = synthesizePcm(preset)
  const caf = encodeCafPcm16(pcm)
  const path = join(outDir, `kettu-sound-${preset}.caf`)
  writeFileSync(path, caf)
  console.log(`Wrote ${path} (${caf.length} bytes)`)
}
