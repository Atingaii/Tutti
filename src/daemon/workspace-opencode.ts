import { execFile } from 'node:child_process'
import { readFile, readdir, readlink, stat } from 'node:fs/promises'
import os from 'node:os'
import path from 'node:path'
import { promisify } from 'node:util'
import type { DaemonBusyWorkReport } from './control'
import { workspaceRestartSessions } from './workspace-idle'

const exec = promisify(execFile)

/** A detached server is a candidate for a graceful stop, never evidence of an idle host. */
export function openCodeServicePid(work: DaemonBusyWorkReport, allowResume = false): number | null {
  if (
    work.incomplete !== false ||
    !work.systemdCgroupKill ||
    work.sessions.some((s) => s.agentId.split('~')[0] === 'opencode') ||
    !workspaceRestartSessions({ ...work, terminals: [] }, allowResume) ||
    work.terminals.length !== 1
  )
    return null
  const { id, pid, background, title } = work.terminals[0]!
  return pid &&
    pid > 1 &&
    Number.isSafeInteger(pid) &&
    background &&
    id === `cgroup:${pid}` &&
    /^opencode(?:\.exe)? serve --service$/.test(title)
    ? pid
    : null
}

export function idleOpenCodeResponse(text: string): boolean {
  try {
    const response = JSON.parse(text)
    const data = response?.data
    return (
      Object.keys(response).length === 1 &&
      data !== null &&
      typeof data === 'object' &&
      !Array.isArray(data) &&
      Object.keys(data).length === 0
    )
  } catch {
    return false
  }
}

// Do not execute a path taken from a terminal title, argv or a project directory.
function installedBinary(exe: string, home: string): boolean {
  return [path.join(home, '.opencode'), path.join(home, '.local'), '/usr/local', '/usr'].some(
    (prefix) =>
      exe === path.join(prefix, 'bin/opencode') ||
      exe === path.join(prefix, 'lib/node_modules/@opencode/cli/bin/opencode.exe'),
  )
}

async function serviceIdentity(pid: number, exe: string, state: string) {
  const proc = `/proc/${pid}`
  if ((await readlink(`${proc}/exe`)) !== exe || (await stat(proc)).uid !== process.getuid?.())
    return null
  const argv = await readFile(`${proc}/cmdline`, 'utf8')
  if (argv !== [exe, 'serve', '--service', ''].join('\0')) return null
  // busy.get lists only the roots of detached process trees. A shell or tool below
  // the server can survive the end of a turn and must still block the upgrade.
  const tasks = await readdir(`${proc}/task`)
  const children = await Promise.all(
    tasks.map((tid) => readFile(`${proc}/task/${tid}/children`, 'utf8')),
  )
  if (!tasks.length || children.some((text) => text.trim())) return null
  const service: { pid?: unknown; id?: unknown; url?: unknown } = JSON.parse(
    await readFile(state, 'utf8'),
  )
  if (
    service.pid !== pid ||
    typeof service.id !== 'string' ||
    !service.id ||
    typeof service.url !== 'string' ||
    !/^http:\/\/127\.0\.0\.1:[1-9]\d{0,4}$/.test(service.url)
  )
    return null
  return { id: service.id, url: service.url }
}

/** Only the signed Linux installer calls this. All other restart checks remain read-only. */
export async function prepareIdleOpenCodeStop(pid: number) {
  if (process.platform !== 'linux') return null
  try {
    const home = os.homedir()
    const exe = await readlink(`/proc/${pid}/exe`)
    if (!installedBinary(exe, home)) return null
    const xdg = process.env.XDG_STATE_HOME
    const state = path.join(
      xdg && path.isAbsolute(xdg) ? xdg : path.join(home, '.local/state'),
      'opencode/service.json',
    )
    const service = await serviceIdentity(pid, exe, state)
    if (!service) return null
    // Use the CLI's own local authentication. Never inherit a server override or
    // put a password on the command line. No session text is requested.
    const run = (args: string[]) =>
      exec(exe, args, {
        cwd: home,
        env: {
          HOME: home,
          PATH: '/usr/bin:/bin',
          XDG_STATE_HOME: xdg,
          XDG_CONFIG_HOME: process.env.XDG_CONFIG_HOME,
          XDG_DATA_HOME: process.env.XDG_DATA_HOME,
          XDG_CACHE_HOME: process.env.XDG_CACHE_HOME,
          XDG_RUNTIME_DIR: process.env.XDG_RUNTIME_DIR,
          OPENCODE_DISABLE_AUTOUPDATE: '1',
          OPENCODE_DISABLE_MODELS_FETCH: '1',
        },
        timeout: 3000,
        maxBuffer: 64 * 1024,
      })
    const stillIdle = async () => {
      // The API command can start a server. First check that the existing one is live.
      if ((await run(['service', 'status'])).stdout.trim() !== service.url) return false
      if ((await serviceIdentity(pid, exe, state))?.id !== service.id) return false
      const { stdout } = await run(['api', 'GET', '/api/session/active'])
      return (
        idleOpenCodeResponse(stdout) && (await serviceIdentity(pid, exe, state))?.id === service.id
      )
    }
    if (!(await stillIdle())) return null
    return async () => {
      try {
        if (!(await stillIdle())) return false
        await run(['service', 'stop'])
        return true
      } catch {
        return false
      }
    }
  } catch {
    return null
  }
}
