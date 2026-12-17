import { spawn, type ChildProcess, type SpawnOptions } from 'node:child_process'
import { randomUUID } from 'node:crypto'
import { request } from 'node:http'
import { createConnection } from 'node:net'
import os from 'node:os'
import { stripVTControlCharacters } from 'node:util'
import type { AgentId } from '@shared/agents'
import type { OfficialLogin, OfficialLoginMode } from '@shared/agent-host'
import { needsShell, type Env } from '../find-command'

interface Launch {
  mode: OfficialLoginMode
  program: string
  prefix?: string[]
  env: Env
}
type Start = (program: string, args: string[], options: SpawnOptions) => ChildProcess
interface Flow {
  port: string
  agent: AgentId
  mode: OfficialLoginMode
  state: OfficialLogin
  stop: () => void
  write: (value: string) => void
}
const loginArgs: Record<OfficialLoginMode, string[]> = {
  'codex-device': ['login', '--device-auth'],
  'codex-browser': ['login'],
  claude: ['auth', 'login', '--claudeai'],
  'claude-console': ['auth', 'login', '--console'],
  'grok-device': ['login', '--device-auth'],
  'kimi-device': ['--login'],
}
const allowed: Record<OfficialLoginMode, string[]> = {
  'codex-device': ['auth.openai.com', 'chatgpt.com'],
  'codex-browser': ['auth.openai.com'],
  claude: ['claude.ai', 'claude.com', 'platform.claude.com', 'console.anthropic.com'],
  'claude-console': ['claude.ai', 'claude.com', 'platform.claude.com', 'console.anthropic.com'],
  'grok-device': ['accounts.x.ai', 'auth.x.ai', 'grok.com', 'accounts.grok.com', 'x.ai'],
  'kimi-device': [
    'www.kimi.com',
    'kimi.com',
    'kimi.ai',
    'www.kimi.ai',
    'auth.kimi.com',
    'auth.kimi.ai',
  ],
}

function codexTarget(url: URL) {
  const uri = url.searchParams.get('redirect_uri')
  const state = url.searchParams.get('state')
  if (
    !uri ||
    !/^http:\/\/(?:127\.0\.0\.1|localhost):(?:1455|1457)\/auth\/callback$/.test(uri) ||
    !state ||
    url.searchParams.getAll('state').length !== 1 ||
    url.searchParams.getAll('redirect_uri').length !== 1
  )
    return null
  return { uri, state, port: Number(new URL(uri).port) }
}

export function callbackPath(link: string, input: string): string | null {
  const target = codexTarget(new URL(link))
  if (!target || !input.startsWith(target.uri + '?') || input.includes('#') || /\s/.test(input))
    return null
  const params = new URL(input).searchParams
  if (
    params.getAll('state').length !== 1 ||
    params.get('state') !== target.state ||
    params.getAll('code').length !== 1 ||
    !params.get('code') ||
    params.has('error')
  )
    return null
  return (
    '/auth/callback?' +
    new URLSearchParams({ state: target.state, code: params.get('code')! }).toString()
  )
}

export function parseChallenge(
  mode: OfficialLoginMode,
  output: string,
): { url: string; userCode?: string } | null {
  const text = stripVTControlCharacters(output)
  for (const [raw] of text.matchAll(/https:\/\/[^\s"'<>]+/g)) {
    const url = URL.parse(raw)
    if (!url || url.username || url.password || url.port || !allowed[mode].includes(url.hostname))
      continue
    if (mode === 'codex-browser') {
      if (url.pathname !== '/oauth/authorize' || !codexTarget(url)) continue
    } else if (mode.endsWith('-device')) {
      const userCode =
        text.match(/\b[A-Z0-9]{4,6}-[A-Z0-9]{4,6}\b/)?.[0] ?? url.searchParams.get('user_code')
      if (mode === 'codex-device' && !userCode) continue
      return userCode ? { url: raw, userCode } : { url: raw }
    } else if (!url.pathname.includes('oauth')) continue
    return { url: raw }
  }
  return null
}

// Only contact the CLI's original IPv4 listener. Never follow a Location supplied by a web page.
function local(port: number, path: string): Promise<string | undefined> {
  return new Promise((resolve, reject) => {
    const req = request({ host: '127.0.0.1', port, path, agent: false, method: 'GET' }, (res) => {
      res.resume()
      if (!res.statusCode || res.statusCode >= 400) reject(new Error('Login rejected'))
      else resolve(res.headers.location)
    })
    req.setTimeout(30000, () => req.destroy(new Error('Login timeout')))
    req.on('error', reject)
    req.end()
  })
}

async function deliver(link: string, path: string): Promise<void> {
  const target = codexTarget(new URL(link))!
  const next = await local(target.port, path)
  if (!next) return
  const success = URL.parse(next, target.uri)
  // Some CLI versions wait for their local confirmation page before exiting.
  if (
    success &&
    success.protocol === 'http:' &&
    ['localhost', '127.0.0.1'].includes(success.hostname) &&
    Number(success.port) === target.port &&
    success.pathname === '/success'
  ) {
    await local(target.port, '/success')
  }
}

// Codex itself may try to cancel another sign-in on an occupied port.
export function loginPortFree(): Promise<boolean> {
  return new Promise((resolve) => {
    const socket = createConnection({ host: '127.0.0.1', port: 1455 })
    socket.once('connect', () => {
      socket.destroy()
      resolve(false)
    })
    socket.once('error', (e) => resolve((e as NodeJS.ErrnoException).code === 'ECONNREFUSED'))
    socket.setTimeout(1500, () => {
      socket.destroy()
      resolve(false)
    })
  })
}

export class OfficialLogins {
  private readonly flows = new Map<AgentId, Flow>()
  constructor(private readonly launch: Start = spawn) {}
  async start(port: string, agent: AgentId, config: Launch): Promise<OfficialLogin> {
    const { program, mode, env, prefix = [] } = config
    const pending = this.flows.get(agent)
    if (pending?.port === port && pending.mode !== mode && pending.state.status === 'waiting')
      this.cancel(agent)
    for (const other of this.flows.values()) {
      if (other.state.status !== 'waiting' && other.state.status !== 'verifying') continue
      if (other.agent === agent || (mode === 'codex-browser' && other.mode === mode))
        throw new Error('Login in progress')
    }
    this.cancel(agent)
    const id = randomUUID()
    const child = this.launch(program, [...prefix, ...loginArgs[mode]], {
      cwd: os.homedir(),
      env: { ...env, BROWSER: 'true', NO_COLOR: '1' },
      stdio: ['pipe', 'pipe', 'pipe'],
      windowsHide: true,
      shell: needsShell(program, process.platform),
    })
    return new Promise((resolve, reject) => {
      let printed = false
      let output = ''
      let quiet: ReturnType<typeof setTimeout> | undefined
      const fail = () => reject(new Error('Official login did not start'))
      const stop = () => {
        clearTimeout(startTimer)
        clearTimeout(expiry)
        clearTimeout(quiet)
        output = ''
        if (!printed) fail()
        if (child.exitCode == null && !child.killed) child.kill()
      }
      const flow: Flow = {
        port,
        agent,
        mode,
        state: { id, status: 'waiting' },
        stop,
        write: (value) => child.stdin?.write(value + '\n'),
      }
      this.flows.set(agent, flow)
      const startTimer = setTimeout(() => this.cancel(agent), 45000)
      const expiry = setTimeout(() => this.cancel(agent), 10 * 60000)
      startTimer.unref()
      expiry.unref()
      const parse = () => {
        if (printed || this.flows.get(agent) !== flow) return
        const challenge = parseChallenge(mode, output)
        if (!challenge) return
        printed = true
        output = ''
        clearTimeout(startTimer)
        flow.state = { id, status: 'waiting', ...challenge }
        resolve(flow.state)
      }
      const chunk = (data: string) => {
        if (printed || this.flows.get(agent) !== flow) return
        output = (output + data).slice(-32768)
        clearTimeout(quiet)
        // A URL can span any number of stdout/stderr chunks.
        quiet = setTimeout(parse, 150)
      }
      child.stdout?.setEncoding('utf8').on('data', chunk)
      child.stderr?.setEncoding('utf8').on('data', chunk)
      child.stdin?.on('error', () => {})
      const end = (ok: boolean) => {
        if (this.flows.get(agent) !== flow) return
        clearTimeout(quiet)
        if (!printed) {
          this.cancel(agent)
          return
        }
        flow.state = { id, status: ok ? 'complete' : 'failed' }
      }
      child.once('error', () => end(false))
      child.once('close', (code) => end(code === 0))
    })
  }
  private require(port: string, agent: AgentId, id: string): Flow {
    const flow = this.flows.get(agent)
    if (!flow || flow.port !== port || flow.state.id !== id) throw new Error('Login expired')
    return flow
  }
  read(port: string, agent: AgentId, id: string): OfficialLogin {
    return this.require(port, agent, id).state
  }
  async submit(port: string, agent: AgentId, id: string, value: string): Promise<OfficialLogin> {
    const flow = this.require(port, agent, id)
    const { url, status } = flow.state
    if (!url || status !== 'waiting' || /[^\x21-\x7e]/.test(value)) throw new Error('Invalid login')
    if (flow.mode === 'codex-browser') {
      const path = callbackPath(url, value)
      if (!path) throw new Error('Invalid callback')
      flow.state = { id, status: 'verifying' }
      try {
        await deliver(url, path)
      } catch {
        if (flow.state.status === 'verifying') flow.state = { id, status: 'failed' }
      }
    } else if (flow.mode === 'claude' || flow.mode === 'claude-console') {
      if (!/^[a-zA-Z0-9_.~+#=-]{6,2048}$/.test(value)) throw new Error('Invalid authorization code')
      flow.state = { id, status: 'verifying' }
      flow.write(value)
    } else throw new Error('Invalid login method')
    return flow.state
  }
  cancel(agent: AgentId): void {
    const flow = this.flows.get(agent)
    this.flows.delete(agent)
    flow?.stop()
  }
  disconnect(port?: string): void {
    for (const flow of this.flows.values())
      if (port === undefined || flow.port === port) this.cancel(flow.agent)
  }
}

// The CLI revokes any existing credential before starting a new sign-in.
export async function emptyCodexHome(program: string, env: Env): Promise<boolean> {
  return new Promise((resolve) => {
    const child = spawn(program, ['login', 'status'], {
      cwd: os.homedir(),
      env,
      stdio: ['ignore', 'pipe', 'pipe'],
      windowsHide: true,
      shell: needsShell(program, process.platform),
      timeout: 12000,
    })
    let text = ''
    const append = (chunk: string) => {
      text = (text + chunk).slice(-2048)
    }
    child.stdout.setEncoding('utf8').on('data', append)
    child.stderr.setEncoding('utf8').on('data', append)
    child.once('error', () => resolve(false))
    child.once('close', (code) => resolve(code === 1 && /(?:^|\n)Not logged in\s*$/i.test(text)))
  })
}
