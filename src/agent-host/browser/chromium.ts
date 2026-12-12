import { spawn } from 'node:child_process'
import { access, constants, mkdtemp, readdir, rm } from 'node:fs/promises'
import { homedir, tmpdir } from 'node:os'
import { join } from 'node:path'
import type { Readable, Writable } from 'node:stream'
import type { CdpMessageListener } from '../../main/browser/transport'

export async function chromiumExecutable(): Promise<string> {
  const home = homedir()
  const cache = join(process.env.XDG_CACHE_HOME || join(home, '.cache'), 'ms-playwright')
  const arch = process.arch === 'arm64' ? 'arm64' : '64'
  const dirs = (await readdir(cache).catch(() => []))
    .filter((d) => /^chromium(_headless_shell)?-\d+$/.test(d))
    .sort((a, b) => Number(b.split('-')[1]) - Number(a.split('-')[1]))
  const candidates = [
    process.env.TUTTI_CHROMIUM_PATH,
    '/usr/bin/google-chrome-stable',
    '/usr/bin/google-chrome',
    '/usr/bin/chromium',
    '/usr/bin/chromium-browser',
    '/snap/bin/chromium',
    '/usr/bin/microsoft-edge-stable',
    '/usr/bin/brave-browser',
    ...dirs.flatMap((dir) => [
      join(cache, dir, 'chrome-headless-shell-linux-' + arch, 'chrome-headless-shell'),
      join(cache, dir, 'chrome-linux-' + arch, 'chrome'),
      join(cache, dir, 'chrome-headless-shell-linux64', 'chrome-headless-shell'),
      join(cache, dir, 'chrome-linux64', 'chrome'),
      join(cache, dir, 'chrome-linux', 'chrome'),
      join(cache, dir, 'chrome-linux', 'headless_shell'),
    ]),
  ]
  for (const candidate of candidates)
    if (
      candidate?.startsWith('/') &&
      (await access(candidate, constants.X_OK).then(
        () => true,
        () => false,
      ))
    )
      return candidate
  throw new Error(
    'Chromium not found. Install Chromium or Chrome on this computer or set TUTTI_CHROMIUM_PATH.',
  )
}

type Reply = {
  resolve: (data: unknown) => void
  reject: (err: Error) => void
  timer: NodeJS.Timeout
}
export class Chromium {
  private readonly pending = new Map<number, Reply>()
  private readonly listeners = new Map<string, CdpMessageListener>()
  private readonly frames = new Map<string, string>()
  attachFrame(tab: string, frame: string) {
    this.frames.set(frame, tab)
  }
  detachFrame(tab: string, frame: string) {
    if (this.frames.get(frame) === tab) this.frames.delete(frame)
  }
  forgetTab(tab: string) {
    for (const [frame, owner] of this.frames) if (owner === tab) this.frames.delete(frame)
  }
  private next = 0
  private closed = false
  private constructor(
    private input: Writable,
    private stop: () => void,
  ) {}
  static async launch(onExit: (browser: Chromium) => void) {
    const file = await chromiumExecutable()
    const profile = await mkdtemp(join(tmpdir(), 'tutti-chromium-'))
    const env: NodeJS.ProcessEnv = {}
    for (const key of [
      'PATH',
      'HOME',
      'LANG',
      'LC_ALL',
      'XDG_CACHE_HOME',
      'XDG_RUNTIME_DIR',
      'TMPDIR',
      'FONTCONFIG_PATH',
    ])
      if (process.env[key]) env[key] = process.env[key]
    const child = spawn(
      file,
      [
        '--headless',
        '--remote-debugging-pipe',
        '--user-data-dir=' + profile,
        '--no-first-run',
        '--no-default-browser-check',
        '--disable-background-networking',
        '--disable-component-update',
        '--disable-sync',
        '--disable-extensions',
        '--disable-dev-shm-usage',
        '--password-store=basic',
        '--disable-breakpad',
        '--disable-notifications',
        '--disable-features=Translate',
        '--force-webrtc-ip-handling-policy=disable_non_proxied_udp',
        '--window-size=1200,800',
        'about:blank',
      ],
      { stdio: ['ignore', 'ignore', 'ignore', 'pipe', 'pipe'], env, cwd: profile },
    )
    const input = child.stdio[3] as Writable
    const output = child.stdio[4] as Readable
    const browser = new Chromium(input, () => {
      input.destroy()
      if (child.exitCode === null) child.kill('SIGTERM')
      onExit(browser)
    })
    child.once('close', () => {
      browser.close()
      void rm(profile, { recursive: true, force: true, maxRetries: 3 }).catch(() => {})
    })
    const failed = () => browser.close()
    child.on('error', failed)
    input.on('error', failed)
    output.on('error', failed)
    output.on('end', failed)
    let data = ''
    output.setEncoding('utf8').on('data', (chunk: string) => {
      data += chunk
      if (data.length > 32 * 1024 * 1024) return failed()
      let i: number
      while ((i = data.indexOf('\0')) >= 0) {
        const packet = data.slice(0, i)
        data = data.slice(i + 1)
        if (!packet) continue
        try {
          browser.receive(JSON.parse(packet))
        } catch {
          failed()
          return
        }
      }
    })
    try {
      await browser.send('Browser.getVersion', {}, undefined, 6500)
      // Only the workspace may create tabs. A page's popup is reopened after policy checks.
      browser.listen('', (method, params) => {
        // A noopener popup can start loading before the debugger pauses its scripts.
        // Gate the first request here, before any tab-local network policy can run.
        if (method === 'Fetch.requestPaused') {
          const known = typeof params.frameId === 'string' && browser.frames.has(params.frameId)
          void browser
            .send(known ? 'Fetch.continueRequest' : 'Fetch.failRequest', {
              requestId: params.requestId,
              ...(known ? {} : { errorReason: 'BlockedByClient' }),
            })
            .catch(() => {})
          return
        }
        if (method !== 'Target.attachedToTarget') return
        if (!params.waitingForDebugger) return
        const { targetId, openerId, openerFrameId } = params.targetInfo as {
          targetId: string
          openerId?: string
          openerFrameId?: string
        }
        const block = () => {
          browser.attachments.delete(targetId)
          void browser.send('Target.closeTarget', { targetId }).catch(() => {})
          void browser
            .send('Runtime.runIfWaitingForDebugger', {}, String(params.sessionId))
            .catch(() => {})
        }
        if (openerId || openerFrameId) {
          block()
          return
        }
        const timeout = setTimeout(block, 4000)
        browser.attachments.set(targetId, () => {
          clearTimeout(timeout)
          return String(params.sessionId)
        })
      })
      await browser.send('Fetch.enable', {
        patterns: [{ resourceType: 'Document', requestStage: 'Request' }],
      })
      await browser.send('Target.setAutoAttach', {
        flatten: true,
        autoAttach: true,
        waitForDebuggerOnStart: true,
        filter: [{ type: 'page' }, { exclude: true }],
      })
      return browser
    } catch {
      browser.close()
      throw new Error('Chromium could not start. Check the browser installation and Linux sandbox.')
    }
  }
  private readonly attachments = new Map<string, () => string>()
  async newPage(browserContextId: string) {
    // Auto-attach pauses each new page before script execution. Only resume a target we created.
    const { targetId } = await this.send<{ targetId: string }>('Target.createTarget', {
      url: 'about:blank',
      browserContextId,
      background: true,
    })
    const consume = this.attachments.get(targetId)
    if (!consume) {
      void this.send('Target.closeTarget', { targetId }).catch(() => {})
      throw new Error('Could not attach to Chromium tab')
    }
    this.attachments.delete(targetId)
    const sessionId = consume()
    await this.send('Runtime.runIfWaitingForDebugger', {}, sessionId)
    return { targetId, sessionId }
  }

  private receive(message: {
    id?: number
    sessionId?: string
    result?: unknown
    error?: { message: string }
    method?: string
    params?: Record<string, unknown>
  }) {
    if (message.id !== undefined) {
      const waiting = this.pending.get(message.id)
      if (!waiting) return
      this.pending.delete(message.id)
      clearTimeout(waiting.timer)
      if (message.error) waiting.reject(new Error(message.error.message))
      else waiting.resolve(message.result)
    } else if (message.method)
      this.listeners.get(message.sessionId ?? '')?.(message.method, message.params ?? {})
  }
  listen(id: string, listener: CdpMessageListener) {
    this.listeners.set(id, listener)
    return () => this.listeners.delete(id)
  }
  send<T = unknown>(
    method: string,
    params: Record<string, unknown> = {},
    sessionId?: string,
    timeout = 15000,
  ): Promise<T> {
    if (this.closed || this.pending.size >= 512)
      return Promise.reject(new Error('Chromium unavailable'))
    const id = ++this.next
    const payload = JSON.stringify({ id, method, params, sessionId }) + '\0'
    return new Promise((resolve, reject) => {
      const timer = setTimeout(() => {
        this.pending.delete(id)
        reject(new Error('Chromium timed out: ' + method))
      }, timeout)
      this.pending.set(id, { timer, resolve: (data) => resolve(data as T), reject })
      this.input.write(payload)
    })
  }
  close() {
    if (this.closed) return
    this.closed = true
    for (const item of this.pending.values()) {
      clearTimeout(item.timer)
      item.reject(new Error('Chromium disconnected'))
    }
    this.pending.clear()
    this.listeners.clear()
    this.stop()
  }
}
