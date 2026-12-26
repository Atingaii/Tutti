import { spawn, type ChildProcessByStdio } from 'node:child_process'
import { EventEmitter } from 'node:events'
import path from 'node:path'
import type { Readable, Writable } from 'node:stream'
import type { RelayControlSocket } from '@shared/remote/relay-host'
import { MAX_RELAY_MESSAGE } from '@shared/remote/relay'

const MAX_PIPE_BYTES = MAX_RELAY_MESSAGE * 8
const MIN_FRAME = 5
const MAX_FRAME = MIN_FRAME + MAX_RELAY_MESSAGE
const MAX_ENCODED_FRAME = Math.ceil(MAX_FRAME / 3) * 4
const BACKOFF_MS = 60_000
type Worker = ChildProcessByStdio<Writable, Readable, null>
type SocketEvents = { open: []; message: [{ data: unknown }]; close: [{ code: number }] }
type SocketCommand =
  { kind: 'send'; data: string } | { kind: 'close' } | { kind: 'binary'; frame: Uint8Array }
type Command = SocketCommand | { kind: 'open'; data: string; workspaceBridge?: boolean }

function decodeFrame(value: unknown): Uint8Array | null {
  if (typeof value !== 'string' || value.length > MAX_ENCODED_FRAME) return null
  const bytes = Buffer.from(value, 'base64')
  if (bytes.length < MIN_FRAME || bytes.length > MAX_FRAME || bytes.toString('base64') !== value)
    return null
  return new Uint8Array(bytes.buffer, bytes.byteOffset, bytes.length)
}

class Control extends EventEmitter<SocketEvents> implements RelayControlSocket {
  readonly OPEN = 1
  readyState = 0
  readonly addEventListener = this.on
  declare workspaceBridge?: RelayControlSocket['workspaceBridge']
  private pending?: { resolve: () => void; reject: (error: Error) => void }
  private socket?: WebSocket
  private deadline?: ReturnType<typeof setTimeout>
  constructor(
    readonly url: string,
    private readonly enableBridge: boolean,
    private readonly sendCommand: (command: SocketCommand) => void,
  ) {
    super()
  }

  send(text: string) {
    if (this.readyState !== 1) return
    if (this.socket) this.socket.send(text)
    else this.sendCommand({ kind: 'send', data: text })
  }
  private sendFrame(frame: Uint8Array): Promise<void> {
    return new Promise((resolve, reject) => {
      if (this.readyState !== this.OPEN) throw new Error('Relay socket closed')
      if (this.pending) throw new Error('Relay write already pending')
      if (
        !(frame instanceof Uint8Array) ||
        frame.byteLength < MIN_FRAME ||
        frame.byteLength > MAX_FRAME
      )
        throw new RangeError('Invalid relay frame')
      this.pending = { resolve, reject }
      this.sendCommand({ kind: 'binary', frame })
    })
  }
  written() {
    if (!this.pending) return false
    this.pending.resolve()
    this.pending = undefined
    return true
  }
  private rejectWrite() {
    this.pending?.reject(new Error('Relay socket closed'))
    this.pending = undefined
  }
  close() {
    if (this.readyState > 1) return
    this.readyState = 2
    this.rejectWrite()
    if (this.socket) this.socket.close(1000)
    else this.sendCommand({ kind: 'close' })
  }
  expectReply(timeout: number, fail: () => void) {
    clearTimeout(this.deadline)
    this.deadline = setTimeout(fail, timeout)
  }
  opened(workspaceBridge = false) {
    if (this.readyState !== 0) return
    clearTimeout(this.deadline)
    this.readyState = this.OPEN
    if (this.enableBridge && workspaceBridge)
      this.workspaceBridge = { send: (frame) => this.sendFrame(frame) }
    this.emit('open')
  }
  message(data: unknown) {
    if (this.readyState === this.OPEN) this.emit('message', { data })
  }
  ended(code: number) {
    if (this.readyState === 3) return
    clearTimeout(this.deadline)
    this.readyState = 3
    this.rejectWrite()
    this.emit('close', { code })
    this.removeAllListeners()
  }

  // Before the first open there can be no sign-in to replay.
  fallback() {
    clearTimeout(this.deadline)
    if (this.readyState !== 0) return this.ended(1006)
    try {
      const ws = (this.socket = new WebSocket(this.url))
      ws.addEventListener('open', () => this.opened())
      ws.addEventListener('message', (e) => this.message(e.data))
      ws.addEventListener('close', (e) => this.ended(e.code))
    } catch {
      this.ended(1006)
    }
  }
}

export class ControlPool {
  private serial = 0
  private worker: Worker | null = null
  private readonly sockets = new Map<number, Control>()
  private retryAt = 0
  private idle?: ReturnType<typeof setTimeout>
  constructor(private readonly program: string) {}

  open(url: string, enableBridge = false): RelayControlSocket {
    if (Date.now() < this.retryAt || this.sockets.size >= 10) return new WebSocket(url)
    clearTimeout(this.idle)
    let worker: Worker
    try {
      worker = this.worker ?? this.start()
    } catch {
      this.retryAt = Date.now() + BACKOFF_MS
      return new WebSocket(url)
    }
    const id = ++this.serial
    const workspaceBridge = enableBridge === true && url.startsWith('wss://')
    const control = new Control(url, workspaceBridge, (command) => this.write(worker, id, command))
    this.sockets.set(id, control)
    control.expectReply(11_000, () => this.fail(worker))
    this.write(worker, id, {
      kind: 'open',
      data: url,
      workspaceBridge: workspaceBridge || undefined,
    })
    return control
  }

  private write(worker: Worker, id: number, command: Command) {
    if (worker !== this.worker || !this.sockets.has(id)) return
    if (worker.stdin.writableLength > MAX_PIPE_BYTES || worker.stdin.destroyed)
      return this.fail(worker)
    if (command.kind === 'close') this.sockets.get(id)?.expectReply(2000, () => this.fail(worker))
    if (command.kind === 'binary') {
      const header = JSON.stringify({ id, kind: command.kind, size: command.frame.byteLength })
      worker.stdin.write(Buffer.concat([Buffer.from(header + '\n'), command.frame]))
      return
    }
    worker.stdin.write(JSON.stringify({ id, ...command }) + '\n')
  }

  private start(): Worker {
    const worker = spawn(this.program, [], {
      stdio: ['pipe', 'pipe', 'ignore'],
      env: {
        GOMAXPROCS: '1',
        GOMEMLIMIT: '24MiB',
        TUTTI_WORKSPACE_LOCAL_ORIGIN: process.env.TUTTI_WORKSPACE_LOCAL_ORIGIN,
        ...(process.env.SSL_CERT_FILE && { SSL_CERT_FILE: process.env.SSL_CERT_FILE }),
      },
    })
    this.worker = worker
    let tail = ''
    const fail = () => this.fail(worker)
    worker.on('error', fail)
    worker.on('exit', fail)
    worker.stdin.on('error', fail)
    worker.stdout.on('error', fail)
    worker.stdout.on('end', fail)
    worker.stdout.setEncoding('utf8')
    worker.stdout.on('data', (data: string) => {
      if (this.worker !== worker) return
      tail += data
      let end
      while ((end = tail.indexOf('\n')) !== -1) {
        if (end > MAX_PIPE_BYTES) return fail()
        let item
        try {
          item = JSON.parse(tail.slice(0, end))
        } catch {
          return fail()
        }
        tail = tail.slice(end + 1)
        if (!item || !Number.isSafeInteger(item.id)) return fail()
        const socket = this.sockets.get(item.id)
        if (!socket) continue
        if (socket.readyState === 2 && item.kind !== 'closed') continue
        if (item.kind === 'open') socket.opened(item.workspaceBridge === true)
        else if (item.kind === 'written') {
          if (!socket.written()) return fail()
        } else if (item.kind === 'binary') {
          const frame = decodeFrame(item.frame)
          if (!socket.workspaceBridge || !frame) return fail()
          socket.message(frame)
        } else if (
          item.kind === 'message' &&
          typeof item.data === 'string' &&
          Buffer.byteLength(item.data) <= MAX_RELAY_MESSAGE
        )
          socket.message(item.data)
        else if (
          item.kind === 'closed' &&
          Number.isInteger(item.code) &&
          item.code >= 1000 &&
          item.code < 5000
        ) {
          this.sockets.delete(item.id)
          if (socket.readyState === 0 && item.code === 1006) socket.fallback()
          else socket.ended(item.code)
          if (!this.sockets.size) this.idle = setTimeout(() => this.stop(), 15000)
        } else return fail()
      }
      if (tail.length > MAX_PIPE_BYTES) fail()
    })
    return worker
  }

  private fail(worker: Worker) {
    if (worker !== this.worker) return
    this.retryAt = Date.now() + BACKOFF_MS
    this.worker = null
    worker.kill('SIGKILL')
    const sockets = [...this.sockets.values()]
    this.sockets.clear()
    for (const socket of sockets) socket.fallback()
  }

  stop() {
    clearTimeout(this.idle)
    const worker = this.worker
    this.worker = null
    worker?.stdin.end()
    const sockets = [...this.sockets.values()]
    this.sockets.clear()
    for (const socket of sockets) socket.ended(1000)
  }
}

function nativeControl() {
  if (
    process.platform !== 'linux' ||
    process.versions.electron ||
    process.env.TUTTI_WORKSPACE_NATIVE_RELAY === '0'
  )
    return
  const arch = process.arch === 'x64' ? 'amd64' : process.arch
  if (arch !== 'amd64' && arch !== 'arm64') return
  const entry = typeof require === 'function' && require.main?.filename
  if (!entry || !path.isAbsolute(entry) || path.basename(entry) !== 'remote-host.cjs') return
  return new ControlPool(path.join(path.dirname(entry), 'tutti-relay-' + arch))
}

export function requiresNodeTransport(env: NodeJS.ProcessEnv): boolean {
  // The installed service sets NODE_USE_ENV_PROXY even when no proxy is configured.
  return Boolean(
    env.NODE_EXTRA_CA_CERTS ||
    env.SSL_CERT_DIR ||
    env.HTTPS_PROXY ||
    env.https_proxy ||
    env.HTTP_PROXY ||
    env.http_proxy ||
    env.ALL_PROXY ||
    env.all_proxy,
  )
}

const pool = nativeControl()
export function workspaceControl(url: string, enableBridge = false): RelayControlSocket {
  if (!pool || !url.startsWith('wss://') || requiresNodeTransport(process.env))
    return new WebSocket(url)
  return pool.open(url, enableBridge)
}
