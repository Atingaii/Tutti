// How a device's connection reaches the host, whatever carries it: direct TCP, SSH or the relay.
// The host's side of the channel sees only this, so each of them plugs in without changing it.

/** One connection: each message is one Noise message, handshake or transport, whole and in order. */
export interface Transport {
  send(message: Uint8Array): void
  /** Messages that arrive before a listener is set wait for it. */
  onMessage(listener: (message: Uint8Array) => void): void
  /** The connection ended, from either side. */
  onClose(listener: () => void): void
  close(): void
  /** Bytes sent that have not left for the other side yet; 0 when the carrier cannot tell. */
  buffered(): number
  /** Settles once what was buffered has left, or the connection has ended. */
  drained(): Promise<void>
  /** Holds messages until `resume`. */
  pause(): void
  /** Hands over the messages that waited, then reads on. */
  resume(): void
}

// Browser transports cannot suspend reads at the source. Cap both tiny messages
// and large frames, and close the stream rather than dropping part of it.
const MAX_HELD_MESSAGES = 2_048
const MAX_HELD_BYTES = 32 * 1024 * 1024

export class PendingMessages {
  private readonly frames: (Uint8Array | undefined)[] = []
  private head = 0
  private held = 0

  push(message: Uint8Array): boolean {
    if (
      this.frames.length - this.head >= MAX_HELD_MESSAGES ||
      this.held + message.byteLength > MAX_HELD_BYTES
    ) {
      return false
    }
    // A small view must not keep an unaccounted backing buffer alive.
    this.frames.push(
      message.buffer.byteLength === message.byteLength ? message : new Uint8Array(message),
    )
    this.held += message.byteLength
    return true
  }

  shift(): Uint8Array | undefined {
    const next = this.frames[this.head]
    if (!next) return
    this.held -= next.byteLength
    this.frames[this.head++] = undefined
    if (this.head === this.frames.length) {
      this.clear()
    } else if (this.head >= 64 && this.head * 2 >= this.frames.length) {
      this.frames.splice(0, this.head)
      this.head = 0
    }
    return next
  }

  clear(): void {
    this.frames.length = 0
    this.head = 0
    this.held = 0
  }
}
