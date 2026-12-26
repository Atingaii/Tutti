import {
  byteToFrameKind,
  REMOTE_DESKTOP_FLAG_CURSOR_INCLUDED,
  REMOTE_DESKTOP_FLAG_HARDWARE_ENCODED,
  REMOTE_DESKTOP_VIDEO_HEADER_BYTES,
  RemoteDesktopVideoStreamDecoder,
  type RemoteDesktopVideoBatchDecoder,
  type RemoteDesktopVideoPacket,
} from '@shared/remote-desktop'

declare const __TUTTI_RD_VIDEO_WASM__: string

// Node's types omit the WebAssembly global. This module has no imports.
interface VideoScanner {
  memory: { buffer: ArrayBuffer }
  capacity(): number
  input(): number
  output(): number
  scan(length: number): number
}

declare const WebAssembly: {
  instantiate(bytes: Uint8Array): Promise<{ instance: { exports: VideoScanner } }>
}

const WORDS = REMOTE_DESKTOP_VIDEO_HEADER_BYTES / Uint32Array.BYTES_PER_ELEMENT
const EMPTY = new Uint8Array()

export async function loadVideoBatchDecoder(
  bytes: Uint8Array,
): Promise<RemoteDesktopVideoBatchDecoder> {
  const { instance } = await WebAssembly.instantiate(bytes)
  const wasm = instance.exports
  const capacity = wasm.capacity()
  const input = new Uint8Array(wasm.memory.buffer, wasm.input(), capacity)
  const headers = new Uint32Array(
    wasm.memory.buffer,
    wasm.output(),
    Math.floor(capacity / REMOTE_DESKTOP_VIDEO_HEADER_BYTES) * WORDS,
  )

  // The scan and the copies finish before the next caller can reuse this scratch space.
  return (chunk) => {
    if (chunk.length > capacity) return null
    input.set(chunk)
    const count = wasm.scan(chunk.length)
    if (!count) return null
    const packets = new Array<RemoteDesktopVideoPacket>(count)
    let offset = 0
    for (let i = 0; i < count; i++) {
      const index = i * WORDS
      const meta = headers[index]!
      const dimensions = headers[index + 4]!
      const length = headers[index + 5]!
      offset += REMOTE_DESKTOP_VIDEO_HEADER_BYTES
      packets[i] = {
        kind: byteToFrameKind((meta >>> 16) & 0xff)!,
        displayIndex: (meta >>> 8) & 0xff,
        cursorIncluded: (meta & REMOTE_DESKTOP_FLAG_CURSOR_INCLUDED) !== 0,
        hardwareEncoded: (meta & REMOTE_DESKTOP_FLAG_HARDWARE_ENCODED) !== 0,
        seq: headers[index + 1]!,
        timestampUs: headers[index + 2]! * 0x1_0000_0000 + headers[index + 3]!,
        width: dimensions >>> 16,
        height: dimensions & 0xffff,
        payload: length ? input.slice(offset, offset + length) : EMPTY,
      }
      offset += length
    }
    return packets
  }
}

let loading: Promise<RemoteDesktopVideoBatchDecoder | null> | undefined

export function createVideoStreamDecoder(): RemoteDesktopVideoStreamDecoder {
  if (typeof __TUTTI_RD_VIDEO_WASM__ !== 'string' || !__TUTTI_RD_VIDEO_WASM__) {
    return new RemoteDesktopVideoStreamDecoder()
  }
  loading ??= loadVideoBatchDecoder(Buffer.from(__TUTTI_RD_VIDEO_WASM__, 'base64')).catch(
    () => null,
  )
  let batch: RemoteDesktopVideoBatchDecoder | null = null
  void loading.then((decode) => {
    batch = decode
  })
  return new RemoteDesktopVideoStreamDecoder((chunk) => batch?.(chunk) ?? null)
}
