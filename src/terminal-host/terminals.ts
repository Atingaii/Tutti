import { randomUUID } from 'node:crypto'
import { CONTROL_WAIT_MS, ControlWait, SurfaceControls } from '@shared/control'
import type { BusyTerminal } from '@shared/host-control'
import { t, tEnglish } from '@shared/hosts-text'
import type { Platform } from '@shared/platform'
import type { PortErrorCode } from '@shared/port-rpc'
import type { ProxySettings } from '@shared/settings'
import { projectScriptCommandProblem } from '@shared/project-scripts'
import {
  MAX_SESSION_AGENT_TERMINALS,
  MAX_TOTAL_AGENT_TERMINALS,
  replyCommandProblem,
  TERMINAL_QUIET_MS,
  TERMINAL_WAIT_MS,
  type AgentTerminal,
  type TerminalCall,
  type TerminalCallAnswer,
  type TerminalCallErrorCode,
  type TerminalWaitReason,
} from '@shared/terminal-agent'
import type { TerminalCommand, TerminalInfo, TerminalParams } from '@shared/terminal-host'
import { MAX_TERMINAL_NAME, TERMINAL_FLOW, terminalName } from '@shared/terminal-host'
import { commandTitle, typedTitle } from './command-title'
import { TerminalDsrResponder } from './dsr'
import { DeviceFlow, FlowControl } from './flow'
import { OutputScanner } from './output-scanner'
import { looksLikePasswordPrompt, readsPassword, type TtyModes } from './password'
import { plainTail } from '@shared/terminal-text'
import type { ProjectMatch, ProjectRegistry } from './projects'
import { ReplayBuffer } from './replay'
import {
  applyTerminalProxy,
  type Environment,
  type FindOnPath,
  pathLookup,
  resolveShell,
  shellEnvironment,
  type ShellLog,
  type ShellSpec,
} from './shell'
import { collectUnixBusyTerminals, type UnixProcess } from './unix-busy'
import { hasRunningChildProcess, type WindowsProcess } from './windows-busy'

/** The part of node-pty's `IPty` the manager uses, so tests can drive it with a fake. */
export interface PtyProcess {
  readonly pid: number
  readonly process: string
  /** The pty's device on macOS and Linux, such as /dev/ttys003. */
  readonly ptsName?: string
  onData(listener: (data: string) => void): { dispose(): void }
  onExit(listener: (event: { exitCode: number; signal?: number }) => void): { dispose(): void }
  write(data: string): void
  resize(cols: number, rows: number): void
  kill(signal?: string): void
  pause(): void
  resume(): void
}

export type PtySpawn = (
  file: string,
  args: string[],
  options: { name: string; cols: number; rows: number; cwd: string; env: Record<string, string> },
) => PtyProcess

export interface TerminalSink {
  data(id: string, data: string, ports: Iterable<string>): void
  /** A device's port caught up after it fell behind: its screen starts over from `replay`. */
  replay(id: string, port: string, replay: string): void
  info(info: TerminalInfo): void
  removed(id: string): void
}

export class TerminalError extends Error {
  /** The message in English, for logs; `message` is in the user's language. */
  readonly log: string

  constructor(
    readonly code: PortErrorCode,
    message: string,
    log = message,
  ) {
    super(message)
    this.log = log
  }
}

/** A terminal of the user's that the agent may not use until they allow it. */
class AskFirst extends Error {
  constructor(readonly terminal: Terminal) {
    super('The user has not allowed this terminal yet')
  }
}

/** The session a terminal serves: the one it belongs to, else the one whose agent started it. */
function sessionOf(terminal: Terminal): string | null {
  return terminal.info.sessionId ?? terminal.info.owner?.sessionId ?? null
}

export interface TerminalManagerOptions {
  platform: Platform
  appVersion: string
  env: Environment
  projects: ProjectRegistry
  sink: TerminalSink
  /** Loads node-pty on first use, so a native load failure disables terminals and nothing else. */
  loadPty: () => Promise<PtySpawn>
  findOnPath?: FindOnPath
  warn?: (message: string) => void
  log?: ShellLog
  /** Reads the Windows process table once per busy check, or null when it cannot be read. */
  windowsProcesses?: () => Promise<readonly WindowsProcess[] | null>
  /** 非 Windows 平台在忙碌检查时读取进程表，用于检出内置终端下的后台子进程；不可读时返回 null。 */
  unixProcesses?: () => Promise<readonly UnixProcess[] | null>
  /** Override the Windows process check interval in tests. */
  windowsBusyPollMs?: number
  /** Stop looking if the Windows command never starts a child. */
  windowsBusyStartTimeoutMs?: number
  /** Terminates a Windows shell and its descendant processes before closing its ConPTY handle. */
  killWindowsTree?: (pid: number) => Promise<void>
  /** Whether a port serves a paired device, which never pauses the pty; none do when absent. */
  isDevicePort?: (port: string) => boolean
  /** The user handed back a terminal an agent's turn uses, after holding it for `durationMs`. */
  handedBack?: (sessionId: string, durationMs: number) => void
  /** Reads the arguments of the program in a pty's foreground; titles keep its name when absent. */
  commandLine?: (pty: PtyProcess) => Promise<string[] | null>
  /** Reads a pty's echo and canonical input modes; none are read when absent. */
  ttyModes?: (pty: PtyProcess) => Promise<TtyModes | null>
  /** 单会话允许 Agent 打开的终端上限，测试可覆写。 */
  maxSessionAgentTerminals?: number
  /** 全局允许 Agent 打开的终端上限，测试可覆写。 */
  maxTotalAgentTerminals?: number
  now?: () => number
}

const TITLE_CHECK_MS = 100
const READY_QUIET_MS = 150
const READY_LIMIT_MS = 3000
const WINDOWS_BUSY_INITIAL_DELAY_MS = 200
const WINDOWS_BUSY_POLL_MS = 500
const WINDOWS_BUSY_START_TIMEOUT_MS = 10_000
// Reading the Windows process table starts a PowerShell. Poll long commands less often.
const WINDOWS_COMMAND_FIRST_MS = 1_000
const WINDOWS_COMMAND_POLL_MS = 10_000
const WINDOWS_COMMAND_WAIT_MS = 3_000
const BRACKETED_PASTE_START = '\x1b[200~'
const BRACKETED_PASTE_END = '\x1b[201~'
const CTRL_C = '\x03'
// How long output must stop before the host asks whether the program waits for a password.
const PASSWORD_CHECK_MS = 300
const WAIT_POLL_MS = 200
// A wait that saw no command start in this long finds the terminal idle at its prompt.
const IDLE_AFTER_MS = 1500
// The output kept to read the line the cursor waits on.
const TAIL_CHARS = 1024
// An agent's command and text are typed as they are; a control character could act as a key.
// eslint-disable-next-line no-control-regex
const AGENT_CONTROL = /[\x00-\x08\x0a-\x1f\x7f]/

interface Terminal {
  info: TerminalInfo
  cwd: string
  shell: ShellSpec
  cols: number
  rows: number
  pty: PtyProcess | null
  generation: number
  replay: ReplayBuffer
  flow: FlowControl // windows' ports
  devices: DeviceFlow // devices' ports
  scanner: OutputScanner
  dsr: TerminalDsrResponder
  ports: Set<string>
  pending: string
  batchTimer: NodeJS.Timeout | null
  titleTimer: NodeJS.Timeout | null
  shellProcess: string | null // the foreground name at the shell's first output
  program: string | null // the foreground program the title names, while it runs
  command: TerminalCommand | null // typed once the shell is ready
  agentCommand: boolean // the command is an agent's, which runs: Enter follows it
  /** 是否经由受控主通道下发并允许自动回车执行（Agent 工具、回复代码块或已持久化项目脚本）。 */
  autoRun: boolean
  /** 是否为 Tutti 发起的 Agent 登录命令终端（用于代理透传与 Windows 登录结束追踪）。 */
  authCommand: boolean
  windowsWatch: { login: boolean; startedAt: number } | null
  readyTimer: NodeJS.Timeout | null
  readyLimit: NodeJS.Timeout | null
  /** Resolves once the command is typed, false when it could not be. */
  typed: ((ok: boolean) => void) | null
  tail: string // the latest output, for the line the cursor waits on
  lastOutputAt: number
  /** 最近一次被用户或 Agent 操作的时间戳，用于 LRU 回收与复用排序。 */
  lastUsedAt: number
  /** 最近一次向 shell 写入命令的时间戳，用于快速命令结束后的空闲判定。 */
  commandTypedAt: number | null
  /** 最近一次命令是否已确认执行完毕并回到 shell 提示符。 */
  commandCompleted: boolean
  /** 当前正在阻塞等待该终端的 terminal_wait 调用数，避免误回收等待中的终端。 */
  waiters: number
  lastFlushAt: number
  lastPasswordCheckKey: string | null
  quietTimer: NodeJS.Timeout | null
  quietSeq: number // bumped by each output, so a password check that output overtook is dropped
}

/**
 * The terminal's foreground process as a title, or null when it cannot be read. Linux reports
 * argv[0], which may be a path or "-bash"; macOS reports the short process name.
 */
function foregroundName(pty: PtyProcess | null): string | null {
  let raw: unknown
  try {
    raw = pty?.process
  } catch {
    return null
  }
  if (typeof raw !== 'string') return null
  return (raw.split(/[\\/]/).pop() ?? '').replace(/^-/, '')
}

/**
 * Windows shells title the console with their executable's path, often behind a prefix such as
 * "Administrator: "; the tab shows the program's name instead, as it does on macOS and Linux.
 */
function programTitle(title: string): string {
  return /(?:^|[\\/]|:\s+)([^\\/:]+)\.exe$/i.exec(title)?.[1] ?? title
}

/** Owns every pty: spawning, output batching, flow control, replay, titles and exit. */
export class TerminalManager {
  // A killed shell can outlive its tab. Keep the lease until the actual PTY exit.
  private readonly layerPtys = new Map<PtyProcess, string>()
  privateLayer(id: string): boolean {
    const info = this.terminals.get(id)?.info
    return !!info && this.options.projects.managed(info.projectPath)
  }

  private readonly restarts = new Map<string, Promise<TerminalInfo>>()
  private readonly terminals = new Map<string, Terminal>()
  private shellPath: string | null = null
  /** 按当前 shellPath 缓存已解析的 Shell 规格，避免重复扫 PATH 与 Windows 别名探测。 */
  private resolvedShell: Promise<ShellSpec> | null = null
  /** 串行化 agentRun 请求，防止并发调用绕过会话/全局 Agent 终端限额。 */
  private agentRunTail: Promise<void> = Promise.resolve()
  private authCommands = new Set<string>()
  private proxy: ProxySettings = { mode: 'environment' }
  private windowsBusyTimer: NodeJS.Timeout | null = null
  private windowsBusyInFlight = false
  private windowsBusyDue = 0
  private spawnPty: Promise<PtySpawn> | null = null
  private readonly findOnPath: FindOnPath
  // Who uses each terminal an agent started, by terminal id, for the owner's running turn.
  private readonly controls: SurfaceControls

  constructor(private readonly options: TerminalManagerOptions) {
    this.findOnPath =
      options.findOnPath ?? pathLookup(options.env, options.platform, { log: options.log })
    this.controls = new SurfaceControls({
      changed: (id) => {
        const terminal = this.terminals.get(id)
        if (terminal) this.options.sink.info(this.view(terminal))
      },
      handedBack: (id, durationMs) => {
        const terminal = this.terminals.get(id)
        const sessionId = terminal ? sessionOf(terminal) : null
        if (sessionId) this.options.handedBack?.(sessionId, durationMs)
      },
      now: options.now,
    })
  }

  /** Loads node-pty ahead of the first terminal; resolves to why it cannot load, or null. */
  async warmUp(): Promise<string | null> {
    try {
      await this.loadPty()
      return null
    } catch (error) {
      return error instanceof TerminalError ? error.log : (error as Error).message
    }
  }

  setShellPath(shellPath: string | null): void {
    if (this.shellPath === shellPath) return
    this.shellPath = shellPath
    this.resolvedShell = null
  }

  /** 解析并缓存当前配置对应的默认 Shell，避免每次开新终端重复探测 PATH。 */
  private resolveShellSpec(): Promise<ShellSpec> {
    if (!this.resolvedShell) {
      const pending = resolveShell(
        this.options.platform,
        this.options.env,
        this.shellPath,
        this.findOnPath,
        this.options.log,
      ).catch((error: unknown) => {
        if (this.resolvedShell === pending) this.resolvedShell = null
        throw error
      })
      this.resolvedShell = pending
    }
    return this.resolvedShell
  }

  setAuthCommands(commands: string[]): void {
    this.authCommands = new Set(commands)
  }

  /** 更新 Tutti 代理设置，供后续创建的 Agent 登录终端透传环境变量。 */
  setProxy(proxy: ProxySettings): void {
    this.proxy = proxy
  }

  create(port: string, params: TerminalParams<'terminals.create'>): Promise<TerminalInfo> {
    return this.open(params, port, null)
  }

  private async requireProject(path: string): Promise<ProjectMatch> {
    const project = await this.options.projects.match(path)
    if (!project) throw new TerminalError('restricted', t('terminal.unknownProject'))
    return project
  }

  /**
   * Starts a terminal for a window's or device's port, or for an agent when `owner` is set, with
   * the name the agent gave it and the command it runs as its first title.
   */
  private async open(
    params: TerminalParams<'terminals.create'>,
    port: string | null,
    owner: TerminalInfo['owner'],
    naming: {
      name?: string | null
      namedBy?: 'user' | 'agent' | null
      title?: string
      autoRun?: boolean
    } = {},
    matchedProject?: ProjectMatch,
  ): Promise<TerminalInfo> {
    const project = matchedProject ?? (await this.requireProject(params.projectPath))
    const cwd =
      params.folder === undefined
        ? project.cwd
        : await this.options.projects.folderIn(project, params.folder)
    if (cwd === null) {
      throw new TerminalError('restricted', t('terminal.outsideProject'))
    }
    const shell = await this.resolveShellSpec()
    const authCommand =
      owner === null && Boolean(params.command?.run && this.authCommands.has(params.command.text))
    const now = this.now()
    const terminal: Terminal = {
      info: {
        id: randomUUID(),
        projectPath: project.projectPath,
        sessionId: params.sessionId ?? null,
        shell: shell.name,
        title: naming.title || shell.name,
        name: naming.name ?? null,
        namedBy: naming.name ? (naming.namedBy ?? 'agent') : null,
        busy: false,
        exitCode: null,
        createdAt: Date.now(),
        owner,
        agentAllowed: false,
        control: { kind: 'idle' },
        waiting: null,
        localUrl: null,
      },
      cwd,
      shell,
      cols: params.cols,
      rows: params.rows,
      pty: null,
      generation: 0,
      replay: new ReplayBuffer(),
      flow: new FlowControl(),
      devices: new DeviceFlow(),
      scanner: new OutputScanner(),
      dsr: new TerminalDsrResponder(),
      ports: new Set(port === null ? [] : [port]),
      pending: '',
      batchTimer: null,
      titleTimer: null,
      shellProcess: null,
      program: null,
      command: params.command ?? null,
      agentCommand: owner !== null && params.command !== undefined,
      autoRun: (owner !== null || naming.autoRun === true) && params.command !== undefined,
      authCommand,
      windowsWatch: null,
      readyTimer: null,
      readyLimit: null,
      typed: null,
      tail: '',
      lastOutputAt: now,
      lastUsedAt: now,
      commandTypedAt: null,
      commandCompleted: false,
      waiters: 0,
      lastFlushAt: 0,
      lastPasswordCheckKey: null,
      quietTimer: null,
      quietSeq: 0,
    }
    await this.spawn(terminal)
    this.terminals.set(terminal.info.id, terminal)
    this.options.sink.info(this.view(terminal))
    return this.view(terminal)
  }

  async list(projectPath?: string): Promise<TerminalInfo[]> {
    const all = [...this.terminals.values()].map((terminal) => this.view(terminal))
    if (projectPath === undefined) return all
    const project = await this.options.projects.match(projectPath)
    return project ? all.filter((info) => info.projectPath === project.projectPath) : []
  }

  /** Hands the project's terminals that belong to no session yet to `sessionId`. */
  async assign(projectPath: string, sessionId: string): Promise<void> {
    if (!this.options.projects.compatible(projectPath, sessionId))
      throw new TerminalError('restricted', t('terminal.unknownProject'))
    const project = await this.options.projects.match(projectPath)
    if (!project) return
    for (const terminal of this.terminals.values()) {
      if (terminal.info.projectPath !== project.projectPath || terminal.info.sessionId !== null) {
        continue
      }
      terminal.info.sessionId = sessionId
      this.options.sink.info(this.view(terminal))
    }
  }

  /** Ends the terminals of sessions that were archived or deleted. */
  endSessions(sessionIds: readonly string[]): void {
    const ended = new Set(sessionIds)
    for (const terminal of [...this.terminals.values()]) {
      if (terminal.info.sessionId !== null && ended.has(terminal.info.sessionId)) {
        this.kill(terminal.info.id)
      }
    }
  }

  /** The output so far, and from now on the terminal's data events, for `port`. */
  attach(port: string, id: string): { replay: string } {
    const terminal = this.get(id)
    terminal.lastUsedAt = this.now()
    this.flush(terminal)
    terminal.ports.add(port)
    if (this.isDevice(port)) terminal.devices.reset(port)
    return { replay: terminal.replay.snapshot() }
  }

  /** 取消指定端口对单个终端的订阅并释放流控水位，供前端离屏 xterm 回收时调用。 */
  detachTerminal(port: string, id: string): void {
    const terminal = this.terminals.get(id)
    if (!terminal || !terminal.ports.delete(port)) return
    terminal.devices.removePort(port)
    this.applyFlow(terminal, terminal.flow.removePort(port))
  }

  /**
   * A window's or device's keys: while an agent's turn uses the terminal, only Ctrl+C goes in, and
   * a password its program waits for, which only the user can type.
   */
  input(id: string, data: string): void {
    const terminal = this.get(id)
    if (this.controls.holdsInput(id) && data !== CTRL_C && terminal.info.waiting !== 'password') {
      return
    }
    terminal.lastUsedAt = this.now()
    // User input may trigger a fresh password prompt with identical text (e.g. wrong password retry).
    terminal.lastPasswordCheckKey = null
    terminal.pty?.write(data)
  }

  /** The user's Take over; false when no agent's turn uses the terminal. */
  takeOver(id: string): boolean {
    this.get(id)
    return this.controls.takeOver(id)
  }

  /** The user's Hand back: the agent's waiting calls go on. */
  handBack(id: string): boolean {
    this.get(id)
    return this.controls.handBack(id)
  }

  /** The turn of `sessionId` ended, or every turn when null: its terminals are nobody's now. */
  turnEnded(sessionId: string | null): void {
    for (const id of this.controls.keys()) {
      const terminal = this.terminals.get(id)
      if (sessionId === null || !terminal || sessionOf(terminal) === sessionId) {
        this.controls.turnEnded(id)
      }
    }
  }

  /**
   * An agent's tool call. It reaches the terminals its own session started and those of its session
   * the user allowed it, and comes only over main's control channel, never from a window's or
   * device's port. A terminal of the user's it may not use yet answers `ask`.
   */
  async agentCall(call: TerminalCall): Promise<TerminalCallAnswer> {
    try {
      switch (call.kind) {
        case 'workspaceIdle': {
          const projects = this.options.projects
          const expected =
            call.inspect === true
              ? projects.mountedFor(call.folder, call.sessionId)
              : projects.revoked(call.folder)
          if (!expected || [...this.layerPtys.values()].includes(call.folder))
            return failure('restricted', t('terminal.unknownProject'))
          return { result: { kind: 'closed' } }
        }
        case 'run':
          return await this.agentRun(call)
        case 'reply':
          return await this.replyRun(call)
        case 'script':
          return await this.scriptRun(call)
        case 'wait':
          return await this.agentWait(call)
        case 'list':
          return { result: { kind: 'list', terminals: this.sessionTerminals(call.sessionId) } }
        case 'allow':
          return { result: { kind: 'terminal', terminal: this.allow(call) } }
        case 'asking':
          return { result: { kind: 'terminal', terminal: this.asking(call) } }
        case 'rename':
          return { result: this.agentRename(call) }
        case 'read': {
          const terminal = this.owned(call.sessionId, call.terminalId)
          terminal.lastUsedAt = this.now()
          this.flush(terminal)
          const output = plainTail(terminal.replay.snapshot(), call.lines)
          return { result: { kind: 'output', terminal: agentView(terminal), output } }
        }
        case 'input': {
          if (AGENT_CONTROL.test(call.text)) {
            return failure('failed', 'The text must not contain control characters')
          }
          const data = call.enter ? `${call.text}\r` : call.text
          return await this.agentAct(call, (terminal) => {
            if (!terminal.pty) throw new TerminalError('internal', t('terminal.shellExited'))
            terminal.lastUsedAt = this.now()
            if (call.enter) {
              terminal.commandTypedAt = this.now()
              terminal.commandCompleted = false
            }
            terminal.pty.write(data)
            return { kind: 'terminal', terminal: agentView(terminal) }
          })
        }
        case 'stop':
          return await this.agentAct(call, (terminal) => {
            terminal.lastUsedAt = this.now()
            if (call.close) {
              this.kill(terminal.info.id)
              return { kind: 'closed' }
            }
            terminal.pty?.write(CTRL_C)
            return { kind: 'terminal', terminal: agentView(terminal) }
          })
      }
    } catch (error) {
      if (error instanceof AskFirst) {
        return { result: { kind: 'ask', terminal: agentView(error.terminal) } }
      }
      const code = error instanceof TerminalError ? error.code : null
      return failure(
        code === 'restricted' || code === 'not_found' ? code : 'failed',
        (error as Error).message,
      )
    }
  }

  /** The terminals of `sessionId`, oldest first, as its agent sees them. */
  private sessionTerminals(sessionId: string): AgentTerminal[] {
    return [...this.terminals.values()]
      .filter((terminal) => sessionOf(terminal) === sessionId)
      .sort((a, b) => a.info.createdAt - b.info.createdAt)
      .map(agentView)
  }

  /**
   * Gives or takes back the agent the use of one of its session's terminals the user opened. An
   * agent's own terminal needs no allow, so it is left as it is.
   */
  private allow(call: Extract<TerminalCall, { kind: 'allow' }>): AgentTerminal {
    const terminal = this.terminals.get(call.terminalId)
    if (!terminal || sessionOf(terminal) !== call.sessionId) {
      throw new TerminalError('not_found', t('terminal.noSuchTerminal', { id: call.terminalId }))
    }
    const { info } = terminal
    if (info.owner === null && (info.agentAllowed !== call.allowed || info.agentAsks)) {
      info.agentAllowed = call.allowed
      delete info.agentAsks
      // Taken back while the agent's turn uses it: the user has it again at once.
      if (!call.allowed) this.controls.turnEnded(info.id)
      this.options.sink.info(this.view(terminal))
    }
    return agentView(terminal)
  }

  /**
   * An agent names a tab of its session. A name the user gave, or a terminal of theirs the agent may
   * not use yet, is theirs to change: that answers `ask` unless the call says they agreed.
   */
  private agentRename(
    call: Extract<TerminalCall, { kind: 'rename' }>,
  ): Extract<TerminalCallAnswer, { result: unknown }>['result'] {
    const terminal = this.terminals.get(call.terminalId)
    if (!terminal || sessionOf(terminal) !== call.sessionId) {
      throw new TerminalError('not_found', t('terminal.noSuchTerminal', { id: call.terminalId }))
    }
    const { info } = terminal
    const theirs = info.namedBy === 'user' || (info.owner === null && !info.agentAllowed)
    if (theirs && !call.asked) return { kind: 'ask', terminal: agentView(terminal) }
    this.setName(terminal, call.name, 'agent')
    return { kind: 'terminal', terminal: agentView(terminal) }
  }

  /** The user names a tab from any window or device; an empty name goes back to its title. */
  rename(id: string, name: string): TerminalInfo {
    const terminal = this.get(id)
    this.setName(terminal, name, 'user')
    return this.view(terminal)
  }

  private setName(terminal: Terminal, given: string, by: 'user' | 'agent'): void {
    const named = terminalName(given)
    if ('problem' in named) throw new TerminalError('invalid_params', named.problem)
    const { info } = terminal
    const namedBy = named.name === null ? null : by
    if (info.name === named.name && info.namedBy === namedBy) return
    info.name = named.name
    info.namedBy = namedBy
    this.options.sink.info(this.view(terminal))
  }

  /** Marks a terminal of the user's while a card asks whether the agent may use it. */
  private asking(call: Extract<TerminalCall, { kind: 'asking' }>): AgentTerminal {
    const terminal = this.terminals.get(call.terminalId)
    if (!terminal || sessionOf(terminal) !== call.sessionId) {
      throw new TerminalError('not_found', t('terminal.noSuchTerminal', { id: call.terminalId }))
    }
    const { info } = terminal
    if (info.owner === null && !!info.agentAsks !== call.asking) {
      if (call.asking) info.agentAsks = true
      else delete info.agentAsks
      this.options.sink.info(this.view(terminal))
    }
    return agentView(terminal)
  }

  /** 串行调度会创建新终端的 terminal_run，防止并发调用同时绕过会话/全局上限；显式复用已有终端不阻塞队列。 */
  private async agentRun(
    call: Extract<TerminalCall, { kind: 'run' }>,
  ): Promise<TerminalCallAnswer> {
    if (call.command.length === 0 || AGENT_CONTROL.test(call.command)) {
      return failure('failed', 'The command must be one line without control characters')
    }
    const named = terminalName(call.name ?? '')
    if ('problem' in named) return failure('failed', named.problem)
    if (call.terminalId) {
      return this.agentRunInExisting(call, call.terminalId, named.name)
    }
    for (;;) {
      const project = await this.requireProject(call.folder)
      const run = this.agentRunTail.then(() => this.runAgentCommand(call, named.name, project))
      this.agentRunTail = run.then(
        () => undefined,
        () => undefined,
      )
      const answer = await run
      if (answer !== null) return answer
    }
  }

  private async runAgentCommand(
    call: Extract<TerminalCall, { kind: 'run' }>,
    name: string | null,
    project: ProjectMatch,
  ): Promise<TerminalCallAnswer | null> {
    const maxSession = this.options.maxSessionAgentTerminals ?? MAX_SESSION_AGENT_TERMINALS
    const maxTotal = this.options.maxTotalAgentTerminals ?? MAX_TOTAL_AGENT_TERMINALS
    const sessionAgents = this.agentTerminals(call.sessionId)
    const allAgents = this.agentTerminals()

    // 仅在会话已有 Agent 终端或全局达到上限时按需采样 Windows 进程表，平时零额外开销。
    let winProcesses =
      this.options.platform === 'win32' &&
      this.options.windowsProcesses &&
      (sessionAgents.length > 0 || allAgents.length >= maxTotal)
        ? await this.windowsSnapshot()
        : undefined

    if (!this.options.projects.isCurrent(project)) return null

    // 顺手释放同会话内已经跑完命令回到提示符的旧 Agent 终端接管态，避免整排挂着运行动效。
    for (const candidate of sessionAgents) {
      if (this.isTerminalIdle(candidate, winProcesses, 'release')) {
        this.releaseIdleAgentControl(candidate)
      }
    }

    // 1. 优先自动复用同会话、同目录、名称兼容且已确认空闲的 Agent 终端，避免短命令连发刷屏。
    const reusable = sessionAgents
      .filter(
        (candidate) =>
          candidate.cwd === project.cwd &&
          candidate.info.namedBy !== 'user' &&
          candidate.info.name === name &&
          this.isTerminalIdle(candidate, winProcesses, 'select'),
      )
      .sort((a, b) => b.lastUsedAt - a.lastUsedAt)[0]
    if (reusable) {
      const { id } = reusable.info
      const pty = reusable.pty
      const end = await this.controls.begin(id, { deadline: this.now() + CONTROL_WAIT_MS })
      try {
        if (this.options.platform === 'win32') winProcesses = await this.windowsSnapshot()
        if (
          this.options.projects.isCurrent(project) &&
          this.terminals.get(id) === reusable &&
          reusable.pty === pty &&
          reusable.info.namedBy !== 'user' &&
          reusable.info.name === name &&
          this.isTerminalIdle(reusable, winProcesses, 'acquired')
        ) {
          return { result: this.executeInExistingTerminal(reusable, call.command, name) }
        }
      } finally {
        end()
      }
      // No command went in. Leave the original terminal available for the user's keys.
      this.releaseIdleAgentControl(reusable)
      if (!this.options.projects.isCurrent(project)) return null
    }

    // 2. 新建前检查单会话 Agent 终端上限：优先按 LRU 回收已退出或空闲的 Agent 终端。
    const liveSessionAgents = this.agentTerminals(call.sessionId)
    if (liveSessionAgents.length >= maxSession) {
      const evicted = this.evictIdleAgentTerminals(
        liveSessionAgents,
        liveSessionAgents.length - maxSession + 1,
        winProcesses,
        call.sessionId,
      )
      if (liveSessionAgents.length - evicted >= maxSession) {
        return failure(
          'failed',
          `This session already has ${maxSession} active agent terminals. Reuse an existing terminal with terminalId or close an unneeded one with terminal_stop (close: true) first.`,
        )
      }
    }

    // 3. 检查全局 Agent 终端上限：优先回收其他会话的空闲/已退出 Agent 终端，再考虑当前会话。
    const liveAllAgents = this.agentTerminals()
    if (liveAllAgents.length >= maxTotal) {
      const evicted = this.evictIdleAgentTerminals(
        liveAllAgents,
        liveAllAgents.length - maxTotal + 1,
        winProcesses,
        call.sessionId,
      )
      if (liveAllAgents.length - evicted >= maxTotal) {
        return failure(
          'failed',
          `Tutti already has ${maxTotal} active agent terminals across sessions. Close an unneeded terminal with terminal_stop (close: true) before opening another.`,
        )
      }
    }

    const info = await this.open(
      {
        projectPath: call.folder,
        sessionId: call.sessionId,
        cols: 100,
        rows: 24,
        command: { text: call.command, run: true },
      },
      null,
      { agentId: call.agentId, sessionId: call.sessionId },
      { name, title: typedTitle(call.command) },
      project,
    )
    // A new terminal is the turn's from the start, so the user's first keys are held back too.
    const end = await this.controls.begin(info.id, { deadline: this.now() + CONTROL_WAIT_MS })
    end()
    return { result: { kind: 'terminal', terminal: agentView(this.get(info.id)) } }
  }

  /** 在调用方显式指定的已有空闲终端中执行命令，保持权限与接管等待语义一致。 */
  private async agentRunInExisting(
    call: Extract<TerminalCall, { kind: 'run' }>,
    terminalId: string,
    name: string | null,
  ): Promise<TerminalCallAnswer> {
    const target = this.owned(call.sessionId, terminalId)
    const processes = this.options.platform === 'win32' ? await this.windowsSnapshot() : undefined
    const problem = this.existingRunProblem(target, call.readOnly, processes)
    if (problem) return problem
    return this.agentAct({ ...call, terminalId }, (terminal) =>
      this.executeInExistingTerminal(terminal, call.command, name),
    )
  }

  private async windowsSnapshot(): Promise<readonly WindowsProcess[] | null> {
    try {
      return (await this.options.windowsProcesses?.()) ?? null
    } catch {
      return null
    }
  }

  private existingRunProblem(
    target: Terminal,
    readOnly: boolean | undefined,
    processes: readonly WindowsProcess[] | null | undefined,
  ): TerminalCallAnswer | null {
    const terminalId = target.info.id
    if (readOnly && target.info.owner === null) {
      return failure(
        'not_allowed',
        "The session plans, so it may only read the user's terminal, not run commands in it",
      )
    }
    if (!target.pty || target.info.exitCode !== null) {
      return failure(
        'failed',
        `Terminal ${terminalId} has exited. Close it with terminal_stop (close: true) or omit terminalId to open a new terminal.`,
      )
    }
    if (target.command !== null) {
      return failure(
        'failed',
        `Terminal ${terminalId} is still starting its previous command. Wait for it or omit terminalId to open another terminal.`,
      )
    }
    if (this.options.platform !== 'win32') this.refreshInfo(target)
    const busy = processes ? hasRunningChildProcess(target.pty.pid, processes) : target.info.busy
    if (busy) {
      return failure(
        'failed',
        `Terminal ${terminalId} is still running "${target.info.title}". Stop it first, pass another terminalId, or omit terminalId to open a new terminal.`,
      )
    }
    return null
  }

  private executeInExistingTerminal(
    terminal: Terminal,
    command: string,
    name: string | null,
  ): Extract<TerminalCallAnswer, { result: unknown }>['result'] {
    terminal.lastUsedAt = this.now()
    this.commandStarted(terminal)
    terminal.lastPasswordCheckKey = null
    terminal.info.title = typedTitle(command)
    if (name !== null && terminal.info.namedBy !== 'user') {
      terminal.info.name = name
      terminal.info.namedBy = 'agent'
    }
    terminal.pty!.write(`${command}\r`)
    this.options.sink.info(this.view(terminal))
    return { kind: 'terminal', terminal: agentView(terminal), reused: true }
  }

  /** 是否是由 Agent 工具直接打开的终端（不含用户自开终端及回复代码块运行终端）。 */
  private isAgentOwned(terminal: Terminal): boolean {
    return terminal.info.owner !== null && !terminal.info.owner.fromReply
  }

  /** 返回指定会话或全局范围内所有由 Agent 工具打开的终端。 */
  private agentTerminals(sessionId?: string): Terminal[] {
    const out: Terminal[] = []
    for (const terminal of this.terminals.values()) {
      if (!this.isAgentOwned(terminal)) continue
      if (sessionId !== undefined && sessionOf(terminal) !== sessionId) continue
      out.push(terminal)
    }
    return out
  }

  /** 判断终端是否处于空闲（可安全自动复用或超限回收），绝不干扰运行中、等待中或用户接管的终端。 */
  private isTerminalIdle(
    terminal: Terminal,
    winProcesses: readonly WindowsProcess[] | null | undefined,
    purpose: 'release' | 'select' | 'acquired',
  ): boolean {
    if (terminal.command !== null || terminal.info.waiting !== null || terminal.waiters > 0) {
      return false
    }
    const control = this.controls.state(terminal.info.id)
    if (purpose === 'acquired') {
      if (control.kind !== 'agent' || !control.acting) return false
    } else if (
      control.kind === 'you' ||
      control.kind === 'asks' ||
      (control.kind === 'agent' && control.acting)
    ) {
      return false
    }
    if (terminal.info.exitCode !== null || !terminal.pty) {
      return purpose === 'release'
    }
    const now = this.now()
    const quietLongEnough =
      terminal.commandTypedAt !== null &&
      now - terminal.commandTypedAt >= IDLE_AFTER_MS &&
      now - terminal.lastOutputAt >= IDLE_AFTER_MS

    if (this.options.platform !== 'win32') {
      this.refreshInfo(terminal)
      if (terminal.info.busy) return false
      return terminal.commandCompleted || quietLongEnough
    }
    if (winProcesses) {
      if (hasRunningChildProcess(terminal.pty.pid, winProcesses)) return false
      return (
        terminal.commandCompleted ||
        (terminal.commandTypedAt !== null && now - terminal.commandTypedAt >= IDLE_AFTER_MS)
      )
    }
    // Windows 下缺少进程快照时严禁盲目自动复用，仅在超限回收且已持续静默时保守放行。
    if (purpose !== 'release') return false
    return !terminal.info.busy && quietLongEnough
  }

  /** 按“非当前会话 > 已退出 > 已确认空闲 > 最久未使用”优先级回收至多 `needed` 个空闲 Agent 终端。 */
  private evictIdleAgentTerminals(
    candidates: readonly Terminal[],
    needed: number,
    winProcesses: readonly WindowsProcess[] | null | undefined,
    preferKeepSessionId: string,
  ): number {
    if (needed <= 0) return 0
    const victims = candidates
      .filter((terminal) => this.isTerminalIdle(terminal, winProcesses, 'release'))
      .sort((a, b) => {
        const aOther = sessionOf(a) !== preferKeepSessionId ? 0 : 1
        const bOther = sessionOf(b) !== preferKeepSessionId ? 0 : 1
        if (aOther !== bOther) return aOther - bOther
        const aExited = a.info.exitCode !== null ? 0 : 1
        const bExited = b.info.exitCode !== null ? 0 : 1
        if (aExited !== bExited) return aExited - bExited
        const aDone = a.commandCompleted ? 0 : 1
        const bDone = b.commandCompleted ? 0 : 1
        if (aDone !== bDone) return aDone - bDone
        return a.lastUsedAt - b.lastUsedAt
      })
    let evicted = 0
    for (const victim of victims) {
      if (evicted >= needed) break
      if (!this.terminals.has(victim.info.id)) continue
      this.kill(victim.info.id)
      evicted += 1
    }
    return evicted
  }

  /** 当 Agent 终端命令已结束且当前无用户接管/无进行中工具调用时，释放其橙色接管态。 */
  private releaseIdleAgentControl(terminal: Terminal): boolean {
    if (!this.isAgentOwned(terminal)) return false
    if (terminal.info.waiting !== null || terminal.command !== null) return false
    const control = this.controls.state(terminal.info.id)
    if (control.kind !== 'agent' || control.acting) return false
    this.controls.turnEnded(terminal.info.id)
    return true
  }

  /**
   * The user's Run on a code block of the agent's reply: the terminal is the agent's, for its tools
   * to follow, but no turn uses it, so the user's keys go in. A block of several lines goes in one
   * bracketed paste, so a prompt on the way cannot read the lines after it as its answer.
   */
  private async replyRun(
    call: Extract<TerminalCall, { kind: 'reply' }>,
  ): Promise<TerminalCallAnswer> {
    const problem = replyCommandProblem(call.command)
    if (problem) {
      const why = t(`terminal.blockProblem.${problem}`)
      return failure('failed', t('terminal.blockCannotRun', { problem: why }))
    }
    const command = call.command.replace(/\r?\n$/, '')
    const info = await this.open(
      {
        projectPath: call.folder,
        sessionId: call.sessionId,
        cols: 100,
        rows: 24,
        command: { text: command, run: true },
      },
      null,
      { agentId: call.agentId, sessionId: call.sessionId, fromReply: true },
      { title: typedTitle(command) },
    )
    return this.blockTyped(info.id)
  }

  /**
   * 用户一键执行已持久化的项目脚本：打开属于用户自身的普通终端标签（`owner: null`），
   * 不附带 Agent 接管态，标签显示脚本名，并沿用 bracketed paste 安全执行多行命令。
   */
  private async scriptRun(
    call: Extract<TerminalCall, { kind: 'script' }>,
  ): Promise<TerminalCallAnswer> {
    const problem = projectScriptCommandProblem(call.command)
    if (problem) {
      const why = t(`terminal.blockProblem.${problem}`)
      return failure('failed', t('terminal.blockCannotRun', { problem: why }))
    }
    const command = call.command.replace(/\r?\n$/, '')
    const rawName = call.name.trim().slice(0, MAX_TERMINAL_NAME)
    const checkedName = terminalName(rawName)
    const tabName = 'problem' in checkedName ? null : checkedName.name
    const info = await this.open(
      {
        projectPath: call.folder,
        sessionId: call.sessionId,
        cols: 100,
        rows: 24,
        command: { text: command, run: true },
      },
      null,
      null,
      {
        name: tabName,
        namedBy: tabName ? 'user' : null,
        title: typedTitle(command),
        autoRun: true,
      },
    )
    return this.blockTyped(info.id)
  }

  private async blockTyped(id: string): Promise<TerminalCallAnswer> {
    const terminal = this.get(id)
    const generation = terminal.generation
    const typed = await new Promise<boolean>((resolve) => {
      if (!terminal.command) resolve(terminal.pty !== null)
      else terminal.typed = resolve
    })
    if (terminal.generation !== generation) {
      return failure('stopped', t('terminal.terminalGone', { id }))
    }
    if (!typed) {
      this.kill(id)
      return failure('failed', t('terminal.noBracketedPaste'))
    }
    return { result: { kind: 'terminal', terminal: agentView(this.get(id)) } }
  }

  /**
   * Waits on a terminal the session reaches until its command ends, it waits for a password or its
   * output stays quiet, at most TERMINAL_WAIT_MS, and answers its output then and why.
   */
  private async agentWait(
    call: Extract<TerminalCall, { kind: 'wait' }>,
  ): Promise<TerminalCallAnswer> {
    const started = this.now()
    let sawBusy = false
    let reason: TerminalWaitReason
    let tracked: Terminal | null = null
    try {
      for (;;) {
        const terminal = this.owned(call.sessionId, call.terminalId)
        if (tracked !== terminal) {
          if (tracked) tracked.waiters = Math.max(0, tracked.waiters - 1)
          tracked = terminal
          tracked.waiters += 1
          if (terminal.windowsWatch) this.scheduleWindowsBusyPoll(false)
        }
        terminal.lastUsedAt = this.now()
        const { info } = terminal
        const now = this.now()
        sawBusy ||= info.busy
        if (info.exitCode !== null) reason = 'exited'
        else if (info.waiting === 'password') reason = 'password'
        else if (sawBusy && !info.busy) reason = 'ended'
        else if (
          this.options.platform !== 'win32' &&
          !sawBusy &&
          !terminal.command &&
          now - started >= IDLE_AFTER_MS &&
          now - terminal.lastOutputAt >= IDLE_AFTER_MS
        ) {
          reason = 'idle'
        } else if (
          now - started >= TERMINAL_QUIET_MS &&
          now - terminal.lastOutputAt >= TERMINAL_QUIET_MS
        ) {
          reason = 'quiet'
        } else if (now - started >= TERMINAL_WAIT_MS) reason = 'timeout'
        else {
          await new Promise((resolve) => setTimeout(resolve, WAIT_POLL_MS))
          continue
        }
        if (reason === 'ended' || reason === 'idle') {
          terminal.commandCompleted = true
          this.releaseIdleAgentControl(terminal)
        }
        this.flush(terminal)
        const output = plainTail(terminal.replay.snapshot(), call.lines)
        return { result: { kind: 'output', terminal: agentView(terminal), output, reason } }
      }
    } finally {
      if (tracked) tracked.waiters = Math.max(0, tracked.waiters - 1)
    }
  }

  /**
   * Acts on an agent's own terminal once the user does not hold it, or answers `held`; while its
   * program waits for a password the user types, the call waits too, or answers `password`, unless
   * the user lets agents type passwords.
   */
  private async agentAct(
    call: {
      kind: 'input' | 'stop' | 'run'
      sessionId: string
      terminalId: string
      readOnly?: boolean
      passwords?: boolean
    },
    act: (terminal: Terminal) => Extract<TerminalCallAnswer, { result: unknown }>['result'],
  ): Promise<TerminalCallAnswer> {
    const { sessionId, terminalId: id } = call
    const original = this.owned(sessionId, id)
    const { generation } = original
    if (call.readOnly && original.info.owner === null) {
      return failure(
        'not_allowed',
        "The session plans, so it may only read the user's terminal, not type into or stop it",
      )
    }
    const deadline = this.now() + CONTROL_WAIT_MS
    while (!call.passwords && this.terminals.get(id)?.info.waiting === 'password') {
      if (this.now() >= deadline) return { result: { kind: 'password' } }
      await new Promise((resolve) => setTimeout(resolve, WAIT_POLL_MS))
    }
    this.owned(sessionId, id)
    let end: () => void
    try {
      end = await this.controls.begin(id, { deadline })
    } catch (error) {
      if (!(error instanceof ControlWait)) throw error
      if (error.reason === 'held' || error.reason === 'asking') return { result: { kind: 'held' } }
      return failure('stopped', 'The turn ended before the user handed the terminal back')
    }
    try {
      // While control was with the user they could have started another foreground program.
      const processes =
        call.kind === 'run' && this.options.platform === 'win32'
          ? await this.windowsSnapshot()
          : undefined
      const target = this.owned(sessionId, id)
      if (target !== original || target.generation !== generation) {
        return failure('not_found', t('terminal.terminalGone', { id }))
      }
      if (call.kind === 'run') {
        const problem = this.existingRunProblem(target, call.readOnly, processes)
        if (problem) return problem
      }
      if (!this.controls.holdsInput(id)) return { result: { kind: 'held' } }
      if (!call.passwords && target.info.waiting === 'password') {
        return { result: { kind: 'password' } }
      }
      return { result: act(target) }
    } finally {
      end()
    }
  }

  /**
   * A terminal `sessionId`'s agent may use: one it started, or one of its session the user allowed
   * it. One of its session's the user has not allowed yet throws AskFirst; any other reads as
   * missing.
   */
  private owned(sessionId: string, id: string): Terminal {
    const terminal = this.terminals.get(id)
    if (!terminal || sessionOf(terminal) !== sessionId) {
      throw new TerminalError('not_found', t('terminal.noSuchTerminal', { id }))
    }
    if (terminal.info.owner === null && !terminal.info.agentAllowed) throw new AskFirst(terminal)
    return terminal
  }

  private now(): number {
    return this.options.now?.() ?? Date.now()
  }

  /** The terminal's info as clients see it, with who uses it now. */
  private view(terminal: Terminal): TerminalInfo {
    return { ...terminal.info, control: this.controls.state(terminal.info.id) }
  }

  resize(id: string, cols: number, rows: number): void {
    const terminal = this.get(id)
    terminal.cols = cols
    terminal.rows = rows
    terminal.pty?.resize(cols, rows)
  }

  ack(port: string, id: string, chars: number): void {
    const terminal = this.get(id)
    if (!this.isDevice(port)) {
      this.applyFlow(terminal, terminal.flow.ack(port, chars))
      return
    }
    // Output still batched is not in the replay; it reaches the port as data once flushed.
    if (terminal.devices.ack(port, chars) && terminal.ports.has(port)) {
      this.options.sink.replay(id, port, terminal.replay.snapshot())
    }
  }

  kill(id: string): void {
    const terminal = this.get(id)
    this.stopWindowsBusyWatch(terminal)
    this.stopPty(terminal)
    this.terminals.delete(id)
    this.controls.forget(id)
    this.options.sink.removed(id)
  }

  async restart(id: string): Promise<TerminalInfo> {
    const previous = this.restarts.get(id)
    if (previous) return previous
    const terminal = this.get(id)
    const job = this.restartShell(terminal).finally(() => this.restarts.delete(id))
    this.restarts.set(id, job)
    return job
  }

  private async restartShell(terminal: Terminal): Promise<TerminalInfo> {
    const { id, exitCode } = terminal.info
    const generation = terminal.generation
    const shell = await this.resolveShellSpec()
    await this.loadPty()
    if (this.get(id) !== terminal || terminal.generation !== generation) {
      throw new TerminalError('not_found', t('terminal.terminalGone', { id }))
    }
    this.stopWindowsBusyWatch(terminal)
    this.stopPty(terminal)
    terminal.command = null
    terminal.shell = shell
    // The name the user or the agent gave the tab stays; the new shell has run nothing yet.
    Object.assign(terminal.info, {
      shell: terminal.shell.name,
      title: terminal.shell.name,
      busy: false,
      exitCode: null,
      owner: null,
      agentAllowed: false,
      waiting: null,
      localUrl: null,
    })
    delete terminal.info.agentAsks
    // The new shell is the user's: no agent started it, and the user allowed none to use it yet.
    this.controls.forget(id)
    terminal.agentCommand = false
    terminal.autoRun = false
    terminal.authCommand = false
    terminal.shellProcess = null
    terminal.program = null
    terminal.commandTypedAt = null
    terminal.commandCompleted = false
    terminal.lastUsedAt = this.now()
    terminal.lastFlushAt = 0
    terminal.lastPasswordCheckKey = null
    terminal.scanner.reset()
    terminal.dsr.reset()
    terminal.flow = new FlowControl()
    terminal.devices = new DeviceFlow()
    try {
      await this.spawn(terminal, terminal.generation)
    } catch (error) {
      if (this.terminals.get(id) === terminal) this.exited(terminal, exitCode ?? 1, undefined)
      throw error
    }
    if (this.get(id) !== terminal)
      throw new TerminalError('not_found', t('terminal.terminalGone', { id }))
    this.options.sink.info(this.view(terminal))
    return this.view(terminal)
  }

  /** A port went away: it no longer receives data or holds back a paused pty. */
  detach(port: string): void {
    for (const terminal of this.terminals.values()) {
      if (!terminal.ports.delete(port)) continue
      terminal.devices.removePort(port)
      this.applyFlow(terminal, terminal.flow.removePort(port))
    }
  }

  /** Terminals with a command or background child process running, for quit/restart confirmation. */
  async busy(options?: { excludePids?: readonly number[] }): Promise<BusyTerminal[]> {
    const live = [...this.terminals.values()].filter((terminal) => terminal.pty)
    if (live.length === 0) return []
    if (this.options.platform !== 'win32') {
      for (const terminal of live) this.refreshInfo(terminal)
      const processes = this.options.unixProcesses
        ? await Promise.resolve(this.options.unixProcesses()).catch(() => null)
        : null
      return collectUnixBusyTerminals(
        live
          .filter((terminal) => terminal.pty && this.terminals.has(terminal.info.id))
          .map((terminal) => ({
            id: terminal.info.id,
            projectPath: terminal.info.projectPath,
            title: terminal.info.title,
            busy: terminal.info.busy,
            shellPid: terminal.pty!.pid,
          })),
        processes,
        options?.excludePids,
      )
    }
    const processes = await this.windowsSnapshot()
    return live
      .filter((terminal) => {
        if (!terminal.pty || !this.terminals.has(terminal.info.id)) return false
        // If enumeration fails, fall back to known busy state rather than falsely treating an
        // idle shell at its prompt as busy (matching macOS and Linux semantics).
        return processes ? hasRunningChildProcess(terminal.pty.pid, processes) : terminal.info.busy
      })
      .map(({ info }) => ({ id: info.id, projectPath: info.projectPath, title: info.title }))
  }

  dispose(): void {
    if (this.windowsBusyTimer) {
      clearTimeout(this.windowsBusyTimer)
      this.windowsBusyTimer = null
    }
    for (const terminal of this.terminals.values()) {
      terminal.windowsWatch = null
      this.stopPty(terminal, true)
    }
    this.terminals.clear()
  }

  private isDevice(port: string): boolean {
    return this.options.isDevicePort?.(port) ?? false
  }

  private get(id: string): Terminal {
    const terminal = this.terminals.get(id)
    if (!terminal) throw new TerminalError('not_found', t('terminal.terminalGone', { id }))
    return terminal
  }

  private loadPty(): Promise<PtySpawn> {
    this.spawnPty ??= this.options.loadPty().catch((error: unknown) => {
      this.spawnPty = null
      const reason = (error as Error).message
      throw new TerminalError(
        'internal',
        t('terminal.unavailable', { reason }),
        tEnglish('terminal.unavailable', { reason }),
      )
    })
    return this.spawnPty
  }

  private async spawn(terminal: Terminal, expectedGeneration?: number): Promise<void> {
    const spawnPty = await this.loadPty()
    const { projects } = this.options
    const { projectPath, sessionId } = terminal.info
    if (projects.managed(projectPath) || projects.managedSession(sessionId)) {
      if (!(await projects.allowSpawn(projectPath, sessionId)) || projects.revoked(projectPath))
        throw new TerminalError('restricted', t('terminal.unknownProject'))
    }
    if (
      expectedGeneration !== undefined &&
      (expectedGeneration !== terminal.generation ||
        this.terminals.get(terminal.info.id) !== terminal)
    ) {
      throw new TerminalError('not_found', t('terminal.terminalGone', { id: terminal.info.id }))
    }
    const generation = ++terminal.generation
    let pty: PtyProcess
    try {
      const baseEnv = shellEnvironment(
        this.options.env,
        this.options.platform,
        this.options.appVersion,
      )
      const env = terminal.authCommand
        ? applyTerminalProxy(baseEnv, this.proxy, this.options.platform)
        : baseEnv
      pty = spawnPty(terminal.shell.file, terminal.shell.args, {
        name: 'xterm-256color',
        cols: terminal.cols,
        rows: terminal.rows,
        cwd: terminal.cwd,
        env,
      })
    } catch (error) {
      const params = { shell: terminal.shell.file, reason: (error as Error).message }
      throw new TerminalError(
        'internal',
        t('terminal.startFailed', params),
        tEnglish('terminal.startFailed', params),
      )
    }
    terminal.pty = pty
    if (projects.managed(projectPath)) this.layerPtys.set(pty, projectPath)
    pty.onData((data) => {
      if (terminal.generation === generation) this.receive(terminal, data)
    })
    pty.onExit(({ exitCode, signal }) => {
      this.layerPtys.delete(pty)
      if (terminal.generation === generation) this.exited(terminal, exitCode, signal)
    })
    if (terminal.command) {
      terminal.readyLimit = setTimeout(() => this.typeCommand(terminal), READY_LIMIT_MS)
    }
  }

  private receive(terminal: Terminal, data: string): void {
    // The first output comes from the shell once it runs, before anything typed can start a
    // command; the name in the foreground then is the shell's own (bash when /bin/sh is bash).
    if (terminal.shellProcess === null && this.options.platform !== 'win32') {
      terminal.shellProcess = foregroundName(terminal.pty) ?? ''
    }
    terminal.pending += data
    if (terminal.batchTimer !== null) return
    const elapsed = this.now() - terminal.lastFlushAt
    if (elapsed >= TERMINAL_FLOW.batchMs) {
      // Flush immediately after an idle gap so keystroke echo has zero batching latency;
      // continuous bursts arriving within the window coalesce into a single flush.
      this.flush(terminal)
    } else {
      terminal.batchTimer = setTimeout(
        () => this.flush(terminal),
        Math.max(1, TERMINAL_FLOW.batchMs - elapsed),
      )
    }
  }

  private flush(terminal: Terminal): void {
    if (terminal.batchTimer) clearTimeout(terminal.batchTimer)
    terminal.batchTimer = null
    const data = terminal.pending
    if (data.length === 0) return
    terminal.pending = ''
    terminal.lastFlushAt = this.now()
    terminal.replay.append(data)
    const prevUrl = terminal.scanner.localUrl
    terminal.scanner.scan(data)
    if (terminal.scanner.localUrl !== prevUrl) {
      terminal.info.localUrl = terminal.scanner.localUrl
      this.options.sink.info(this.view(terminal))
    }
    const dsrReplies = terminal.dsr.scan(data, terminal.rows, terminal.cols)
    if (
      dsrReplies.length > 0 &&
      terminal.ports.size === 0 &&
      terminal.pty &&
      terminal.info.exitCode === null
    ) {
      // 无前端 xterm 附着（headless 或已分离）时由 terminal-host 拦截并应答 DSR，防止交互式 CLI 永久阻塞。
      try {
        terminal.pty.write(dsrReplies.join(''))
      } catch {
        // PTY 并发关闭时安全忽略。
      }
    }
    this.outputArrived(terminal, data)
    if (terminal.ports.size > 0) {
      const windows: string[] = []
      const devices: string[] = []
      for (const port of terminal.ports) (this.isDevice(port) ? devices : windows).push(port)
      const receiving = [...windows, ...terminal.devices.sent(devices, data.length)]
      if (receiving.length > 0) this.options.sink.data(terminal.info.id, data, receiving)
      this.applyFlow(terminal, terminal.flow.sent(windows, data.length))
    }
    terminal.titleTimer ??= setTimeout(() => {
      terminal.titleTimer = null
      this.refreshInfo(terminal)
    }, TITLE_CHECK_MS)
    if (terminal.command) {
      if (terminal.readyTimer) clearTimeout(terminal.readyTimer)
      terminal.readyTimer = setTimeout(() => this.typeCommand(terminal), READY_QUIET_MS)
    }
  }

  /** New output answers any password prompt; once it stops, asks whether another waits. */
  private outputArrived(terminal: Terminal, data: string): void {
    terminal.tail = (terminal.tail + data).slice(-TAIL_CHARS)
    terminal.lastOutputAt = this.now()
    terminal.quietSeq++
    if (terminal.info.waiting !== null) {
      terminal.info.waiting = null
      this.options.sink.info(this.view(terminal))
    }
    if (terminal.quietTimer) clearTimeout(terminal.quietTimer)
    terminal.quietTimer = setTimeout(() => {
      terminal.quietTimer = null
      void this.checkPassword(terminal)
    }, PASSWORD_CHECK_MS)
  }

  private async checkPassword(terminal: Terminal): Promise<void> {
    const { pty } = terminal
    const seq = terminal.quietSeq
    if (!pty || terminal.info.exitCode !== null || terminal.info.waiting === 'password') return
    // Full-screen TUI apps (vim, htop, less, interactive CLIs) never read canonical passwords.
    if (terminal.scanner.alternateScreen) return
    // A prompt leaves the cursor after its words; a program that printed whole lines asks nothing.
    const line = plainTail(terminal.tail.slice(terminal.tail.lastIndexOf('\n') + 1), 1)
    if (!line) return
    let waits: boolean
    if (this.options.platform === 'win32') {
      waits = looksLikePasswordPrompt(line)
    } else {
      this.refreshInfo(terminal)
      if (!terminal.info.busy || !this.options.ttyModes) return
      const key = `${terminal.program ?? ''}\0${line}`
      if (terminal.lastPasswordCheckKey === key) return
      const modes = await this.options.ttyModes(pty)
      if (
        !modes ||
        terminal.quietSeq !== seq ||
        terminal.pty !== pty ||
        terminal.info.exitCode !== null
      )
        return
      terminal.lastPasswordCheckKey = key
      waits = readsPassword(modes)
    }
    if (!waits) return
    terminal.info.waiting = 'password'
    this.options.sink.info(this.view(terminal))
  }

  private applyFlow(terminal: Terminal, change: 'pause' | 'resume' | null): void {
    if (change === 'pause') terminal.pty?.pause()
    else if (change === 'resume') terminal.pty?.resume()
  }

  private refreshInfo(terminal: Terminal): void {
    const { pty, info } = terminal
    if (!pty || info.exitCode !== null) return
    let title: string
    let busy = info.busy
    if (this.options.platform === 'win32') {
      const shellTitle = terminal.scanner.title
      title = shellTitle ? programTitle(shellTitle) : terminal.shell.name
    } else {
      const foreground = foregroundName(pty)
      if (foreground === null) return
      busy =
        foreground.length > 0 &&
        foreground !== terminal.shell.name &&
        foreground !== terminal.shellProcess
      // A program names the tab while it runs and after it ends, until the next one.
      title = info.title
      if (!busy) terminal.program = null
      else if (terminal.program !== foreground) {
        terminal.program = foreground
        title = foreground
        void this.readProgram(terminal, pty, foreground)
      }
    }
    if (title === info.title && busy === info.busy) return
    const wasBusy = info.busy
    info.title = title
    info.busy = busy
    if (busy) {
      terminal.commandCompleted = false
      this.options.sink.info(this.view(terminal))
      return
    }
    if (wasBusy) {
      if (terminal.command === null) terminal.commandCompleted = true
      if (this.releaseIdleAgentControl(terminal)) return
    }
    this.options.sink.info(this.view(terminal))
  }

  /** Titles the tab with the foreground program's command line, once it is read. */
  private async readProgram(terminal: Terminal, pty: PtyProcess, program: string): Promise<void> {
    const argv = await this.options.commandLine?.(pty)
    const title = argv ? commandTitle(argv) : null
    if (!title || terminal.pty !== pty || terminal.program !== program) return
    if (title === terminal.info.title) return
    terminal.info.title = title
    this.options.sink.info(this.view(terminal))
  }

  private commandStarted(terminal: Terminal, login = false): void {
    terminal.commandTypedAt = this.now()
    terminal.commandCompleted = false
    if (this.options.platform !== 'win32' || !this.options.windowsProcesses) return
    // The Windows process table cannot follow commands run inside WSL or a remote shell.
    if (!login && !/^(?:cmd|powershell|pwsh)$/i.test(terminal.shell.name)) return
    terminal.windowsWatch = { login, startedAt: terminal.commandTypedAt }
    this.scheduleWindowsBusyPoll(true)
  }

  private typeCommand(terminal: Terminal): void {
    if (terminal.readyTimer) clearTimeout(terminal.readyTimer)
    if (terminal.readyLimit) clearTimeout(terminal.readyLimit)
    terminal.readyTimer = null
    terminal.readyLimit = null
    const { command, pty, typed } = terminal
    terminal.command = null
    terminal.typed = null
    if (!command || !pty) {
      typed?.(false)
      return
    }
    if (terminal.autoRun && command.text.includes('\n')) {
      const ok = terminal.scanner.bracketedPaste
      if (ok) {
        const text = command.text.replace(/\r?\n/g, '\r')
        this.commandStarted(terminal)
        pty.write(`${BRACKETED_PASTE_START}${text}${BRACKETED_PASTE_END}\r`)
      }
      typed?.(ok)
      return
    }
    const isAuthRun = !terminal.autoRun && command.run && this.authCommands.has(command.text)
    if (terminal.autoRun || isAuthRun) {
      this.commandStarted(terminal, isAuthRun)
      pty.write(`${command.text}\r`)
      typed?.(true)
      return
    }
    if (!command.text.includes('\n')) {
      pty.write(command.text)
      return
    }
    // Without bracketed paste each newline would run a line; the user must press Enter.
    if (!terminal.scanner.bracketedPaste) {
      this.options.warn?.('Not typing a multi-line command: the shell has no bracketed paste')
      return
    }
    const text = command.text.replace(/\r?\n/g, '\r')
    pty.write(`${BRACKETED_PASTE_START}${text}${BRACKETED_PASTE_END}`)
  }

  private exited(terminal: Terminal, exitCode: number, signal: number | undefined): void {
    this.flush(terminal)
    terminal.command = null
    this.stopWindowsBusyWatch(terminal)
    this.clearTimers(terminal)
    terminal.pty = null
    // A shell reports death by signal N as 128 + N.
    terminal.info.exitCode = signal ? 128 + signal : exitCode
    terminal.info.busy = false
    terminal.info.waiting = null
    terminal.info.title = terminal.shell.name
    terminal.commandCompleted = true
    if (this.controls.state(terminal.info.id).kind !== 'idle') {
      // controls.turnEnded 会同步触发 changed -> sink.info 广播，避免重复推送。
      this.controls.turnEnded(terminal.info.id)
      return
    }
    this.options.sink.info(this.view(terminal))
  }

  private stopWindowsBusyWatch(terminal: Terminal): void {
    terminal.windowsWatch = null
    if (!this.windowsBusyTimer) return
    for (const candidate of this.terminals.values()) {
      if (candidate.windowsWatch) return
    }
    clearTimeout(this.windowsBusyTimer)
    this.windowsBusyTimer = null
  }

  private scheduleWindowsBusyPoll(immediate: boolean): void {
    if (this.windowsBusyInFlight || !this.options.windowsProcesses) return
    let delay = Infinity
    for (const terminal of this.terminals.values()) {
      const watch = terminal.windowsWatch
      if (!watch || !terminal.pty) continue
      if (watch.login) {
        delay = Math.min(delay, immediate ? WINDOWS_BUSY_INITIAL_DELAY_MS : WINDOWS_BUSY_POLL_MS)
      } else if (!terminal.info.busy) {
        delay = Math.min(delay, WINDOWS_COMMAND_FIRST_MS)
      } else {
        delay = Math.min(
          delay,
          terminal.waiters ? WINDOWS_COMMAND_WAIT_MS : WINDOWS_COMMAND_POLL_MS,
        )
      }
    }
    if (delay === Infinity) return
    delay = Math.max(10, this.options.windowsBusyPollMs ?? delay)
    const due = this.now() + delay
    if (this.windowsBusyTimer) {
      if (due >= this.windowsBusyDue) return
      clearTimeout(this.windowsBusyTimer)
    }
    this.windowsBusyDue = due
    this.windowsBusyTimer = setTimeout(() => {
      this.windowsBusyTimer = null
      void this.pollWindowsBusy()
    }, delay)
  }

  private async pollWindowsBusy(): Promise<void> {
    if (this.windowsBusyInFlight || !this.options.windowsProcesses) return
    const watched = [...this.terminals.values()].flatMap((terminal) =>
      terminal.windowsWatch ? [{ terminal, watch: terminal.windowsWatch }] : [],
    )
    if (watched.length === 0) return
    this.windowsBusyInFlight = true
    try {
      const processes = await this.windowsSnapshot()
      const now = this.now()
      const startTimeoutMs = this.options.windowsBusyStartTimeoutMs ?? WINDOWS_BUSY_START_TIMEOUT_MS
      for (const { terminal, watch } of watched) {
        // A restart or another command can replace this watch while the snapshot is in flight.
        if (terminal.windowsWatch !== watch || !terminal.pty) continue
        const age = now - watch.startedAt
        const shellPid = terminal.pty.pid
        if (!processes?.some((process) => process.pid === shellPid)) {
          if (!terminal.info.busy && age >= startTimeoutMs) terminal.windowsWatch = null
          continue
        }
        if (hasRunningChildProcess(shellPid, processes)) {
          if (!terminal.info.busy) {
            terminal.info.busy = true
            this.options.sink.info(this.view(terminal))
          }
        } else if (terminal.info.busy) {
          terminal.info.busy = false
          terminal.windowsWatch = null
          terminal.commandCompleted = true
          if (!this.releaseIdleAgentControl(terminal)) this.options.sink.info(this.view(terminal))
        } else if (age >= (watch.login ? startTimeoutMs : IDLE_AFTER_MS)) {
          terminal.windowsWatch = null
        }
      }
    } finally {
      this.windowsBusyInFlight = false
      this.scheduleWindowsBusyPoll(false)
    }
  }

  private clearTimers(terminal: Terminal): void {
    for (const timer of [
      terminal.batchTimer,
      terminal.titleTimer,
      terminal.readyTimer,
      terminal.readyLimit,
      terminal.quietTimer,
    ]) {
      if (timer) clearTimeout(timer)
    }
    terminal.batchTimer = terminal.titleTimer = terminal.readyTimer = terminal.readyLimit = null
    terminal.quietTimer = null
    terminal.typed?.(false)
    terminal.typed = null
  }

  private stopPty(terminal: Terminal, immediate = false): void {
    terminal.generation++
    this.clearTimers(terminal)
    terminal.pending = ''
    const { pty } = terminal
    terminal.pty = null
    if (!pty) return
    const killPty = (): void => {
      try {
        pty.kill()
      } catch (error) {
        this.options.warn?.(`Could not kill a shell: ${(error as Error).message}`)
      }
    }
    if (this.options.platform === 'win32' && this.options.killWindowsTree && pty.pid > 0) {
      let pending: Promise<void>
      try {
        pending = Promise.resolve(this.options.killWindowsTree(pty.pid))
      } catch (error) {
        pending = Promise.reject(error)
      }
      const treeKill = pending.catch((error: unknown) => {
        this.options.warn?.(
          `Could not kill a Windows terminal process tree: ${(error as Error).message}`,
        )
      })
      if (immediate) {
        killPty()
        void treeKill
        return
      }
      void treeKill.finally(killPty)
      return
    }
    killPty()
  }
}

function agentView(terminal: Terminal): AgentTerminal {
  const { id, title, name, namedBy, busy, exitCode, waiting, owner, agentAllowed } = terminal.info
  return {
    id,
    title,
    name,
    namedBy,
    busy,
    exitCode,
    password: waiting === 'password',
    opener: owner === null ? 'user' : owner.fromReply ? 'reply' : 'agent',
    usable: owner !== null || agentAllowed,
  }
}

function failure(code: TerminalCallErrorCode, message: string): TerminalCallAnswer {
  return { error: { code, message } }
}
