// A physical iPhone or iPad through one of Tutti's helpers: on iOS 27 and later the device's own
// display and HID services, before that USB screen capture with input left to the agent's runner.
// Both speak the tagged framing over stdio.

import { execFile, spawn, type ChildProcess } from 'node:child_process'
import { mkdtemp, readFile, rm } from 'node:fs/promises'
import os from 'node:os'
import path from 'node:path'
import type { Env } from '../agent-host/find-command'
import type { DeviceInput, DeviceOrientation, DeviceScreen, FrameKind } from '@shared/device-host'
import { t } from '@shared/hosts-text'
import { asciiKey, DriverError, hidUsage, type DeviceDriver, type DriverEvents } from './driver'
import { encodeJsonFrame, FRAME_TAG, FrameReader, frameJson } from './framing'
import { helperPath } from './runtime'

const XCRUN = '/usr/bin/xcrun'
const MAX_WAITING_KEYBOARD_INPUTS = 8
const KEYBOARD_INPUT_TIMEOUT_MS = 5_000

type KeyboardInput = Extract<DeviceInput, { type: 'key' | 'text' }>

const KIND_BY_TAG: Record<number, FrameKind> = {
  [FRAME_TAG.description]: 'description',
  [FRAME_TAG.keyframe]: 'key',
  [FRAME_TAG.delta]: 'delta',
}

/** The helper's error codes, as the pane names the step that is missing. */
const HELPER_ERRORS = [
  'no-device',
  'unsupported-ios',
  'developer-mode-off',
  'ddi-not-mounted',
  'not-paired',
  'camera-in-use',
] as const

function helperError(code: string, message: unknown): string {
  const known = HELPER_ERRORS.find((error) => error === code)
  return known ? t(`devices.helperErrors.${known}`) : String(message ?? code)
}

export function majorVersion(osVersion: string | null): number {
  return Number.parseInt(osVersion?.split('.')[0] ?? '', 10) || 0
}

export class IosDeviceDriver implements DeviceDriver {
  private child: ChildProcess | null = null
  private events: DriverEvents | null = null
  private stopped = false
  private hid = false
  private readonly keyboardInputs: { input: KeyboardInput; deadline: number }[] = []
  private pasteboard: AbortController | null = null

  constructor(
    private readonly udid: string,
    private readonly osVersion: string | null,
    private readonly resourcesPath: string | null,
    private readonly env: Env,
    private readonly log: (message: string) => void,
  ) {}

  async start(events: DriverEvents): Promise<void> {
    this.events = events
    // The developer disk image carries the services the helpers need; mounting it is idempotent.
    await new Promise<void>((resolve) =>
      execFile(
        XCRUN,
        ['devicectl', 'device', 'info', 'ddiServices', '--device', this.udid],
        { env: this.env, timeout: 60_000 },
        () => resolve(),
      ),
    )
    const modern = majorVersion(this.osVersion) >= 27
    const name = modern ? 'kettu-ios-device' : 'kettu-ios-usb-capture'
    const helper = await helperPath(name, this.resourcesPath)
    if (!helper) throw new DriverError('helper_missing', t('devices.notInstalled', { name }))
    const child = spawn(helper, ['stream', '--udid', this.udid], {
      env: this.env as NodeJS.ProcessEnv,
      stdio: ['pipe', 'pipe', 'pipe'],
    })
    this.child = child
    child.stderr?.on('data', (chunk: Buffer) => this.log(chunk.toString().trimEnd()))
    const reader = new FrameReader()
    let settle: ((error: Error | null) => void) | null = null
    const ready = new Promise<void>((resolve, reject) => {
      settle = (error) => {
        settle = null
        if (error) reject(error)
        else resolve()
      }
    })
    child.stdout?.on('data', (chunk: Buffer) => {
      for (const frame of reader.push(new Uint8Array(chunk))) {
        const kind = KIND_BY_TAG[frame.tag]
        if (kind) {
          events.frame(kind, frame.payload)
          continue
        }
        const value = frameJson(frame.payload) as Record<string, unknown> | null
        if (!value) continue
        if (frame.tag === FRAME_TAG.screen && value.type === 'screen') {
          const width = Number(value.width)
          const height = Number(value.height)
          if (!(width > 0 && height > 0) || typeof value.codec !== 'string') continue
          const screen: DeviceScreen = {
            width,
            height,
            orientation: (value.orientation as DeviceOrientation) ?? 'portrait',
            codec: value.codec,
          }
          events.screen(screen)
        } else if (frame.tag === FRAME_TAG.status) {
          if (value.type === 'ready') settle?.(null)
          else if (value.type === 'input') {
            this.hid = value.available === true
            if (!this.hid) this.cancelKeyboardInput()
            events.input(this.hid)
          } else if (value.type === 'error') {
            const code = String(value.code)
            const message = helperError(code, value.message)
            settle?.(new DriverError(code, message))
            if (!settle) this.end(message)
          }
        }
      }
    })
    child.once('exit', (code) => {
      this.child = null
      const stopped = t('devices.deviceStreamStopped', { code: code ?? 'signal' })
      settle?.(new DriverError('helper_exit', stopped))
      if (!this.stopped) this.end(stopped)
    })
    await ready
  }

  async stop(): Promise<void> {
    this.stopped = true
    this.cancelKeyboardInput()
    const child = this.child
    if (!child) return
    // Closing stdin asks the helper to stop its stream and exit.
    child.stdin?.end()
    await new Promise<void>((resolve) => {
      const timer = setTimeout(() => {
        child.kill('SIGKILL')
        resolve()
      }, 3_000)
      child.once('exit', () => {
        clearTimeout(timer)
        resolve()
      })
    })
  }

  requestKeyframe(): void {
    this.write(FRAME_TAG.requestKeyframe, { type: 'keyframe' })
  }

  send(input: DeviceInput): void {
    if (!this.hid || this.stopped) return
    switch (input.type) {
      case 'touch':
        this.write(FRAME_TAG.touch, {
          type: input.phase,
          x: input.x,
          y: input.y,
          id: input.finger ?? 0,
        })
        break
      case 'scroll': {
        const to = (value: number, delta: number): number =>
          Math.min(1, Math.max(0, value - delta * 0.002))
        this.write(FRAME_TAG.touch, { type: 'begin', x: input.x, y: input.y, id: 0 })
        this.write(FRAME_TAG.touch, {
          type: 'move',
          x: to(input.x, input.dx),
          y: to(input.y, input.dy),
          id: 0,
        })
        this.write(FRAME_TAG.touch, {
          type: 'end',
          x: to(input.x, input.dx),
          y: to(input.y, input.dy),
          id: 0,
        })
        break
      }
      case 'key':
      case 'text': {
        if (this.keyboardInputs.length >= MAX_WAITING_KEYBOARD_INPUTS) {
          throw new DriverError('busy', t('devices.tooMany'))
        }
        this.keyboardInputs.push({ input, deadline: performance.now() + KEYBOARD_INPUT_TIMEOUT_MS })
        this.drainKeyboardInput()
        break
      }
      case 'button':
        if (
          input.button === 'home' ||
          input.button === 'lock' ||
          input.button === 'volumeUp' ||
          input.button === 'volumeDown'
        ) {
          this.write(FRAME_TAG.button, { button: input.button })
        }
        break
    }
  }

  async screenshot(): Promise<Uint8Array> {
    const dir = await mkdtemp(path.join(os.tmpdir(), 'kettu-shot-'))
    const file = path.join(dir, 'screen.png')
    try {
      await new Promise<void>((resolve, reject) =>
        execFile(
          XCRUN,
          [
            'devicectl',
            'device',
            'capture',
            'screenshot',
            '--device',
            this.udid,
            '--destination',
            file,
          ],
          { env: this.env, timeout: 30_000 },
          (error) => (error ? reject(new DriverError('screenshot', error.message)) : resolve()),
        ),
      )
      return new Uint8Array(await readFile(file))
    } finally {
      await rm(dir, { recursive: true, force: true })
    }
  }

  private cancelKeyboardInput(): void {
    this.keyboardInputs.length = 0
    this.pasteboard?.abort()
  }

  private drainKeyboardInput(): void {
    if (this.pasteboard) return
    for (let next = this.keyboardInputs.shift(); next; next = this.keyboardInputs.shift()) {
      const { input, deadline } = next
      if (performance.now() >= deadline) continue
      if (input.type === 'key') {
        const usage = hidUsage(input.code)
        if (usage !== null) this.write(FRAME_TAG.key, { type: input.phase, usage })
        continue
      }
      const keys = Array.from(input.text, asciiKey)
      if (!keys.every((key) => key !== null)) {
        void this.pasteText(input.text, deadline)
        return
      }
      for (const key of keys) {
        if (key.shift) this.write(FRAME_TAG.key, { type: 'down', usage: 0xe1 })
        this.write(FRAME_TAG.key, { type: 'down', usage: key.usage })
        this.write(FRAME_TAG.key, { type: 'up', usage: key.usage })
        if (key.shift) this.write(FRAME_TAG.key, { type: 'up', usage: 0xe1 })
      }
    }
  }

  private async pasteText(text: string, deadline: number): Promise<void> {
    const controller = new AbortController()
    const { signal } = controller
    this.pasteboard = controller
    try {
      const timeout = Math.ceil(deadline - performance.now())
      if (timeout <= 0) return
      const copied = await new Promise<boolean>((resolve) => {
        const child = spawn(
          XCRUN,
          ['devicectl', 'device', 'pasteboard', 'copy', '--device', this.udid],
          {
            env: this.env as NodeJS.ProcessEnv,
            stdio: ['pipe', 'ignore', 'ignore'],
            signal,
            timeout,
            killSignal: 'SIGKILL',
          },
        )
        let failed = false
        const fail = (): void => {
          failed = true
        }
        child.once('error', fail)
        child.stdin.on('error', fail)
        child.once('close', (code) => resolve(code === 0 && !failed))
        child.stdin.end(text, 'utf8')
      })
      if (signal.aborted) return
      if (!copied || performance.now() >= deadline) {
        this.log('Device pasteboard copy failed or timed out')
        return
      }
      for (const [type, usage] of [
        ['down', 0xe3],
        ['down', 0x19],
        ['up', 0x19],
        ['up', 0xe3],
      ] as const) {
        this.write(FRAME_TAG.key, { type, usage })
      }
    } catch {
      if (!signal.aborted) this.log('Device pasteboard copy failed')
    } finally {
      this.pasteboard = null
      this.drainKeyboardInput()
    }
  }

  private write(tag: number, value: unknown): void {
    const stdin = this.child?.stdin
    if (stdin && !stdin.destroyed) stdin.write(encodeJsonFrame(tag, value))
  }

  private end(error: string | null): void {
    if (this.stopped) return
    this.stopped = true
    this.cancelKeyboardInput()
    this.child?.stdin?.end()
    this.events?.ended(error)
  }
}
