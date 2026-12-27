// Commands of the standalone `kettu` CLI.

import { blockInspectorSignal } from '@shared/log/debug-inspector'
import { logProcessFailures, openProcessLog } from '@shared/log/process-log'
import { spawn } from 'node:child_process'
import { access, lstat, mkdtemp, readFile, realpath, rm, writeFile } from 'node:fs/promises'
import os from 'node:os'
import path from 'node:path'
import { mcpBridgeFile } from '@shared/mcp-bridge'
import { addressText } from '@shared/remote/address'
import type { OwnRelayProblem } from '@shared/remote/own-relay'
import {
  createShortPairingCode,
  redeemShortPairingCode,
  revokeShortPairingCode,
  type ShortPairingFetch,
} from '@shared/remote/short-pairing'
import type { RelayReport } from '@shared/remote/status'
import {
  parseReportRequest,
  reportIssueUrl,
  type ReportBuildResult,
  type ReportRequest,
  type ReportSubmitFailure,
} from '@shared/report'
import type { ProxySettings } from '@shared/settings'
import { version as packageVersion } from '../../package.json'
import { applyProxy } from '../agent-host/shell-env'
import { ACCOUNT_URL, AccountApi, accountBaseUrl, clientInfo } from '../main/account/service'
import { accountFile, loadAccountDeviceId, readAccount } from '../main/account/store'
import { inspectSettingsFile } from '../main/settings'
import { nodeSystemReleaseForRun } from '../main/system-name'
import { accountLine, login, logout } from './account'
import { HELP, parseCommand, PROXY_HELP, type Command } from './args'
import { isWslLinux, runLoopbackBridge } from './bridge'
import {
  callControl,
  connectControl,
  ControlError,
  NotRunning,
  type ControlClient,
  type DaemonStatus,
} from './control'
import { AlreadyRunning, SERVICE_ENV, startDaemon } from './daemon'
import { runUntilStopped } from './lifecycle'
import { runExternalMcpCommand, type ExternalMcpCommand } from './mcp-cli'
import { markDebugRun, unmarkDebugRun } from './debug'
import { changePort, directReport } from './direct'
import {
  addHostSsh,
  discoveredHostsReport,
  hostsReport,
  pairHostDiscovered,
  pairHostLink,
} from './host-cli'
import { NO_SYSTEM_ENCRYPTION, prepareDataFolder, privateFolder } from './key'
import { enrollWorkspace, readWorkspaceBinding, workspaceAccountFile } from './workspace'
import { prepareWorkspaceRestart } from './workspace-idle'
import { noRecordsText, parseTime, readLogs, startLogFollow, type LogFilter } from './logs'
import { escapeControlChars } from './terminal-text'
import { checkReportOutput, saveReport, ReportOutputError, isDiskRefusal } from './report-output'
import { pairDevice, sshTarget } from './pair'
import { daemonPart, logsOnlyReport, reportsFolder, submitBundle } from './problem-report'
import { runRequestCommand, watchRequests } from './requests'
import { DaemonSignIn } from './sign-in'
import { ownRelayBypassUrl, proxiedFetch } from './proxy'
import { runProxyCommand, type ProxyCliCommand } from './proxy-cli'
import {
  controlSocketPath,
  DATA_ENV,
  dataPath,
  logFolderPath,
  daemonHome,
  DaemonPathError,
  type DataPathInput,
} from './paths'
import { terminalQuestions } from './questions'
import {
  devicesReport,
  runningReport,
  stoppedReport,
  terminalReport,
  webAdminReport,
} from './report'
import { syncInitReport, syncStatusReport, syncBlocker } from './sync-cli'
import { confirmDaemonRestart, type RestartGuardAction } from './restart-guard'
import {
  installService,
  resolveSystemdServiceTarget,
  restartService,
  runTool,
  serviceCommand,
  ServiceError,
  serviceFile,
  uninstallService,
  type ServiceDeps,
} from './service'
import { daemonUserAgent, RELEASES_ENV, resolveReleaseSources, update, UpdateError } from './update'

declare const __KETTU_DAEMON_VERSION__: string
const version =
  (typeof __KETTU_DAEMON_VERSION__ !== 'undefined' && __KETTU_DAEMON_VERSION__) || packageVersion

const SUPPORTED: readonly NodeJS.Platform[] = ['darwin', 'linux']
const WORKSPACE_MANAGED_COMMANDS = new Set<Command['kind']>([
  'devices-remove',
  'direct-add',
  'direct-port',
  'direct-remove',
  'direct-web',
  'hosts-add',
  'hosts-add-code',
  'hosts-discover',
  'hosts-pair',
  'hosts-remove',
  'hosts-ssh',
  'pair',
  'relay-set',
  'relay-use',
  'requests-add',
  'requests-reject',
  'ssh-setup',
  'web-admin-set',
])
const START_WAIT_MS = 20_000
const STOP_WAIT_MS = 15_000

/** A failure the CLI reports in a line of its own, without a stack. */
class Failure extends Error {
  constructor(
    message: string,
    readonly code = 1,
  ) {
    super(message)
  }
}

/** The exit code of a command that needs the daemon when none runs, as `kettu status` exits. */
const NOT_RUNNING = 3

const out = (text: string): void => void process.stdout.write(text)
const delay = (ms: number): Promise<void> => new Promise((resolve) => setTimeout(resolve, ms))

/** The login name; none where the uid has no passwd entry, as in some containers. */
function systemUser(): string | undefined {
  try {
    return os.userInfo().username
  } catch {
    return undefined
  }
}

/** The daemon's status, or null when it is not running. */
async function statusOf(socket: string): Promise<DaemonStatus | null> {
  try {
    return await callControl(socket, 'status', undefined)
  } catch (error) {
    if (error instanceof NotRunning) return null
    throw error
  }
}

/** 在 `kettu restart` / `kettu update` 重启服务前检查活跃内置终端与服务 cgroup 后台进程并请求确认。 */
async function confirmServiceRestart(
  socket: string,
  running: DaemonStatus,
  action: RestartGuardAction,
  force: boolean,
): Promise<boolean> {
  const questions = terminalQuestions(process.stdin, process.stdout)
  try {
    return await confirmDaemonRestart({
      action,
      force,
      running,
      platform: process.platform,
      callerPid: process.pid,
      fetchBusyWork: (excludePids) => callControl(socket, 'busy.get', { excludePids }, 5_000),
      terminal: {
        write: out,
        error: (message) => void process.stderr.write(`Tutti: ${message}\n`),
        interactive: process.stdin.isTTY === true,
        ask: (question) => questions.ask(question),
      },
    })
  } finally {
    questions.close()
  }
}

const RELAY_READY_WAIT_MS = 3_000

/** Waits briefly for a just-enabled relay to finish connecting so pairing links carry it. */
async function waitForRelay(client: ControlClient, signal: AbortSignal): Promise<RelayReport> {
  let relay = await client.call('relay.get', undefined)
  const needsWait = (report: RelayReport): boolean =>
    report.state === 'on' &&
    (report.relays.length === 0 ||
      report.relays.every(({ connection }) => connection.state === 'connecting'))
  const deadline = Date.now() + RELAY_READY_WAIT_MS
  while (!signal.aborted && needsWait(relay) && Date.now() < deadline) {
    await delay(300)
    if (signal.aborted) break
    relay = await client.call('relay.get', undefined)
  }
  return relay
}

function relayPairingWarning(relay: RelayReport): string | null {
  if (relay.own) return null
  if (relay.state === 'signed_out') {
    return (
      'Note: this computer is not signed in to a Tutti account and has no relay configured.\n' +
      'This pairing code only works on the same local network or VPN.\n' +
      'To connect from a phone over the internet, press Ctrl-C and run `kettu login` first.'
    )
  }
  if (relay.state === 'off') {
    return (
      'Note: relays are turned off, so this pairing code only works on the same local network or VPN.\n' +
      'Run `kettu relay kettu` or `kettu relay use <link>` to connect from anywhere.'
    )
  }
  return null
}

function shortPairingConfig(
  proxy: ProxySettings,
  ownRelayUrl: string | null = null,
): { base: string; fetch: ShortPairingFetch } | null {
  try {
    const base = accountBaseUrl(process.env)
    return {
      base,
      fetch: (url, init) =>
        proxiedFetch(
          () => proxy,
          process.env,
          () => ownRelayUrl,
        )(url, init ?? {}),
    }
  } catch {
    return null
  }
}

async function pair(
  socket: string,
  data: string,
  command: Extract<Command, { kind: 'pair' }>,
): Promise<number> {
  let client: ControlClient
  try {
    client = await connectControl(socket)
  } catch (error) {
    if (error instanceof NotRunning) throw new Failure(error.message, NOT_RUNNING)
    throw error
  }
  const stop = new AbortController()
  const abort = (): void => stop.abort()
  process.once('SIGINT', abort)
  const questions = terminalQuestions(process.stdin, process.stdout)
  try {
    const { status, web } = await client.call('direct.get', undefined)
    const relay = await waitForRelay(client, stop.signal)
    if (stop.signal.aborted) return 130
    const own = relay.own
    const directWeb = web === true
    const user = directWeb && status?.state === 'listening' ? systemUser() : undefined
    const ssh =
      user && status?.state === 'listening'
        ? {
            port: status.port,
            target: sshTarget(process.env, user, os.hostname()),
          }
        : null
    const settings = await readSettings(data)
    const shortConfig = settings.cloud.enabled
      ? shortPairingConfig(settings.proxy, ownRelayBypassUrl(settings))
      : null
    return await pairDevice(
      client,
      { write: out, live: process.stdout.isTTY === true, ask: questions.ask },
      stop.signal,
      {
        ssh,
        ownRelayWeb: own?.web ? own.url : null,
        directWeb,
        noQr: command.noQr,
        yes: command.yes,
        relayWarning: relayPairingWarning(relay),
        watchDiscovery: true,
        discoverable: relay.state === 'on',
        ...(shortConfig
          ? {
              createShortCode: async (link: string, expiresAt: number) =>
                (
                  await createShortPairingCode({
                    base: shortConfig.base,
                    link,
                    expiresAt,
                    fetch: shortConfig.fetch,
                    signal: stop.signal,
                  })
                )?.code ?? null,
              revokeShortCode: (code: string) =>
                revokeShortPairingCode({
                  base: shortConfig.base,
                  code,
                  fetch: shortConfig.fetch,
                }),
            }
          : {}),
      },
    )
  } catch (error) {
    if (error instanceof ControlError) throw new Failure(error.message)
    throw error
  } finally {
    questions.close()
    process.off('SIGINT', abort)
  }
}

/** A command of `kettu direct`, which goes through the running daemon's control socket. */
async function direct(
  socket: string,
  command: Extract<
    Command,
    { kind: 'direct' | 'direct-port' | 'direct-add' | 'direct-remove' | 'direct-web' }
  >,
): Promise<number> {
  try {
    switch (command.kind) {
      case 'direct': {
        const report = await callControl(socket, 'direct.get', undefined)
        out(directReport(report))
        // As `kettu direct port` exits when its port cannot be opened.
        return report.status?.state === 'failed' ? 1 : 0
      }
      case 'direct-port': {
        const client = await connectControl(socket)
        const questions = terminalQuestions(process.stdin, process.stdout)
        try {
          return await changePort(
            client,
            {
              write: out,
              error: (message) => void process.stderr.write(`Tutti: ${message}\n`),
              interactive: process.stdin.isTTY === true,
              ask: (question) => questions.ask(question),
            },
            command.port,
            command.yes,
          )
        } finally {
          questions.close()
          client.close()
        }
      }
      case 'direct-add':
        await callControl(socket, 'direct.add', command.address)
        out(`Added ${addressText(command.address)}, which devices try first.\n`)
        return 0
      case 'direct-remove':
        await callControl(socket, 'direct.remove', command.address)
        out(`Removed ${addressText(command.address)}.\n`)
        return 0
      case 'direct-web': {
        const report = await callControl(socket, 'direct.web', { enabled: command.enabled })
        out(directReport(report))
        return 0
      }
    }
  } catch (error) {
    if (error instanceof NotRunning) throw new Failure(error.message, NOT_RUNNING)
    if (error instanceof ControlError) throw new Failure(error.message)
    throw error
  }
}

async function externalMcp(socket: string, command: ExternalMcpCommand): Promise<number> {
  try {
    const client = await connectControl(socket)
    try {
      return await runExternalMcpCommand(client, command, { write: out })
    } finally {
      client.close()
    }
  } catch (error) {
    if (error instanceof NotRunning) throw new Failure(error.message, NOT_RUNNING)
    if (error instanceof ControlError) throw new Failure(error.message)
    throw error
  }
}

/** `kettu web-admin`, with `on` or `off` to change it, through the running daemon. */
async function webAdmin(
  socket: string,
  command: Extract<Command, { kind: 'web-admin' | 'web-admin-set' }>,
): Promise<number> {
  try {
    const report =
      command.kind === 'web-admin'
        ? await callControl(socket, 'web-admin.get', undefined)
        : await callControl(socket, 'web-admin.set', { enabled: command.enabled })
    out(webAdminReport(report.enabled))
    return 0
  } catch (error) {
    if (error instanceof NotRunning) throw new Failure(error.message, NOT_RUNNING)
    if (error instanceof ControlError) throw new Failure(error.message)
    throw error
  }
}

/** `kettu terminal`, with `on` or `off` to change it, through the running daemon. */
async function terminal(
  socket: string,
  command: Extract<Command, { kind: 'terminal' | 'terminal-set' }>,
): Promise<number> {
  try {
    const report =
      command.kind === 'terminal'
        ? await callControl(socket, 'terminal.get', undefined)
        : await callControl(socket, 'terminal.set', { allowed: command.allowed })
    out(terminalReport(report.allowed))
    return 0
  } catch (error) {
    if (error instanceof NotRunning) throw new Failure(error.message, NOT_RUNNING)
    if (error instanceof ControlError) throw new Failure(error.message)
    throw error
  }
}

/** What a check of the owner's relay that did not pass says, by its problem. */
const RELAY_PROBLEMS: Record<OwnRelayProblem, string> = {
  address: 'That is not a relay address. Paste the link the relay printed.',
  kettu: 'That is the Tutti relay. Run kettu relay kettu to use it.',
  http: 'Use https. Only a relay on this computer itself may use http.',
  key: 'The link has no access key. On the relay, kettu-relay link prints the link with its key.',
  unreachable: 'Cannot reach the relay. Check that it runs and that its port is open.',
  certificate: 'The relay showed a certificate that is not valid, or not the pinned one.',
  not_kettu: 'That address does not answer as a Tutti relay.',
  protocol: 'That relay speaks another protocol. Update the relay or this computer.',
  no_access_key: 'That relay takes no access key, so it is not a relay of your own.',
  key_refused:
    'The relay refused this key. On the relay, kettu-relay link prints the link with its current key.',
}

/** The relays as `kettu relay` says them. */
function relayLine(report: RelayReport): string {
  const lines: string[] = []
  if (report.state === 'signed_out') {
    lines.push('The Tutti relay, once this computer is signed in: run kettu login.')
  } else if (report.state === 'on') {
    const state = report.relays[0]?.connection.state ?? 'connecting'
    const connected = report.relays.some(({ connection }) => connection.state === 'connected')
    lines.push(`The Tutti relay: ${connected ? 'connected' : state}.`)
  }
  if (report.own) {
    const { url, rtt, version, pinned, connection } = report.own
    const ownState = connection?.state ?? (rtt !== null ? 'connected' : 'connecting')
    const facts = [
      ownState,
      ...(rtt === null ? [] : [`${rtt} ms`]),
      ...(version ? [`relay ${version}`] : []),
      ...(pinned ? ['certificate pinned'] : []),
    ]
    lines.push(`Your own relay at ${url}: ${facts.join(', ')}.`)
  }
  if (lines.length === 0) {
    return 'No relay: devices connect directly, over a VPN or over SSH.\n'
  }
  return `${lines.join('\n')}\n`
}

/** `kettu relay`, with `use`, `kettu`, `own` or `off` to change it, through the running daemon. */
async function relay(
  socket: string,
  command: Extract<Command, { kind: 'relay' | 'relay-use' | 'relay-set' }>,
): Promise<number> {
  try {
    if (command.kind === 'relay-use') {
      const result = await callControl(socket, 'relay.use', { link: command.link }, 60_000)
      if (!result.ok) {
        process.stderr.write(`Tutti: ${RELAY_PROBLEMS[result.problem]}\n`)
        return 1
      }
      out(
        `Using your own relay at ${result.url}. Devices online now moved over with this computer.\n`,
      )
      return 0
    }
    const report =
      command.kind === 'relay'
        ? await callControl(socket, 'relay.get', undefined)
        : await callControl(socket, 'relay.set', {
            ...(command.official !== undefined ? { official: command.official } : {}),
            ...(command.own !== undefined ? { own: command.own } : {}),
          })
    out(relayLine(report))
    return 0
  } catch (error) {
    if (error instanceof NotRunning) throw new Failure(error.message, NOT_RUNNING)
    if (error instanceof ControlError) throw new Failure(error.message)
    throw error
  }
}

/** Runs an install script with its output on this terminal, and resolves to its exit code. */
async function runInstallScript(
  script: string,
  args: string[],
  env: Record<string, string>,
  baseEnv: NodeJS.ProcessEnv = process.env,
): Promise<number> {
  const dir = await mkdtemp(path.join(os.tmpdir(), 'kettu-update-'))
  try {
    const file = path.join(dir, 'install.sh')
    await writeFile(file, script)
    return await new Promise<number>((resolve, reject) => {
      spawn('/bin/sh', [file, ...args], { stdio: 'inherit', env: { ...baseEnv, ...env } })
        .once('error', reject)
        .once('exit', (code, signal) => resolve(code ?? (signal ? 128 : 1)))
    })
  } finally {
    await rm(dir, { recursive: true, force: true })
  }
}

/**
 * `kettu ssh-setup`: what the desktop app connects with when it adds this computer over SSH, as
 * one line of JSON, once the device its request names is added. The login it came over proves the
 * device is the owner's, as pairing would.
 */
async function sshSetup(socket: string, request: string | null): Promise<number> {
  let params: unknown = {}
  if (request !== null) {
    try {
      params = JSON.parse(request)
    } catch {
      throw new Failure('The request is not JSON', 2)
    }
  }
  const started = Date.now()
  for (;;) {
    try {
      const setup = await callControl(socket, 'ssh.setup', params as { device: null })
      out(`${JSON.stringify(setup)}\n`)
      return 0
    } catch (error) {
      if (error instanceof NotRunning) throw new Failure(error.message, NOT_RUNNING)
      // A daemon the install just started may not take channels yet.
      const starting = error instanceof ControlError && error.code === 'unavailable'
      if (starting && Date.now() - started < START_WAIT_MS) {
        await delay(500)
        continue
      }
      if (error instanceof ControlError) throw new Failure(error.message)
      throw error
    }
  }
}

/** The settings as the daemon last wrote them, read and never written. */
async function readSettings(data: string) {
  return (await inspectSettingsFile(data)).loaded.settings
}

function sizeText(bytes: number): string {
  if (bytes < 1024) return `${bytes} B`
  if (bytes < 1024 * 1024) return `${(bytes / 1024).toFixed(1)} KB`
  return `${(bytes / 1024 / 1024).toFixed(1)} MB`
}

function stamp(date: Date): string {
  const pad = (value: number): string => String(value).padStart(2, '0')
  return (
    `${date.getFullYear()}${pad(date.getMonth() + 1)}${pad(date.getDate())}-` +
    `${pad(date.getHours())}${pad(date.getMinutes())}${pad(date.getSeconds())}`
  )
}

/** What `kettu report` says when a report was saved but not submitted. */
const NOT_SUBMITTED: Record<ReportSubmitFailure, string> = {
  too_large:
    'The report is too large to submit; attach the saved file to an issue, or choose a shorter range or fewer extras',
  rate_limited:
    'Too many reports were submitted today; attach the saved file to an issue, or submit it tomorrow',
  unauthorized: 'The sign-in has ended; run kettu login, then kettu report again',
  signed_out: 'Not signed in; run kettu login, then kettu report again',
  network: 'Could not reach Tutti; check the connection and run kettu report --submit again',
  failed: 'The report could not be submitted',
}

/**
 * `kettu report`: the running daemon builds the bundle with its agents and sessions; without one,
 * it is the logs and settings alone. Either way the zip moves to where the owner said, and its
 * files are listed to look through before it is shared, then it is submitted with the daemon's
 * sign-in when the owner asks.
 */
async function report(
  socket: string,
  data: string,
  logs: string,
  command: Extract<Command, { kind: 'report' }>,
): Promise<number> {
  const questions =
    process.stdin.isTTY === true ? terminalQuestions(process.stdin, process.stdout) : null
  let built: ReportBuildResult | null = null
  let scratch: string | null = null
  try {
    let description = command.description
    if (description === null) {
      if (!questions) throw new Failure('Say what happened with --message', 2)
      description = (await questions.ask('What happened? '))?.trim() || null
      if (description === null) throw new Failure('Say what happened to save a report', 2)
    }
    let request: ReportRequest
    try {
      request = parseReportRequest({
        description,
        range: { kind: command.range },
        extras: command.extras,
        context: null,
      })
    } catch (error) {
      throw new Failure((error as Error).message, 2)
    }
    let output: string
    try {
      output = path.resolve(command.output ?? `kettu-report-${stamp(new Date())}.zip`)
    } catch {
      throw new Failure('The current directory is unavailable. Use an absolute path for --output.')
    }
    await checkReportOutput(output)
    let from: string
    try {
      // A bundle with recent messages or crash dumps takes a while to pack.
      built = await callControl(socket, 'report.build', { request }, 180_000)
      from = reportsFolder(data)
    } catch (error) {
      if (error instanceof ControlError) throw new Failure(error.message)
      if (!(error instanceof NotRunning)) throw error
      process.stderr.write(
        'Tutti: the daemon is not running, so the report holds the logs and settings alone\n',
      )
      scratch = await mkdtemp(path.join(os.tmpdir(), 'kettu-report-'))
      from = scratch
      const { loaded, warning } = await inspectSettingsFile(data)
      if (warning)
        process.stderr.write(`Tutti: ${warning}. The report may include default settings.\n`)
      built = await logsOnlyReport(
        request,
        daemonPart(version, null, warning),
        loaded.settings,
        logs,
        scratch,
      )
    }
    if (!built.ok) {
      throw new Failure(
        built.reason === 'too_large'
          ? 'The report is too large; choose a shorter range or fewer extras'
          : `No report: ${built.message}`,
      )
    }
    // Only a bundle where the daemon writes them is moved.
    if (path.dirname(path.resolve(built.file)) !== path.resolve(from)) {
      built = null
      throw new Failure('The daemon put the report somewhere else')
    }
    await saveReport(built.file, output)
    const width = Math.max(...built.files.map((file) => file.path.length))
    out(
      `Saved the report to ${output} (${sizeText(built.size)}). It holds:\n` +
        built.files
          .map((file) => `  ${file.path.padEnd(width)}  ${sizeText(file.size)}\n`)
          .join('') +
        'Look through it before you share it: anyone can download a file attached to a public issue.\n',
    )

    if (!command.submit && !questions) return 0
    const reportSettings = await readSettings(data)
    const signIn = daemonSignIn(data, reportSettings.proxy, ownRelayBypassUrl(reportSettings))
    let submit = command.submit
    if (!submit && questions) {
      if (!(await signIn.signedIn())) {
        out('To submit reports to Tutti and get an id for an issue, sign in with kettu login.\n')
        return 0
      }
      const answer = await questions.ask(
        'Submit it to Tutti too, for an id to put in an issue? [y/N] ',
      )
      submit = /^y(es)?$/i.test(answer?.trim() ?? '')
    }
    if (!submit) return 0
    const submitted = await submitBundle(built.file, request.description, version, signIn)
    // Submitting from the CLI may have rotated or cleared the stored refresh token; notify a
    // running daemon so it reloads the newest token instead of reusing the superseded one.
    await callControl(socket, 'account.reload', undefined, 5000).catch(() => null)
    if (!submitted.ok) throw new Failure(NOT_SUBMITTED[submitted.reason])
    out(
      `Submitted as ${submitted.id}. To tell us what happened, open an issue with it:\n` +
        `  ${reportIssueUrl(submitted)}\n`,
    )
    return 0
  } finally {
    questions?.close()
    if (built?.ok) await rm(built.file, { force: true }).catch(() => {})
    if (scratch) await rm(scratch, { recursive: true, force: true }).catch(() => {})
  }
}

/** The sign-in `kettu login` keeps, for the CLI's own requests. */
function daemonSignIn(
  data: string,
  proxy: ProxySettings,
  ownRelayUrl: string | null = null,
): DaemonSignIn {
  let base: string
  try {
    base = accountBaseUrl(process.env)
  } catch (error) {
    throw new Failure((error as Error).message)
  }
  return new DaemonSignIn(
    new AccountApi(
      base,
      proxiedFetch(
        () => proxy,
        process.env,
        () => ownRelayUrl,
      ),
    ),
    accountFile(data),
    NO_SYSTEM_ENCRYPTION,
    (message) => void process.stderr.write(`Tutti: ${message}\n`),
  )
}

// Adapted from https://github.com/KettuAI/Kettu/blob/e7581846d/src/daemon/main.ts
const LOG_LINES = 1000

/** `kettu logs`: the records of the log folder, which need no running daemon. */
async function logs(dir: string, command: Extract<Command, { kind: 'logs' }>): Promise<number> {
  const now = Date.now()
  const time = (value: string | null, option: string): number | null => {
    if (value === null) return null
    const at = parseTime(value, now)
    if (at === null) {
      throw new Failure(`${option} takes a time, or a span ago such as 30m, 2h or 1d`, 2)
    }
    return at
  }
  const filter: LogFilter = {
    process: command.process,
    level: command.level,
    op: command.op,
    since: time(command.since, '--since'),
    until: time(command.until, '--until'),
  }
  const writeRecords = async (records: readonly string[]): Promise<void> => {
    // Each part is waited for: written all at once, long logs would pile up behind a slow reader.
    for (let at = 0; at < records.length; at += LOG_LINES) {
      const part = records.slice(at, at + LOG_LINES).join('')
      await new Promise<void>((resolve) => process.stdout.write(part, () => resolve()))
    }
    const none = records.length === 0 ? noRecordsText(filter) : null
    // Not on stdout, which holds records alone.
    if (none) process.stderr.write(`Tutti: ${escapeControlChars(none)}\n`)
  }
  if (!command.follow) {
    await writeRecords(await readLogs(dir, filter))
    return 0
  }
  const session = await startLogFollow(dir, filter)
  const stop = new AbortController()
  const abort = (): void => stop.abort()
  process.once('SIGINT', abort)
  try {
    await writeRecords(session.records)
    await session.follow(out, stop.signal)
  } finally {
    process.off('SIGINT', abort)
    await session.close()
  }
  return 0
}

/** `kettu verbose on` or `off`, through the running daemon, which writes the settings. */
async function verbose(socket: string, on: boolean): Promise<number> {
  try {
    const { until } = await callControl(socket, 'verbose.set', { on })
    out(
      until === null
        ? 'Detailed records are off.\n'
        : `Detailed records are on until ${new Date(until).toLocaleString()}. They hold the full\n` +
            'messages with agents: prompts, code and tool output. kettu verbose off turns them off.\n',
    )
    return 0
  } catch (error) {
    if (error instanceof NotRunning) throw new Failure(error.message, NOT_RUNNING)
    if (error instanceof ControlError) throw new Failure(error.message)
    throw error
  }
}

/** `kettu login` or `kettu logout`, which need no running daemon. */
async function account(
  kind: 'login' | 'logout',
  data: string,
  noQr = false,
  marketplace = false,
): Promise<number> {
  let base: string
  try {
    base = marketplace ? ACCOUNT_URL : accountBaseUrl(process.env)
  } catch (error) {
    throw new Failure((error as Error).message)
  }
  // Read, never written: the running daemon alone writes its settings.
  const settings = await readSettings(data)
  const file = accountFile(data)
  await prepareDataFolder(data)
  await privateFolder(path.dirname(file))
  const stop = new AbortController()
  const abort = (): void => stop.abort()
  process.once('SIGINT', abort)
  try {
    const deps = {
      api: new AccountApi(
        base,
        proxiedFetch(
          () => settings.proxy,
          process.env,
          () => ownRelayBypassUrl(settings),
        ),
      ),
      file,
      cipher: NO_SYSTEM_ENCRYPTION,
      clientInfo: async () => {
        const [osRelease, deviceId] = await Promise.all([
          nodeSystemReleaseForRun(),
          loadAccountDeviceId(
            data,
            (message) => void process.stderr.write(`Tutti: ${message}\n`),
          ).catch(() => undefined),
        ])
        return clientInfo({
          kind: 'daemon',
          name: settings.remote.name?.trim() || os.hostname(),
          os: osRelease,
          arch: process.arch,
          version,
          user: systemUser(),
          ...(deviceId ? { device_id: deviceId } : {}),
        })
      },
      write: out,
      error: (message: string) => void process.stderr.write(`Tutti: ${message}\n`),
      signal: stop.signal,
      live: process.stdout.isTTY === true,
      noQr,
      marketplace,
    }
    return await (kind === 'login' ? login(deps) : logout(deps))
  } finally {
    process.off('SIGINT', abort)
  }
}

/** The account line of `kettu status`. */
async function statusAccount(data: string, workspace: boolean): Promise<string> {
  const stored = await readAccount(
    workspace ? workspaceAccountFile(data) : accountFile(data),
    (message) => process.stderr.write(`Tutti: ${message}\n`),
  )
  if (workspace && !stored)
    return 'workspace disconnected; join again with a command from My computers'
  return accountLine(stored)
}

async function until<T>(check: () => Promise<T | null>, ms: number): Promise<T | null> {
  const started = Date.now()
  for (;;) {
    const value = await check().catch(() => null)
    if (value !== null || Date.now() - started > ms) return value
    await delay(250)
  }
}

async function proxyCli(socket: string, data: string, command: ProxyCliCommand): Promise<number> {
  try {
    const { text } = await runProxyCommand({
      socketPath: socket,
      dataPath: data,
      command,
      env: process.env,
      platform: process.platform,
    })
    out(text)
    return 0
  } catch (error) {
    if (error instanceof ControlError) throw new Failure(error.message)
    throw error
  }
}

async function run(
  command: Exclude<
    Command,
    { kind: 'help' | 'proxy-help' | 'version' | 'usage' | 'mcp' | 'bridge' }
  >,
  bundleDir: string,
) {
  const home = daemonHome()
  let paths: DataPathInput = { platform: process.platform, home, env: process.env }
  let data = dataPath(paths)
  const shellSocket = controlSocketPath(data)
  const workspace = await readWorkspaceBinding(data)
  let shellStatus: DaemonStatus | null | undefined
  let service: ServiceDeps = {
    platform: process.platform,
    home,
    env: process.env,
    uid: process.getuid?.() ?? os.userInfo().uid,
    workspace: workspace !== null,
    username: systemUser(),
    run: runTool,
  }
  const installing = command.kind === 'service-install'
  if (
    process.platform === 'linux' &&
    !workspace &&
    !process.env[DATA_ENV]?.trim() &&
    command.kind !== 'run'
  ) {
    if (shellSocket && (await lstat(shellSocket).catch(() => null))?.isSocket()) {
      shellStatus = await statusOf(shellSocket)
    }
    if (installing || !shellStatus) {
      const target = await resolveSystemdServiceTarget(service, installing)
      if (target) {
        const serviceData = dataPath(target.paths)
        if (serviceData === data || !(await readWorkspaceBinding(serviceData))) {
          paths = target.paths
          data = serviceData
          service = target.service
        }
      }
    }
  }
  const socket = controlSocketPath(data)
  if (!socket) {
    throw new Failure(`The data folder's path is too long for a socket; set a shorter ${DATA_ENV}`)
  }
  const logDir = logFolderPath(paths)
  if (workspace && WORKSPACE_MANAGED_COMMANDS.has(command.kind)) {
    throw new Failure('Manage this connection in My computers on the workspace')
  }

  switch (command.kind) {
    case 'run': {
      // Child processes cannot inherit a working directory that has been deleted.
      try {
        process.cwd()
      } catch {
        process.chdir(home)
      }
      const logs = await lstat(logDir).catch(() => null)
      if (!logs?.isSymbolicLink()) await privateFolder(logDir)
      openProcessLog({
        dir: logDir,
        name: 'daemon',
        // A service's output goes to the journal or launchd's file; the log file has it already.
        echo: process.stdout.isTTY === true,
        prune: true,
      })
      logProcessFailures({ rejections: false })
      return runUntilStopped((signal) =>
        startDaemon({
          dataPath: data,
          controlSocket: socket,
          version,
          bundleDir,
          env: process.env,
          debug: command.debug,
          signal,
        }),
      )
    }

    case 'status': {
      const status =
        socket === shellSocket && shellStatus !== undefined ? shellStatus : await statusOf(socket)
      const signedIn = await statusAccount(data, workspace !== null)
      out(
        status
          ? runningReport(status, signedIn)
          : stoppedReport(version, data, signedIn, (await inspectSettingsFile(data)).warning),
      )
      return status && !status.starting ? 0 : 3
    }

    case 'devices':
    case 'devices-remove': {
      try {
        if (command.kind === 'devices') {
          out(devicesReport(await callControl(socket, 'devices.list', undefined), Date.now()))
        } else {
          await callControl(socket, 'devices.remove', { id: command.id })
          out(`Removed the device ${command.id}.\n`)
        }
        return 0
      } catch (error) {
        if (error instanceof NotRunning) throw new Failure(error.message, NOT_RUNNING)
        if (error instanceof ControlError) throw new Failure(error.message)
        throw error
      }
    }

    case 'hosts':
    case 'hosts-discover':
    case 'hosts-add':
    case 'hosts-add-code':
    case 'hosts-pair':
    case 'hosts-ssh':
    case 'hosts-remove':
      return remoteHosts(socket, data, command)

    case 'requests':
    case 'requests-add':
    case 'requests-reject':
      return requests(socket, command)

    case 'pair':
      return pair(socket, data, command)

    case 'ssh-setup':
      return sshSetup(socket, command.request)

    case 'login':
    case 'logout': {
      if (workspace) throw new Failure('Manage this computer in My computers on the workspace')
      const code = await account(
        command.kind,
        data,
        command.kind === 'login' ? command.noQr : false,
      )
      // A running daemon signs in to the relay, or out of it, with the new sign-in at once.
      await callControl(socket, 'account.reload', undefined, 5000).catch(() => null)
      return code
    }

    case 'workspace-enroll': {
      const { proxy } = await readSettings(data)
      await enrollWorkspace(
        data,
        command.origin,
        process.stdin,
        (message) => process.stderr.write(`Tutti: ${message}\n`),
        proxiedFetch(() => proxy, process.env),
      ).catch((error: unknown) => {
        throw new Failure(error instanceof Error ? error.message : 'Registration failed')
      })
      await callControl(socket, 'account.reload', undefined, 5000).catch(() => null)
      out('Computer registered.\n')
      return 0
    }

    case 'marketplace-login':
    case 'marketplace-logout': {
      if (!workspace) throw new Failure('Use kettu login or kettu logout on this daemon')
      const kind = command.kind === 'marketplace-login' ? 'login' : 'logout'
      const code = await account(kind, data, false, true)
      await callControl(socket, 'account.reload', undefined, 5000).catch(() => null)
      return code
    }

    case 'direct':
    case 'direct-port':
    case 'direct-add':
    case 'direct-remove':
    case 'direct-web':
      return direct(socket, command)

    case 'web-admin':
    case 'web-admin-set':
      return webAdmin(socket, command)

    case 'terminal':
    case 'terminal-set':
      return terminal(socket, command)

    case 'mcp-status':
    case 'mcp-set':
    case 'mcp-rotate-token':
      return externalMcp(socket, command)

    case 'sync-status':
    case 'sync-init':
    case 'sync-restore':
    case 'sync-handoff':
    case 'sync-now':
    case 'sync-set-enabled':
    case 'sync-set-domain':
    case 'sync-set-backend':
    case 'sync-set-auto-trust':
    case 'sync-set-gate':
    case 'sync-reset':
      return configSyncCli(socket, command)

    case 'relay':
    case 'relay-use':
    case 'relay-set':
      return relay(socket, command)

    case 'proxy-status':
    case 'proxy-set':
    case 'proxy-clear':
    case 'proxy-off':
      return proxyCli(socket, data, command)

    case 'report':
      return report(socket, data, logDir, command)

    case 'logs':
      return logs(logDir, command)

    case 'verbose':
      return verbose(socket, command.on)

    case 'service-install': {
      const running = await statusOf(socket)
      const foreground = [running, shellStatus].find((daemon) => daemon && !daemon.service)
      if (foreground) {
        throw new Failure(
          `A Tutti daemon runs in the foreground on this data folder (pid ${foreground.pid}); ` +
            'stop it before installing the service',
        )
      }
      await prepareDataFolder(data)
      const program =
        process.platform === 'darwin'
          ? await realpath(process.execPath).catch(() => process.execPath)
          : process.execPath
      const script = await realpath(process.argv[1]!)
      const launch = serviceCommand(program, script, process.env, SERVICE_ENV)
      if (workspace) {
        launch.env.NODE_USE_SYSTEM_CA = '1'
        launch.env.NODE_USE_ENV_PROXY = '1'
        // The user manager may predate the login shell. Never write proxy credentials to a unit.
        for (const name of ['HTTPS_PROXY', 'HTTP_PROXY', 'NO_PROXY']) {
          const value = process.env[name.toLowerCase()] || process.env[name]
          if (!value || /[\r\n]/.test(value)) continue
          if (name !== 'NO_PROXY') {
            const url = URL.parse(value)
            if (
              !url ||
              !['http:', 'https:'].includes(url.protocol) ||
              url.origin + '/' !== url.href
            )
              continue
          }
          launch.env[name] = value
        }
      }
      // Loading and enabling the unit may take seconds. Check again immediately
      // before restart, while installService can still restore the previous unit.
      const guard =
        process.env.TUTTI_WORKSPACE_GUARD === '1' || process.env.TUTTI_WORKSPACE_GUARD === 'forced'
          ? async () => {
              const revision = process.env.TUTTI_WORKSPACE_RESUME_REVISION
              const ready =
                workspace &&
                running &&
                (await prepareWorkspaceRestart(
                  socket,
                  data,
                  running.pid,
                  revision ? Number(revision) : null,
                  process.env.TUTTI_WORKSPACE_CHECKED,
                  process.env.TUTTI_WORKSPACE_GUARD === 'forced',
                ).catch(() => false))
              if (!ready) throw new Failure('Workspace restart deferred', 75)
            }
          : undefined
      const installed = await installService(service, launch, data, guard)
      for (const notice of installed.notices ?? []) out(`${notice}\n`)
      const started = await until(async () => {
        const status = await statusOf(socket)
        return status &&
          !status.stopping &&
          status.pid !== running?.pid &&
          status.version === version
          ? status
          : null
      }, START_WAIT_MS)
      const logs = installed.log ?? `journalctl --user -u ${path.basename(installed.file)}`
      if (!started) {
        const current = await statusOf(socket)
        if (current && !current.stopping) {
          throw new Failure(
            `Installed ${installed.file}, but the previous daemon (${current.version}, pid ${current.pid}) is still running; see ${logs}`,
          )
        }
        throw new Failure(`Installed ${installed.file}, but the daemon did not start; see ${logs}`)
      }
      out(
        `Installed ${installed.file}\nThe daemon is running (pid ${started.pid}); its log: ${logs}\n`,
      )
      if (process.platform === 'linux') {
        const procVersion = await readFile('/proc/version', 'utf8').catch(() => undefined)
        if (isWslLinux(process.platform, process.env, procVersion)) {
          out(
            'Note: WSL 2 may stop idle distributions once all Windows WSL terminals close. ' +
              'Add this distribution in Tutti for Windows (Add computer › WSL) for automatic wake ' +
              'and keepalive, or set vmIdleTimeout=-1 in %USERPROFILE%\\.wslconfig for standalone headless use.\n',
          )
        }
      }
      if (installed.warning) {
        process.stderr.write(`Tutti: ${installed.warning}\n`)
        return 1
      }
      return 0
    }

    case 'restart': {
      const running = await statusOf(socket)
      if (running && !running.service) {
        throw new Failure(
          `A Tutti daemon runs in the foreground on this data folder (pid ${running.pid}); ` +
            `stop it and start it again with kettu run${command.debug ? ' --debug' : ''}`,
        )
      }
      if (running && !(await confirmServiceRestart(socket, running, 'restart', command.force))) {
        return 1
      }
      if (command.debug) await markDebugRun(data)
      let restarted: boolean
      try {
        restarted = await restartService(service)
      } catch (error) {
        if (command.debug) await unmarkDebugRun(data)
        throw error
      }
      if (!restarted) {
        if (command.debug) await unmarkDebugRun(data)
        throw new Failure(
          `No service is installed; run kettu service install, or kettu run${command.debug ? ' --debug' : ''} in the foreground`,
        )
      }
      // A debug run says so once its own inspector is open, a moment after the socket listens.
      const started = await until(async () => {
        const status = await statusOf(socket)
        const up = status && !status.stopping && status.pid !== running?.pid
        return up && (!command.debug || status.debug) ? status : null
      }, START_WAIT_MS)
      if (!started) throw new Failure('Restarted the service, but the daemon did not start')
      out(
        started.debug
          ? `The daemon runs in debug mode until its next restart (pid ${started.pid}); ` +
              'kettu status lists its inspectors.\n'
          : `The daemon is running again (pid ${started.pid}).\n`,
      )
      return 0
    }

    case 'service-uninstall': {
      if (!(await uninstallService(service))) {
        out('The service is not installed.\n')
        return 0
      }
      const stopped = await until(async () => {
        const status = await statusOf(socket)
        return status?.service ? null : true
      }, STOP_WAIT_MS)
      if (!stopped) throw new Failure('Removed the service, but its daemon is still running')
      out('Removed the service; its daemon has stopped.\n')
      return 0
    }

    case 'update': {
      if (workspace) throw new Failure('Update this daemon with the workspace installer')
      const running = await statusOf(socket)
      const serviceInstalled = await access(serviceFile(service)).then(
        () => true,
        () => false,
      )
      const settings = await readSettings(data)
      const releases = resolveReleaseSources(process.env[RELEASES_ENV], {
        cloudEnabled: settings.cloud.enabled,
        source: settings.updates.source,
      })
      const ownRelayUrl = ownRelayBypassUrl(settings)
      const updateFetch = proxiedFetch(
        () => settings.proxy,
        process.env,
        () => ownRelayUrl,
      )
      const installBaseEnv = applyProxy(
        process.env,
        settings.proxy,
        process.platform === 'darwin' ? 'darwin' : 'linux',
        ownRelayUrl ? { ownRelayUrl } : undefined,
      )
      return update({
        version,
        bundleDir,
        releases,
        userAgent: daemonUserAgent(version, process.platform, process.arch),
        fetch: ((input, init) => updateFetch(String(input), init ?? {})) as typeof fetch,
        service: serviceInstalled,
        foreground: running !== null && !running.service,
        beforeInstall:
          serviceInstalled && running?.service
            ? () => confirmServiceRestart(socket, running, 'update', command.force)
            : undefined,
        install: (script, args, env) =>
          runInstallScript(
            script,
            args,
            {
              ...env,
              ...(releases.length === 1 && releases[0] ? { [RELEASES_ENV]: releases[0] } : {}),
            },
            installBaseEnv,
          ),
        write: out,
      })
    }
  }
}

/**
 * `kettu mcp connect`, when it reaches Node.js rather than the bridge `bin/kettu` hands it to:
 * the bridge beside the daemon's own folder, run with the same stdio.
 */
function mcpBridge(args: string[], bundleDir: string): Promise<number> {
  const bridge = path.join(bundleDir, '..', 'helpers', mcpBridgeFile(process.platform))
  return new Promise((resolve) => {
    const child = spawn(bridge, args, { stdio: 'inherit' })
    child.on('error', (error) => {
      process.stderr.write(`Tutti: the MCP bridge cannot run: ${error.message}\n`)
      resolve(1)
    })
    child.on('exit', (code) => resolve(code ?? 1))
  })
}

export async function main(argv: string[], bundleDir: string): Promise<number> {
  blockInspectorSignal()
  const command = parseCommand(argv)
  if (command.kind === 'help') {
    out(HELP)
    return 0
  }
  if (command.kind === 'proxy-help') {
    out(PROXY_HELP)
    return 0
  }
  if (command.kind === 'version') {
    out(`${version}\n`)
    return 0
  }
  if (command.kind === 'usage') {
    process.stderr.write(
      `Tutti: ${escapeControlChars(command.message)}. Run kettu --help for usage.\n`,
    )
    return 2
  }
  if (command.kind === 'mcp') return mcpBridge(command.args, bundleDir)
  if (command.kind === 'bridge') return runLoopbackBridge(command.port)
  if (!SUPPORTED.includes(process.platform)) {
    process.stderr.write('Tutti: the daemon runs on macOS and Linux\n')
    return 1
  }
  try {
    return await run(command, bundleDir)
  } catch (error) {
    const known =
      error instanceof Failure ||
      error instanceof DaemonPathError ||
      error instanceof ReportOutputError ||
      isDiskRefusal(error) ||
      error instanceof AlreadyRunning ||
      error instanceof ServiceError ||
      error instanceof UpdateError
    const detail = known ? (error as Error).message : ((error as Error)?.stack ?? String(error))
    process.stderr.write(`Tutti: ${escapeControlChars(detail, { keepNewlines: true })}\n`)
    return error instanceof Failure ? error.code : 1
  }
}

/**
 * `kettu requests`: shows the device of the account that asks to be added, or answers it; the
 * answer goes to the request shown, so one that came meanwhile is not answered unseen.
 */
async function requests(
  socket: string,
  command: Extract<Command, { kind: 'requests' | 'requests-add' | 'requests-reject' }>,
): Promise<number> {
  if (command.kind === 'requests' && command.watch) {
    let client: ControlClient
    try {
      client = await connectControl(socket)
    } catch (error) {
      if (error instanceof NotRunning) throw new Failure(error.message, NOT_RUNNING)
      throw error
    }
    const stop = new AbortController()
    const abort = (): void => stop.abort()
    process.once('SIGINT', abort)
    const questions = terminalQuestions(process.stdin, process.stdout)
    try {
      return await watchRequests(client, { write: out, ask: questions.ask }, stop.signal)
    } catch (error) {
      if (error instanceof ControlError) throw new Failure(error.message)
      throw error
    } finally {
      questions.close()
      process.off('SIGINT', abort)
    }
  }
  try {
    return await runRequestCommand(
      socket,
      command.kind === 'requests' ? { kind: 'requests' } : command,
      out,
    )
  } catch (error) {
    if (error instanceof NotRunning) throw new Failure(error.message, NOT_RUNNING)
    if (error instanceof ControlError) throw new Failure(error.message)
    throw error
  }
}

async function configSyncCli(
  socket: string,
  command: Extract<
    Command,
    {
      kind:
        | 'sync-status'
        | 'sync-init'
        | 'sync-restore'
        | 'sync-handoff'
        | 'sync-now'
        | 'sync-set-enabled'
        | 'sync-set-domain'
        | 'sync-set-backend'
        | 'sync-set-auto-trust'
        | 'sync-set-gate'
        | 'sync-reset'
    }
  >,
): Promise<number> {
  try {
    switch (command.kind) {
      case 'sync-status': {
        const state = await callControl(socket, 'sync.status', undefined)
        out(syncStatusReport(state))
        return 0
      }
      case 'sync-init': {
        const result = await callControl(socket, 'sync.init', undefined, 60_000)
        out(syncInitReport(result.state, result.recovery))
        return 0
      }
      case 'sync-restore': {
        const state = await callControl(
          socket,
          'sync.restore',
          { recoveryCode: command.recoveryCode },
          60_000,
        )
        out('Restored master key and pulled encrypted configuration.\n')
        out(syncStatusReport(state))
        return 0
      }
      case 'sync-handoff': {
        const state = await callControl(
          socket,
          'sync.handoff',
          command.targetHostId ? { targetHostId: command.targetHostId } : undefined,
          70_000,
        )
        out('Requested sync master key from paired computer over Noise.\n')
        if (state.handoff?.sasCode && !state.keyInitialized) {
          out(`Verification code: ${state.handoff.sasCode}\n`)
        }
        out(syncStatusReport(state))
        return 0
      }
      case 'sync-now': {
        const state = await callControl(socket, 'sync.now', undefined, 60_000)
        out(syncStatusReport(state))
        const blocker = syncBlocker(state, true)
        if (blocker) throw new Failure(blocker)
        return 0
      }
      case 'sync-set-enabled': {
        const state = await callControl(
          socket,
          'sync.setEnabled',
          { enabled: command.enabled },
          60_000,
        )
        out(syncStatusReport(state))
        const warning = command.enabled && syncBlocker(state, false)
        if (warning) process.stderr.write(`Tutti: ${escapeControlChars(warning)}\n`)
        return 0
      }
      case 'sync-set-domain': {
        const state = await callControl(socket, 'sync.setDomain', {
          domain: command.domain,
          enabled: command.enabled,
        })
        out(`Sync domain ${command.domain}: ${command.enabled ? 'on' : 'off'}\n`)
        out(syncStatusReport(state))
        return 0
      }
      case 'sync-set-backend': {
        const state = await callControl(socket, 'sync.setBackend', {
          backendId: command.backendId,
        })
        out(syncStatusReport(state))
        return 0
      }
      case 'sync-set-auto-trust': {
        const state = await callControl(socket, 'sync.setAutoTrustHandoff', {
          enabled: command.enabled,
        })
        out(`Auto-trust paired key handoff: ${state.autoTrustPairedKeyHandoff ? 'on' : 'off'}\n`)
        return 0
      }
      case 'sync-set-gate': {
        const state = await callControl(socket, 'sync.setRequireExecutableGate', {
          enabled: command.enabled,
        })
        out(`Executable asset approval gate: ${state.requireExecutableGate ? 'on' : 'off'}\n`)
        return 0
      }
      case 'sync-reset': {
        if (!command.yes) {
          throw new Failure(
            'Refusing to wipe the remote encrypted sync vault without --yes. Re-run with `kettu sync reset --yes`.',
          )
        }
        const state = await callControl(socket, 'sync.reset', undefined, 60_000)
        out(`Reset remote encrypted sync vault (vault generation ${state.vaultGeneration}).\n`)
        out(syncStatusReport(state))
        return 0
      }
    }
  } catch (error) {
    if (error instanceof NotRunning) throw new Failure(error.message, NOT_RUNNING)
    if (error instanceof ControlError) throw new Failure(error.message)
    throw error
  }
}

/** Manage paired outbound remote hosts via `kettu hosts` subcommands. */
async function remoteHosts(
  socket: string,
  data: string,
  command: Extract<
    Command,
    {
      kind:
        | 'hosts'
        | 'hosts-discover'
        | 'hosts-add'
        | 'hosts-add-code'
        | 'hosts-pair'
        | 'hosts-ssh'
        | 'hosts-remove'
    }
  >,
): Promise<number> {
  if (
    command.kind === 'hosts' ||
    command.kind === 'hosts-discover' ||
    command.kind === 'hosts-remove'
  ) {
    try {
      if (command.kind === 'hosts') {
        out(hostsReport(await callControl(socket, 'hosts.list', undefined)))
      } else if (command.kind === 'hosts-discover') {
        out(discoveredHostsReport(await callControl(socket, 'hosts.discover', undefined, 20_000)))
      } else {
        await callControl(socket, 'hosts.remove', { id: command.id })
        out(`Removed the host ${command.id}.\n`)
      }
      return 0
    } catch (error) {
      if (error instanceof NotRunning) throw new Failure(error.message, NOT_RUNNING)
      if (error instanceof ControlError) throw new Failure(error.message)
      throw error
    }
  }
  let client: ControlClient
  try {
    client = await connectControl(socket)
  } catch (error) {
    if (error instanceof NotRunning) throw new Failure(error.message, NOT_RUNNING)
    throw error
  }
  const stop = new AbortController()
  const abort = (): void => stop.abort()
  process.once('SIGINT', abort)
  const questions = terminalQuestions(process.stdin, process.stdout)
  try {
    const terminal = { write: out, ask: questions.ask }
    if (command.kind === 'hosts-add') {
      return await pairHostLink(client, command.link, terminal, stop.signal)
    }
    if (command.kind === 'hosts-add-code') {
      const settings = await readSettings(data)
      if (!settings.cloud.enabled) {
        client.close()
        throw new Failure(
          'Short pairing codes require Tutti cloud services; paste the full pairing link instead.',
        )
      }
      const shortConfig = shortPairingConfig(settings.proxy, ownRelayBypassUrl(settings))
      if (!shortConfig) {
        client.close()
        throw new Failure('The Tutti account service URL is invalid.')
      }
      const redeemed = await redeemShortPairingCode({
        base: shortConfig.base,
        code: command.code,
        fetch: shortConfig.fetch,
        signal: stop.signal,
      })
      if (stop.signal.aborted) {
        client.close()
        return 130
      }
      if (!redeemed.ok) {
        client.close()
        const messages = {
          invalid: 'That is not a valid 8-character short pairing code.',
          not_found:
            'That pairing code is invalid, expired, or has already been used. Run `kettu pair` on the host for a new code.',
          rate_limited: 'Too many pairing code attempts; wait a moment and try again.',
          unreachable: 'Could not reach Tutti to look up that pairing code. Check your connection.',
        } as const
        throw new Failure(messages[redeemed.reason])
      }
      return await pairHostLink(client, redeemed.link, terminal, stop.signal)
    }
    if (command.kind === 'hosts-pair') {
      return await pairHostDiscovered(
        client,
        command.relayId,
        command.reverse,
        terminal,
        stop.signal,
      )
    }
    return await addHostSsh(client, command.address, terminal, stop.signal)
  } catch (error) {
    if (error instanceof ControlError) throw new Failure(error.message)
    throw error
  } finally {
    questions.close()
    process.off('SIGINT', abort)
  }
}
