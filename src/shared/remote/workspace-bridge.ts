import { MAX_NOISE_MESSAGE } from './noise'
import type { Transport } from './transport'

// Version 1 carries one complete, encrypted device message per data frame.
// The relay assigns a strictly increasing device id within this control socket.
const OPEN = 1
const DATA = 2
const END = 3
const CREDIT = 4
const HEADER = 5
const WINDOW = 32
const BATCH = 8
const MAX_DEVICES = 32
const MAX_BUFFERED = 32 * 1024 * 1024
const MAX_PER_DEVICE = 8 * 1024 * 1024
const MAX_QUEUED = 2048

interface BridgeOptions {
  send(frame: Uint8Array): Promise<void>
  accept(transport: Transport): void
  removed(): void
  failed(): void
}

function frame(type: number, id: number, message?: Uint8Array): Uint8Array {
  const packet = new Uint8Array(HEADER + (message?.length ?? 0))
  packet[0] = type
  new DataView(packet.buffer).setUint32(1, id)
  if (message) packet.set(message, HEADER)
  return packet
}

export class WorkspaceBridge {
  private readonly devices = new Map<number, BridgeDevice>()
  private readonly ready = new Set<BridgeDevice>()
  private last = 0
  private writing = false
  private stopped = false
  private buffered = 0

  constructor(private readonly options: BridgeOptions) {}

  get size(): number {
    return this.devices.size
  }

  receive(packet: Uint8Array): boolean {
    if (this.stopped || packet.length < HEADER) return false
    const type = packet[0]!
    const id = new DataView(packet.buffer, packet.byteOffset, HEADER).getUint32(1)
    if (!id || type < OPEN || type > CREDIT || (type === DATA) !== packet.length > HEADER)
      return false
    if (type === OPEN) {
      if (id <= this.last || this.size >= MAX_DEVICES || this.ready.size >= MAX_DEVICES * 2)
        return false
      this.last = id
      const device = new BridgeDevice(id, this)
      this.devices.set(id, device)
      try {
        this.options.accept(device)
      } catch {
        device.close()
      }
      return true
    }
    // A late packet can cross our END. Never deliver it to a new connection.
    const device = this.devices.get(id)
    if (!device) return id <= this.last
    if (type === END) device.finish(false)
    else if (type === CREDIT) device.credit()
    else device.receive(packet.subarray(HEADER))
    return true
  }

  stop(): void {
    if (this.stopped) return
    this.stopped = true
    this.ready.clear()
    for (const device of this.devices.values()) device.finish(false)
  }

  remove(device: BridgeDevice): void {
    this.devices.delete(device.id)
    this.ready.delete(device)
    this.options.removed()
  }

  adjust(bytes: number): boolean {
    if (this.buffered + bytes > MAX_BUFFERED) return false
    this.buffered += bytes
    return true
  }

  schedule(device: BridgeDevice): void {
    if (this.stopped || !device.writable) return
    this.ready.add(device)
    if (!this.writing) void this.write()
  }

  // Rejoin the tail after every frame. A blocked device consumes no write turn.
  private async write(): Promise<void> {
    this.writing = true
    try {
      while (this.ready.size) {
        const device = this.ready.values().next().value!
        this.ready.delete(device)
        const packet = device.take()
        await this.options.send(packet)
        device.sent(packet.length - HEADER)
        this.schedule(device)
      }
    } catch {
      if (!this.stopped) {
        this.stop()
        this.options.failed()
      }
    } finally {
      this.writing = false
    }
  }
}

class BridgeDevice implements Transport {
  private closed = false
  private ending = false
  private paused = false
  private delivering = false
  private receiveLeft = WINDOW
  private sendLeft = WINDOW
  private consumed = 0
  private pending = 0
  private readonly waiting: Uint8Array[] = []
  private readonly outgoing: Uint8Array[] = []
  private listener: ((data: Uint8Array) => void) | null = null
  private readonly closeListeners: (() => void)[] = []
  private drain: ReturnType<typeof Promise.withResolvers<void>> | null = null

  constructor(
    readonly id: number,
    private readonly bridge: WorkspaceBridge,
  ) {}

  onMessage(listener: (data: Uint8Array) => void): void {
    if (this.closed) return
    this.listener = listener
    this.deliver()
  }

  onClose(listener: () => void): void {
    if (this.closed) queueMicrotask(listener)
    else this.closeListeners.push(listener)
  }

  pause(): void {
    this.paused = true
  }
  resume(): void {
    this.paused = false
    this.deliver()
  }

  receive(message: Uint8Array): void {
    if (message.length > MAX_NOISE_MESSAGE || this.receiveLeft === 0) return this.close()
    this.receiveLeft--
    this.waiting.push(message)
    this.deliver()
  }

  private deliver(): void {
    if (this.delivering) return
    this.delivering = true
    try {
      while (!this.paused && this.listener && this.waiting.length) {
        this.listener(this.waiting.shift()!)
        if (++this.consumed >= BATCH) this.bridge.schedule(this)
      }
    } catch {
      this.close()
    } finally {
      this.delivering = false
    }
  }

  credit(): void {
    if (this.sendLeft + BATCH > WINDOW) return this.close()
    this.sendLeft += BATCH
    this.bridge.schedule(this)
  }

  send(message: Uint8Array): void {
    if (!message.length || message.length > MAX_NOISE_MESSAGE)
      throw new RangeError('Invalid Noise message size')
    if (this.closed) return
    if (
      this.outgoing.length >= MAX_QUEUED ||
      this.pending + message.length > MAX_PER_DEVICE ||
      !this.bridge.adjust(message.length)
    )
      return this.close()
    this.pending += message.length
    this.outgoing.push(frame(DATA, this.id, message))
    this.bridge.schedule(this)
  }

  get writable(): boolean {
    return (
      this.ending ||
      (!this.closed && (this.consumed >= BATCH || (this.outgoing.length > 0 && this.sendLeft > 0)))
    )
  }

  take(): Uint8Array {
    if (this.ending) {
      this.ending = false
      return frame(END, this.id)
    }
    if (this.consumed >= BATCH) {
      this.consumed -= BATCH
      this.receiveLeft += BATCH
      return frame(CREDIT, this.id)
    }
    this.sendLeft--
    return this.outgoing.shift()!
  }

  sent(bytes: number): void {
    if (this.closed || !bytes) return
    this.bridge.adjust(-bytes)
    this.pending -= bytes
    if (this.pending === 0) {
      this.drain?.resolve()
      this.drain = null
    }
  }

  buffered(): number {
    return this.pending
  }
  drained(): Promise<void> {
    if (!this.pending) return Promise.resolve()
    this.drain ??= Promise.withResolvers<void>()
    return this.drain.promise
  }

  close(): void {
    this.finish(true)
  }
  finish(notify: boolean): void {
    if (this.closed) return
    this.closed = true
    this.ending = notify
    this.listener = null
    this.waiting.length = 0
    this.outgoing.length = 0
    this.bridge.adjust(-this.pending)
    this.pending = 0
    this.drain?.resolve()
    this.drain = null
    this.bridge.remove(this)
    if (notify) this.bridge.schedule(this)
    for (const listener of this.closeListeners.splice(0)) queueMicrotask(listener)
  }
}
