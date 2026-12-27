// `kettu service`: the daemon as a systemd user unit with linger on Linux, so it runs from boot and
// after the user logs out, or as a LaunchAgent on macOS. Either one runs `kettu run` and starts it
// again whenever it exits.

import { execFile } from 'node:child_process'
import { randomBytes } from 'node:crypto'
import { chmod, lstat, mkdir, readFile, rename, rm, stat, writeFile } from 'node:fs/promises'
import path from 'node:path'
import { DAEMON_NODE_FLAGS } from './debug'
import { DATA_ENV, logPath, type DataPathInput } from './paths'
// Adapted from https://github.com/KettuAI/Kettu/blob/1d4906577/src/daemon/service.ts
import {
  systemdEnvWord,
  parseSystemdUnitFileEnvironment,
  parseLaunchAgentPlistEnvironment,
  mergeServiceCommandEnv,
  findUnforwardedServiceEnvNames,
  formatUnforwardedEnvNotice,
  formatBackupNotice,
  writeServiceBackup,
} from './service-env'

export const LAUNCH_AGENT_LABEL = 'sh.kettu.daemon'
export const SYSTEMD_UNIT = 'kettu.service'
const WORKSPACE_SYSTEMD_UNIT = 'kettu-workspace.service'
const DEFAULT_LINGER_DIR = '/var/lib/systemd/linger'

// launchd kills an agent 5 s after SIGTERM unless told otherwise; the daemon may take 6 s for a
// host to stop and 2 s more to kill it, then lets the control socket go.
export const LAUNCHD_EXIT_TIMEOUT_S = 20
// Covers LAUNCHD_EXIT_TIMEOUT_S plus teardown headroom after `launchctl bootout` returns early.
export const LAUNCHD_BOOTSTRAP_RETRY_DELAYS_MS = [
  500, 1000, 1500, 2000, 2000, 2000, 2000, 2000, 2000, 2000, 2000, 2000, 2000, 2000, 2000,
] as const
const LAUNCHD_SHORT_BOOTSTRAP_RETRY_DELAYS_MS = [500, 1000, 1500, 2000] as const
// systemd defaults to 90 s; 45 s gives a busy daemon and its cgroup time to stop cleanly without
// stalling an upgrade for a minute and a half if a child wedges.
export const SYSTEMD_STOP_TIMEOUT_S = 45
export const DEFAULT_TOOL_TIMEOUT_MS = 30_000
// A launchd domain or systemd manager environment can exceed execFile's 1 MiB default.
const MAX_TOOL_OUTPUT_BYTES = 16 * 1024 * 1024
// Exceeds both SYSTEMD_STOP_TIMEOUT_S and systemd's 90 s default (for existing units or drop-ins)
// plus startup overhead, so runTool never aborts a slow restart or stop mid-flight.
export const SERVICE_STOP_TIMEOUT_MS = 120_000

/** The command line the service runs, and the variables it sets. */
export interface ServiceCommand {
  program: string
  args: string[]
  env: Record<string, string>
}

export interface RunToolOptions {
  env?: NodeJS.ProcessEnv
  timeoutMs?: number
}

export interface CommandResult {
  /** Process exit code, or null when terminated by a timeout, signal, or non-numeric exec error. */
  code: number | null
  stdout: string
  stderr: string
  /** The tool exceeded the per-stream byte limit. Both partial streams were discarded. */
  outputLimitExceeded?: boolean
  /** Signal that terminated the process, when killed by a signal or timeout. */
  signal?: NodeJS.Signals | null
  /** True when the tool exceeded its timeout and was killed. */
  timedOut?: boolean
  /** Timeout in milliseconds that elapsed when timedOut is true. */
  timeoutMs?: number
}

/** Runs a system tool and captures exit status, timeout, or signal termination without throwing. */
export function runTool(
  command: string,
  args: string[],
  options?: RunToolOptions,
): Promise<CommandResult> {
  const timeoutMs = options?.timeoutMs ?? DEFAULT_TOOL_TIMEOUT_MS
  return new Promise((resolve) => {
    execFile(
      command,
      args,
      { timeout: timeoutMs, maxBuffer: MAX_TOOL_OUTPUT_BYTES, env: options?.env },
      (error, stdout, stderr) => {
        if (!error) {
          resolve({ code: 0, stdout, stderr })
          return
        }
        if (error.code === 'ERR_CHILD_PROCESS_STDIO_MAXBUFFER') {
          resolve({
            code: null,
            stdout: '',
            stderr: `Tool output exceeded ${MAX_TOOL_OUTPUT_BYTES} bytes`,
            outputLimitExceeded: true,
          })
          return
        }
        if (error.killed) {
          resolve({
            code: null,
            stdout,
            stderr,
            signal: error.signal ?? null,
            timedOut: true,
            timeoutMs,
          })
          return
        }
        if (error.signal) {
          resolve({
            code: null,
            stdout,
            stderr,
            signal: error.signal,
          })
          return
        }
        if (typeof error.code === 'number') {
          resolve({ code: error.code, stdout, stderr })
          return
        }
        if (error.code === 'ENOENT') {
          resolve({ code: 127, stdout, stderr: stderr || error.message })
          return
        }
        if (error.code === 'EACCES') {
          resolve({ code: 126, stdout, stderr: stderr || error.message })
          return
        }
        resolve({ code: null, stdout, stderr: stderr || error.message })
      },
    )
  })
}

export interface ServiceDeps {
  platform: NodeJS.Platform
  home: string
  env: NodeJS.ProcessEnv
  uid: number
  workspace?: boolean
  /** Login name for this uid, when known; used for systemd bus fallback and hints. */
  username?: string
  /** Runs a system tool, such as systemctl or launchctl, and never throws for its exit code. */
  run(command: string, args: string[], options?: RunToolOptions): Promise<CommandResult>
  /** Where the service file goes, when a test names a folder of its own. */
  dir?: string
  /** Base folder for Linux runtime directories (/run/user by default), for tests. */
  runtimeRoot?: string
  /** Base folder for systemd linger marker files (/var/lib/systemd/linger by default), for tests. */
  lingerDir?: string
  /** Delay helper for launchd bootstrap retries (setTimeout by default), for tests. */
  sleep?(ms: number): Promise<void>
}

export class ServiceError extends Error {
  constructor(message: string) {
    super(message)
    this.name = 'ServiceError'
  }
}

/** The service's command: the program running this CLI, `run`, and the data folder it uses. */
export function serviceCommand(
  program: string,
  script: string,
  env: NodeJS.ProcessEnv,
  serviceEnv: string,
): ServiceCommand {
  const variables: Record<string, string> = { [serviceEnv]: '1' }
  const data = env[DATA_ENV]?.trim()
  if (data) variables[DATA_ENV] = path.resolve(data)
  return { program, args: [...DAEMON_NODE_FLAGS, script, 'run'], env: variables }
}

function serviceDir(deps: ServiceDeps): string {
  if (deps.dir) return deps.dir
  if (deps.platform === 'darwin') return path.join(deps.home, 'Library', 'LaunchAgents')
  const config = deps.env.XDG_CONFIG_HOME?.trim()
  const base = config && path.isAbsolute(config) ? config : path.join(deps.home, '.config')
  return path.join(base, 'systemd', 'user')
}

export function serviceFile(deps: ServiceDeps): string {
  const name = deps.platform === 'darwin' ? `${LAUNCH_AGENT_LABEL}.plist` : systemdName(deps)
  return path.join(serviceDir(deps), name)
}

function systemdName(deps: ServiceDeps): string {
  return deps.workspace ? WORKSPACE_SYSTEMD_UNIT : SYSTEMD_UNIT
}

function validateServiceCommand(command: ServiceCommand, ...paths: string[]): void {
  const values = [
    command.program,
    ...command.args,
    ...paths,
    ...Object.keys(command.env),
    ...Object.values(command.env),
  ]
  if (values.some((value) => /\p{Cc}/u.test(value))) {
    throw new ServiceError(
      'A service path, argument or environment variable contains a control character',
    )
  }
}

// systemd reads `%` as a specifier and `$` as a variable even inside quotes.
function systemdWord(value: string): string {
  const escaped = value
    .replaceAll('\\', '\\\\')
    .replaceAll('"', '\\"')
    .replaceAll('%', '%%')
    .replaceAll('$', '$$$$')
  return `"${escaped}"`
}

export function systemdUnit(command: ServiceCommand): string {
  validateServiceCommand(command)
  const exec = [command.program, ...command.args].map(systemdWord).join(' ')
  const env = Object.entries(command.env)
    .map(([name, value]) => systemdEnvWord(`${name}=${value}`))
    .join(' ')
  return `[Unit]
Description=Tutti daemon
Documentation=https://github.com/Atingaii/Tutti

[Service]
Type=simple
ExecStart=${exec}
Environment=${env}
Restart=always
RestartSec=2
# Keep KillMode=mixed to prevent orphan host/agent leaks; CLI and desktop warn before restarting active terminal/cgroup processes.
KillMode=mixed
# Keep the daemon and other sessions alive if a child is OOM-killed on cgroup v2 (systemd >= 243).
OOMPolicy=continue
TimeoutStopSec=${SYSTEMD_STOP_TIMEOUT_S}s

[Install]
WantedBy=default.target
`
}

function xml(value: string): string {
  return value
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;')
}

export function launchAgent(command: ServiceCommand, log: string): string {
  validateServiceCommand(command, log)
  const args = [command.program, ...command.args]
    .map((arg) => `\t\t<string>${xml(arg)}</string>`)
    .join('\n')
  const env = Object.entries(command.env)
    .map(([name, value]) => `\t\t<key>${xml(name)}</key>\n\t\t<string>${xml(value)}</string>`)
    .join('\n')
  return `<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
\t<key>Label</key>
\t<string>${LAUNCH_AGENT_LABEL}</string>
\t<key>ProgramArguments</key>
\t<array>
${args}
\t</array>
\t<key>EnvironmentVariables</key>
\t<dict>
${env}
\t</dict>
\t<key>RunAtLoad</key>
\t<true/>
\t<key>KeepAlive</key>
\t<true/>
\t<key>ExitTimeOut</key>
\t<integer>${LAUNCHD_EXIT_TIMEOUT_S}</integer>
\t<key>StandardOutPath</key>
\t<string>${xml(log)}</string>
\t<key>StandardErrorPath</key>
\t<string>${xml(log)}</string>
</dict>
</plist>
`
}

function formatTimeout(ms: number): string {
  return ms % 1000 === 0 ? `${ms / 1000}s` : `${ms}ms`
}

function resultDetail(result: CommandResult): string {
  const output = (result.stderr || result.stdout).trim()
  if (result.timedOut) {
    const after = result.timeoutMs ? ` after ${formatTimeout(result.timeoutMs)}` : ''
    return `timed out${after}${output ? `: ${output}` : ''}`
  }
  if (result.signal) {
    return `terminated by signal ${result.signal}${output ? `: ${output}` : ''}`
  }
  if (result.code === null) {
    return output ? `failed: ${output}` : 'failed'
  }
  return `failed with ${result.code}${output ? `: ${output}` : ''}`
}

function failure(what: string, result: CommandResult): ServiceError {
  return new ServiceError(`${what} ${resultDetail(result)}`)
}

async function must(
  deps: ServiceDeps,
  command: string,
  args: string[],
  options?: RunToolOptions,
): Promise<void> {
  const result = await deps.run(command, args, options)
  if (result.code !== 0) throw failure(`${command} ${args.join(' ')}`, result)
}

async function exists(file: string): Promise<boolean> {
  try {
    await stat(file)
    return true
  } catch (error) {
    if ((error as NodeJS.ErrnoException).code === 'ENOENT') return false
    throw error
  }
}

async function readOptionalBuffer(file: string): Promise<Buffer | null> {
  try {
    return await readFile(file)
  } catch (error) {
    if ((error as NodeJS.ErrnoException).code === 'ENOENT') return null
    throw error
  }
}

function stagedTempPath(file: string): string {
  return path.join(
    path.dirname(file),
    `.${path.basename(file)}.${process.pid}.${randomBytes(6).toString('hex')}.tmp`,
  )
}

async function writeFileAtomic(
  file: string,
  content: string | Buffer,
  mode: number,
): Promise<void> {
  const tmp = stagedTempPath(file)
  try {
    await writeFile(tmp, content, { mode, flag: 'wx', flush: true })
    await chmod(tmp, mode)
    await rename(tmp, file)
  } catch (error) {
    await rm(tmp, { force: true }).catch(() => {})
    throw error
  }
}

async function isRegularFile(target: string): Promise<boolean> {
  try {
    const info = await lstat(target)
    return info.isFile() && !info.isSymbolicLink()
  } catch {
    return false
  }
}

async function isFile(target: string): Promise<boolean> {
  try {
    return (await stat(target)).isFile()
  } catch {
    return false
  }
}

async function isDirectory(target: string): Promise<boolean> {
  try {
    return (await stat(target)).isDirectory()
  } catch {
    return false
  }
}

async function isSocket(target: string): Promise<boolean> {
  try {
    return (await stat(target)).isSocket()
  } catch {
    return false
  }
}

function dbusUnixPath(socketPath: string): string {
  const encoded = socketPath.replace(/[^0-9A-Za-z_./-]/g, (ch) =>
    Array.from(
      Buffer.from(ch, 'utf8'),
      (byte) => `%${byte.toString(16).toUpperCase().padStart(2, '0')}`,
    ).join(''),
  )
  return `unix:path=${encoded}`
}

/**
 * Derives the environment for `systemctl --user` on Linux. Non-interactive SSH exec channels
 * often omit `XDG_RUNTIME_DIR` and `DBUS_SESSION_BUS_ADDRESS` even while the user's systemd
 * manager is active under `/run/user/<uid>`, so missing entries are filled when those paths exist.
 */
export async function systemdUserEnv(deps: ServiceDeps): Promise<NodeJS.ProcessEnv> {
  const env: NodeJS.ProcessEnv = { ...deps.env }
  let runtimeDir = env.XDG_RUNTIME_DIR?.trim() || ''
  if (!runtimeDir && Number.isInteger(deps.uid) && deps.uid >= 0) {
    const candidate = path.join(deps.runtimeRoot ?? '/run/user', String(deps.uid))
    if (await isDirectory(candidate)) {
      runtimeDir = candidate
      env.XDG_RUNTIME_DIR = runtimeDir
    }
  }
  const busAddress = env.DBUS_SESSION_BUS_ADDRESS?.trim() || ''
  if (!busAddress && runtimeDir) {
    const busSocket = path.join(runtimeDir, 'bus')
    if (await isSocket(busSocket)) {
      env.DBUS_SESSION_BUS_ADDRESS = dbusUnixPath(busSocket)
    }
  }
  return env
}

const BUS_CONNECT_ERROR =
  /failed to connect to (?:user scope )?bus|DBUS_SESSION_BUS_ADDRESS|XDG_RUNTIME_DIR/i

function systemdUserName(deps: ServiceDeps): string | null {
  const candidate = deps.username?.trim() || deps.env.USER?.trim() || deps.env.LOGNAME?.trim()
  if (
    !candidate ||
    candidate === '.' ||
    candidate === '..' ||
    candidate.startsWith('-') ||
    /[\s@/\\]/.test(candidate)
  ) {
    return null
  }
  return candidate
}

async function isLingerEnabled(deps: ServiceDeps, username: string): Promise<boolean> {
  const status = await deps.run('loginctl', ['show-user', username, '-p', 'Linger', '--value'])
  if (status.code === 0) {
    const value = status.stdout.trim().toLowerCase()
    if (value === 'yes') return true
    if (value === 'no') return false
  }
  // Fall back to systemd-logind's linger marker file when `loginctl show-user` cannot answer
  // (for example, from a non-systemd cgroup or an older loginctl without --value).
  return isFile(path.join(deps.lingerDir ?? DEFAULT_LINGER_DIR, username))
}

function isBusConnectionError(result: CommandResult): boolean {
  return BUS_CONNECT_ERROR.test(`${result.stderr}\n${result.stdout}`)
}

function systemdFailure(
  deps: ServiceDeps,
  args: string[],
  result: CommandResult,
  fallbackResult?: CommandResult,
): ServiceError {
  const base = failure(`systemctl ${args.join(' ')}`, result)
  if (!isBusConnectionError(result)) return base
  const user = systemdUserName(deps) ?? '$USER'
  const fallbackOutput = fallbackResult
    ? (fallbackResult.stderr || fallbackResult.stdout).trim() ||
      (fallbackResult.timedOut || fallbackResult.signal ? resultDetail(fallbackResult) : '')
    : ''
  const extra = fallbackOutput ? ` (--machine=${user}@.host also failed: ${fallbackOutput})` : ''
  const hint =
    'Could not connect to the systemd user service manager; ensure a systemd user session is ' +
    `running (for example, enable linger with \`sudo loginctl enable-linger ${user}\` or set ` +
    `XDG_RUNTIME_DIR=/run/user/${deps.uid}).`
  return new ServiceError(`${base.message}${extra}\n${hint}`)
}

async function createSystemctlRunner(deps: ServiceDeps): Promise<{
  run(subArgs: string[], timeoutMs?: number): Promise<void>
  tryRun(subArgs: string[], timeoutMs?: number): Promise<CommandResult>
}> {
  const env = await systemdUserEnv(deps)
  const user = systemdUserName(deps)
  let useMachine = false

  const callOptions = (timeoutMs?: number): RunToolOptions =>
    timeoutMs === undefined ? { env } : { env, timeoutMs }

  const tryRun = async (subArgs: string[], timeoutMs?: number): Promise<CommandResult> => {
    const options = callOptions(timeoutMs)
    if (useMachine && user) {
      return deps.run('systemctl', [`--machine=${user}@.host`, '--user', ...subArgs], options)
    }
    const direct = await deps.run('systemctl', ['--user', ...subArgs], options)
    if (direct.code === 0 || !user || !isBusConnectionError(direct)) return direct
    const machine = await deps.run(
      'systemctl',
      [`--machine=${user}@.host`, '--user', ...subArgs],
      options,
    )
    if (machine.code === 0) {
      useMachine = true
      return machine
    }
    return direct
  }

  const run = async (subArgs: string[], timeoutMs?: number): Promise<void> => {
    const options = callOptions(timeoutMs)
    if (useMachine && user) {
      const machineArgs = [`--machine=${user}@.host`, '--user', ...subArgs]
      const result = await deps.run('systemctl', machineArgs, options)
      if (result.code !== 0) throw systemdFailure(deps, machineArgs, result)
      return
    }
    const directArgs = ['--user', ...subArgs]
    const direct = await deps.run('systemctl', directArgs, options)
    if (direct.code === 0) return
    if (user && isBusConnectionError(direct)) {
      const machineArgs = [`--machine=${user}@.host`, '--user', ...subArgs]
      const machine = await deps.run('systemctl', machineArgs, options)
      if (machine.code === 0) {
        useMachine = true
        return
      }
      throw systemdFailure(deps, directArgs, direct, machine)
    }
    throw systemdFailure(deps, directArgs, direct)
  }

  return { run, tryRun }
}

function systemdPathEnvironment(stdout: string): NodeJS.ProcessEnv {
  const env: NodeJS.ProcessEnv = {}
  for (const line of stdout.split('\n')) {
    const [, name, word] =
      /^(HOME|XDG_DATA_HOME|XDG_STATE_HOME|XDG_CONFIG_HOME|KETTU_DAEMON_DATA)=(.*)$/.exec(line) ??
      []
    if (!name || word === undefined) continue
    // systemctl formats paths with shell metacharacters as $'...'.
    const quoted = /^\$'((?:[^'\\]|\\['\\])*)'$/.exec(word)
    if (word.startsWith("$'") && !quoted) continue
    const value = quoted ? quoted[1]!.replace(/\\(['\\])/g, '$1') : word
    if (!/\p{Cc}/u.test(value) && (path.isAbsolute(value) || name === DATA_ENV)) {
      env[name] = value
    }
  }
  return env
}

/** Finds the existing systemd unit or install location and resolves its daemon paths. */
export async function resolveSystemdServiceTarget(
  deps: ServiceDeps,
  installing: boolean,
): Promise<{ service: ServiceDeps; paths: DataPathInput } | null> {
  const systemctl = await createSystemctlRunner(deps)
  const manager = await systemctl.tryRun(['show-environment'], 1500)
  const managerEnv = manager.code === 0 ? systemdPathEnvironment(manager.stdout) : null
  const managerHome = managerEnv?.HOME ?? deps.home
  const managerService = managerEnv
    ? { ...deps, home: managerHome, env: { XDG_CONFIG_HOME: managerEnv.XDG_CONFIG_HOME } }
    : deps
  const managerFile = serviceFile(managerService)
  const shellFile = serviceFile(deps)
  let file = managerFile
  let unit = await readOptionalBuffer(file)
  if (unit === null && shellFile !== managerFile) {
    unit = await readOptionalBuffer(shellFile)
    if (unit !== null) file = shellFile
  }
  if (unit === null && !installing) return null

  const existing = unit && parseSystemdUnitFileEnvironment(unit)
  const unitEnv = existing?.ok ? existing.env : {}
  if (installing) delete unitEnv[DATA_ENV]
  const env = { ...(managerEnv ?? deps.env), ...unitEnv }
  const home = env.HOME && path.isAbsolute(env.HOME) ? env.HOME : managerHome
  return {
    service: { ...deps, dir: path.dirname(file) },
    paths: { platform: deps.platform, home, env, cwd: managerHome },
  }
}

const delay = (ms: number): Promise<void> => new Promise((resolve) => setTimeout(resolve, ms))

function isAcceptableBootoutResult(result: CommandResult): boolean {
  if (result.timedOut || result.signal) return false
  // 0: unloaded, 3/113: not loaded, 36 (EINPROGRESS): teardown accepted and still draining.
  return result.code === 0 || result.code === 3 || result.code === 36 || result.code === 113
}

function isRetryableLaunchctlBootstrapFailure(result: CommandResult): boolean {
  if (result.timedOut || result.signal) return false
  // 112: domain not found, 125: domain does not support action, 126/127: exec error / not found.
  if (
    result.code === null ||
    result.code === 112 ||
    result.code === 125 ||
    result.code === 126 ||
    result.code === 127
  ) {
    return false
  }
  return true
}

async function launchdTargetExists(deps: ServiceDeps, target: string): Promise<boolean> {
  const result = await deps.run('launchctl', ['print', target])
  if (result.outputLimitExceeded) throw failure(`launchctl print ${target}`, result)
  return result.code === 0
}

async function bootstrapLaunchAgent(
  deps: ServiceDeps,
  domain: string,
  file: string,
  retryDelaysMs: readonly number[],
): Promise<CommandResult> {
  const sleep = deps.sleep ?? delay
  let result = await deps.run('launchctl', ['bootstrap', domain, file])
  for (const waitMs of retryDelaysMs) {
    if (result.code === 0 || !isRetryableLaunchctlBootstrapFailure(result)) break
    await sleep(waitMs)
    result = await deps.run('launchctl', ['bootstrap', domain, file])
  }
  return result
}

export interface Installed {
  notices?: string[]
  file: string
  /** Where the daemon's output goes; journald's on Linux. */
  log: string | null
  /** Why the service may stop when the user logs out, if it may. */
  warning: string | null
}

/** Writes the service file and starts the service, replacing one already there. */
export async function installService(
  deps: ServiceDeps,
  command: ServiceCommand,
  dataPath: string,
  beforeRestart?: () => Promise<void>,
): Promise<Installed> {
  const file = serviceFile(deps)
  validateServiceCommand(command, dataPath, file)
  const previous = await readOptionalBuffer(file)
  const mode = previous === null ? 0o644 & ~process.umask() : (await stat(file)).mode & 0o777
  // Workspace units take their environment from the managed installer.
  const parsed =
    previous === null || deps.workspace
      ? null
      : deps.platform === 'darwin'
        ? parseLaunchAgentPlistEnvironment(previous)
        : parseSystemdUnitFileEnvironment(previous)
  if (parsed?.ok) command = mergeServiceCommandEnv(command, parsed.env)
  const notices: string[] = []
  if (!deps.workspace) {
    const missing = findUnforwardedServiceEnvNames(deps.env, command.env)
    if (missing.length) notices.push(formatUnforwardedEnvNotice(file, missing, deps.platform))
  }
  let backup: string | null = null
  const backupIfNeeded = async (): Promise<void> => {
    if (previous && parsed && !parsed.ok) {
      backup = await writeServiceBackup(file, previous)
      notices.push(formatBackupNotice(backup))
    }
  }
  if (deps.platform === 'darwin') {
    const domain = `gui/${deps.uid}`
    // launchd runs a LaunchAgent in a desktop session; over SSH alone there is none to join.
    if (!(await launchdTargetExists(deps, domain))) {
      throw new ServiceError(
        'launchd runs the service only while you are logged in to this Mac at its desktop. ' +
          'Log in there, or turn on automatic login, and run this again.',
      )
    }
    const log = logPath(dataPath)
    const nextPlist = Buffer.from(launchAgent(command, log), 'utf8')
    await mkdir(path.dirname(log), { recursive: true, mode: 0o700 })
    await mkdir(path.dirname(file), { recursive: true })
    const target = `${domain}/${LAUNCH_AGENT_LABEL}`
    const wasLoaded = await launchdTargetExists(deps, target)
    const plistUnchanged =
      previous !== null && previous.equals(nextPlist) && (await isRegularFile(file))
    const stagedFile = stagedTempPath(file)
    let stagedWritten = false
    let stagedReplaced = false
    let bootoutAttempted = false
    let bootoutSucceeded = false
    let bootstrapAttempted = false
    try {
      if (!plistUnchanged) {
        stagedWritten = true
        await writeFile(stagedFile, nextPlist, { mode, flag: 'wx', flush: true })
        await chmod(stagedFile, mode)
      }
      const lintTarget = plistUnchanged ? file : stagedFile
      const lint = await deps.run('plutil', ['-lint', lintTarget])
      if (lint.code !== 0 && lint.code !== 127) {
        throw failure(`plutil -lint ${lintTarget}`, lint)
      }
      await beforeRestart?.()
      await must(deps, 'launchctl', ['enable', target])
      if (wasLoaded) {
        bootoutAttempted = true
        // A service already running stops first, so it starts from the file just written.
        const bootout = await deps.run('launchctl', ['bootout', target], {
          timeoutMs: SERVICE_STOP_TIMEOUT_MS,
        })
        if (!isAcceptableBootoutResult(bootout)) {
          throw failure(`launchctl bootout ${target}`, bootout)
        }
        bootoutSucceeded = true
      }
      if (!plistUnchanged) {
        await backupIfNeeded()
        await rename(stagedFile, file)
        stagedReplaced = true
      }
      // bootout can return before the old process is gone, which fails bootstrap until it exits.
      const retryDelays = wasLoaded
        ? LAUNCHD_BOOTSTRAP_RETRY_DELAYS_MS
        : LAUNCHD_SHORT_BOOTSTRAP_RETRY_DELAYS_MS
      bootstrapAttempted = true
      const result = await bootstrapLaunchAgent(deps, domain, file, retryDelays)
      if (result.code !== 0) throw failure(`launchctl bootstrap ${domain} ${file}`, result)
      return { file, log, warning: null, notices }
    } catch (error) {
      // Restore the previous plist and LaunchAgent state if replacement failed after mutating
      // disk or unloading the old service.
      try {
        if (stagedReplaced) {
          if (previous === null) {
            await rm(file, { force: true })
          } else {
            await writeFileAtomic(file, previous, mode)
          }
        }
        if (backup) await rm(backup, { force: true }).catch(() => {})
        if (
          wasLoaded &&
          previous !== null &&
          (!plistUnchanged || !bootstrapAttempted) &&
          (bootoutSucceeded || (bootoutAttempted && !(await launchdTargetExists(deps, target))))
        ) {
          await bootstrapLaunchAgent(deps, domain, file, LAUNCHD_SHORT_BOOTSTRAP_RETRY_DELAYS_MS)
        }
      } catch {
        // Preserve the original launchd or filesystem failure.
      }
      throw error
    } finally {
      if (stagedWritten && !stagedReplaced) {
        await rm(stagedFile, { force: true }).catch(() => {})
      }
    }
  }

  const next = systemdUnit(command)
  const systemctl = await createSystemctlRunner(deps)
  const unit = systemdName(deps)
  await mkdir(path.dirname(file), { recursive: true })
  let reloaded = false
  let replaced = false
  let undoEnable = false
  let restoreRunning = false
  try {
    await backupIfNeeded()
    await writeFileAtomic(file, next, mode)
    replaced = true
    await systemctl.run(['daemon-reload'])
    reloaded = true
    const wasDisabled =
      previous === null ||
      (await systemctl.tryRun(['is-enabled', unit])).stdout.trim() === 'disabled'
    const previousState = previous && (await systemctl.tryRun(['is-active', unit]))
    await systemctl.run(['enable', unit])
    undoEnable = wasDisabled
    await beforeRestart?.()
    restoreRunning = previousState?.code === 0 && previousState.stdout.trim() === 'active'
    await systemctl.run(['restart', unit], SERVICE_STOP_TIMEOUT_MS)
  } catch (error) {
    if (undoEnable) await systemctl.tryRun(['disable', unit]).catch(() => {})
    // Keep the unit file on disk consistent with the running daemon if systemctl failed.
    try {
      if (replaced) {
        if (previous === null) await rm(file, { force: true })
        else await writeFileAtomic(file, previous, mode)
      }
      if (backup) await rm(backup, { force: true }).catch(() => {})
      if (reloaded) await systemctl.run(['daemon-reload'])
      // Start is idempotent if the service recovered during rollback.
      if (restoreRunning) await systemctl.run(['start', unit], SERVICE_STOP_TIMEOUT_MS)
    } catch (rollback) {
      if (restoreRunning) {
        throw new ServiceError(
          `${String(error)}\nCould not restore the running daemon. ${String(rollback)}`,
        )
      }
    }
    throw error
  }
  // Without linger, systemd stops the user's services when their last session ends.
  const username = systemdUserName(deps)
  if (username && (await isLingerEnabled(deps, username))) {
    return { file, log: null, warning: null, notices }
  }
  // Pass the username explicitly so loginctl resolves the UID via NSS instead of requiring
  // the caller's process to belong to a systemd-logind session cgroup (e.g. WSL2 terminals).
  const lingerArgs = username ? ['enable-linger', username] : ['enable-linger']
  const linger = await deps.run('loginctl', lingerArgs)
  const userLabel = username ?? '$USER'
  return {
    file,
    log: null,
    notices,
    warning:
      linger.code === 0
        ? null
        : `${failure(`loginctl ${lingerArgs.join(' ')}`, linger).message}\n` +
          'The service stops when you log out until linger is on: ' +
          `sudo loginctl enable-linger ${userLabel}`,
  }
}

/** Stops the service and removes its file; false when it was not installed. */
export async function uninstallService(deps: ServiceDeps): Promise<boolean> {
  const file = serviceFile(deps)
  const installed = await exists(file)
  if (deps.platform === 'darwin') {
    const result = await deps.run(
      'launchctl',
      ['bootout', `gui/${deps.uid}/${LAUNCH_AGENT_LABEL}`],
      { timeoutMs: SERVICE_STOP_TIMEOUT_MS },
    )
    if (installed && !isAcceptableBootoutResult(result)) {
      throw failure(`launchctl bootout gui/${deps.uid}/${LAUNCH_AGENT_LABEL}`, result)
    }
    await rm(file, { force: true })
    return installed
  }
  if (!installed) return false
  const systemctl = await createSystemctlRunner(deps)
  // Linger stays on: other services of the user may need it.
  await systemctl.run(['disable', '--now', systemdName(deps)], SERVICE_STOP_TIMEOUT_MS)
  await rm(file, { force: true })
  await systemctl.run(['daemon-reload'])
  return true
}

/** Stops the service's daemon and starts it again; false when no service is installed. */
export async function restartService(deps: ServiceDeps): Promise<boolean> {
  const file = serviceFile(deps)
  if (!(await exists(file))) return false
  if (deps.platform === 'darwin') {
    const domain = `gui/${deps.uid}`
    const target = `${domain}/${LAUNCH_AGENT_LABEL}`
    // -k stops the running daemon first; launchd waits for it as it does at logout.
    const result = await deps.run('launchctl', ['kickstart', '-k', target], {
      timeoutMs: SERVICE_STOP_TIMEOUT_MS,
    })
    if (result.code === 0) return true
    if (result.timedOut || result.signal || (result.code !== 3 && result.code !== 113)) {
      throw failure(`launchctl kickstart -k ${target}`, result)
    }
    await must(deps, 'launchctl', ['enable', target])
    const bootstrap = await bootstrapLaunchAgent(
      deps,
      domain,
      file,
      LAUNCHD_SHORT_BOOTSTRAP_RETRY_DELAYS_MS,
    )
    if (bootstrap.code !== 0) throw failure(`launchctl bootstrap ${domain} ${file}`, bootstrap)
  } else {
    const systemctl = await createSystemctlRunner(deps)
    await systemctl.run(['restart', systemdName(deps)], SERVICE_STOP_TIMEOUT_MS)
  }
  return true
}
