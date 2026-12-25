// Run outside the daemon's systemd unit so replacing it cannot interrupt the installer.
import { execFile } from 'node:child_process'
import { lstat, readFile } from 'node:fs/promises'
import os from 'node:os'
import path from 'node:path'
import { setTimeout as delay } from 'node:timers/promises'
import { promisify } from 'node:util'
import { callControl } from './control'
import { controlSocketPath, DATA_ENV } from './paths'
import { readWorkspaceBinding } from './workspace'
import {
  previousWorkspaceRevision,
  restartFingerprint,
  workspaceWaitReason,
  workspaceRestartPlan,
  workspaceRestartSample,
  workspaceRestartSessions,
} from './workspace-idle'
import { openCodeServicePid, prepareIdleOpenCodeStop } from './workspace-opencode'
import { writeFileAtomic } from '../main/json-file'
import { verifyMigrationRelease, workspaceRelease } from './workspace-release'

const exec = promisify(execFile)
const base = path.join(os.homedir(), '.local', 'share', 'tutti')
const data = path.join(base, 'data')

// Bound the local checks so systemd still has time for a failed launch and rollback.
async function waitForRestart(directory: string, wait: boolean, resume: boolean): Promise<boolean> {
  const socket = controlSocketPath(directory)
  if (!socket) return false
  const start = performance.now()
  const deadline = start + 4 * 60_000
  const target = Number(process.env.TUTTI_WORKSPACE_RESUME_REVISION)
  let canStopService = wait && resume && !!(await previousWorkspaceRevision(directory, target))
  let lastStatus = ''
  let lastReport = 0
  for (;;) {
    const sample = await workspaceRestartSample(socket).catch(() => null)
    const allowResume =
      resume &&
      !!sample &&
      sample.work.sessions.every((s) => s.turnStartedAt && Date.now() - s.turnStartedAt >= 30_000)
    const reason = workspaceWaitReason(sample?.work)
    if (wait && target && (reason !== lastStatus || Date.now() - lastReport >= 20_000)) {
      lastStatus = reason
      lastReport = Date.now()
      await writeFileAtomic(
        path.join(directory, 'update-wait.json'),
        JSON.stringify({ target, reason, at: lastReport }),
        0o600,
      ).catch(() => {})
    }
    const sessions = sample && workspaceRestartSessions(sample.work, allowResume)
    if (sample && sessions) {
      await delay(2_000)
      const check = await workspaceRestartPlan(socket, allowResume).catch(() => null)
      if (
        check?.pid === sample.pid &&
        JSON.stringify(check.sessions) === JSON.stringify(sessions)
      ) {
        if (wait && process.env.TUTTI_WORKSPACE_PLAN) {
          await writeFileAtomic(process.env.TUTTI_WORKSPACE_PLAN, restartFingerprint(check), 0o600)
        }
        return true
      }
    } else if (sample && canStopService) {
      const pid = openCodeServicePid(sample.work, allowResume)
      const stop = pid && (await prepareIdleOpenCodeStop(pid))
      if (stop) {
        await delay(2_000)
        const check = await workspaceRestartSample(socket)
        if (
          check?.pid === sample.pid &&
          openCodeServicePid(check.work, allowResume) === pid &&
          (await stop())
        ) {
          // Even a successful stop must pass two fresh checks with no blocking processes.
          canStopService = false
          continue
        }
      }
    }
    if (!wait || performance.now() >= deadline) return false
    // Sample between successive tool calls instead of missing a short safe window.
    await delay(
      resume && sample?.work.sessions.length && !sample.work.terminals.length ? 2500 : 12_000,
    )
  }
}

const INSTALLER_LIMIT = 32 * 1024
const SIGNATURE_SIZE = 64

async function updateHelper(): Promise<string | null> {
  if (process.platform !== 'linux' || (process.arch !== 'x64' && process.arch !== 'arm64'))
    return null
  const arch = process.arch === 'x64' ? 'amd64' : 'arm64'
  const helper = path.join(__dirname, `tutti-update-${arch}`)
  const stat = await lstat(helper).catch(() => null)
  if (!stat?.isFile() || stat.uid !== process.getuid?.()) return null
  return [0o700, 0o750, 0o755].includes(stat.mode & 0o7777) ? helper : null
}

async function download(url: string): Promise<Buffer> {
  const { stdout } = await exec(
    'curl',
    [
      '-q',
      '--fail',
      '--silent',
      '--show-error',
      '--connect-timeout',
      '10',
      '--max-time',
      '30',
      url,
    ],
    { encoding: 'buffer', maxBuffer: INSTALLER_LIMIT },
  )
  return stdout
}

async function downloadRelease(origin: string, key: string) {
  const helper = await updateHelper()
  if (helper) {
    try {
      const { stdout } = await exec(helper, ['release', origin, key], {
        encoding: 'buffer',
        maxBuffer: INSTALLER_LIMIT + SIGNATURE_SIZE,
        timeout: 35_000,
      })
      // Keep the signature attached so the caller authenticates the exact bytes it will run.
      return {
        signature: stdout.subarray(0, SIGNATURE_SIZE),
        installer: stdout.subarray(SIGNATURE_SIZE),
      }
    } catch (error) {
      const code = error && typeof error === 'object' && 'code' in error && error.code
      // Only an unavailable helper or a curl-specific network configuration allows fallback.
      if (code !== 78 && code !== 'ENOENT' && code !== 'EACCES')
        throw new Error('Workspace release download or verification failed', { cause: error })
    }
  }
  const url = `${origin}/workspace/install.sh`
  const [installer, signature] = await Promise.all([download(url), download(url + '.sig')])
  return { installer, signature }
}

async function prepareMigration(
  directory: string,
  from: string,
  to: string,
  revision: number,
  key: string,
  staged: string,
) {
  const binding = await readWorkspaceBinding(directory)
  if (!binding || binding.origin !== from) throw new Error('Workspace binding changed')
  const { installer, signature } = await downloadRelease(to, key)
  verifyMigrationRelease(installer, signature, key, from, to, revision)
  await writeFileAtomic(staged, JSON.stringify({ ...binding, origin: to }), 0o600)
  await writeFileAtomic(
    path.join(directory, 'remote', 'workspace.json.trial'),
    JSON.stringify({ from, to, familyId: binding.familyId, expires: Date.now() + 120_000 }),
    0o600,
  )
}

async function main(): Promise<void> {
  if (process.getuid?.() === 0) throw new Error('Run as the workspace user')
  if (process.argv[2] === '--prepare-migration') {
    const [, , , from, to, revision, key, staged] = process.argv
    await prepareMigration(process.env[DATA_ENV] ?? data, from, to, Number(revision), key, staged)
    return
  }
  if (process.argv[2] === '--connected') {
    const socket = controlSocketPath(process.env[DATA_ENV] ?? data)
    if (!socket) throw new Error('Invalid workspace control socket')
    const status = await callControl(socket, 'status', undefined, 3000)
    if (
      !status.service ||
      status.stopping ||
      status.relay?.state !== 'on' ||
      !status.relay.relays.some(
        (r) => r.url === process.argv[3] && r.connection.state === 'connected',
      )
    ) {
      process.exitCode = 75
    }
    return
  }
  if (process.argv[2] === '--idle' || process.argv[2] === '--wait-idle') {
    const directory = process.env[DATA_ENV] ?? data
    if (
      !(await waitForRestart(
        directory,
        process.argv[2] === '--wait-idle',
        process.argv[3] === '--resume-safe',
      ))
    ) {
      console.log('Workspace still in use or not ready. Keeping the running service.')
      process.exitCode = 75
    }
    return
  }
  const confirmed = process.argv[2] === '--force-revision' ? Number(process.argv[3]) : undefined
  if (confirmed !== undefined) {
    if (!Number.isSafeInteger(confirmed) || confirmed <= 0)
      throw new Error('Invalid update revision')
    // A scheduled update may already be in its four-minute safe wait.
    // Never interrupt it or bypass the lock in the signed installer.
    await exec('flock', ['-w', '270', path.join(base, 'install.lock'), 'true'], { timeout: 275000 })
  }
  const binding = await readWorkspaceBinding(data)
  if (!binding) return
  // Price snapshots are data. Refresh even when sessions keep a release upgrade on hold.
  try {
    const { stdout } = await exec(
      process.execPath,
      [
        path.join(base, 'current', 'daemon', 'update-prices.mjs'),
        '--if-changed',
        '--target',
        path.join(data, 'state', 'prices.json'),
      ],
      { timeout: 45000 },
    )
    console.log(stdout.trim())
  } catch {
    console.warn('Price refresh failed. Keeping the last valid snapshot.')
  }
  const [key, installed] = (await readFile(path.join(base, 'update-trust'), 'utf8'))
    .trim()
    .split('\n')
  if (!key) throw new Error('Missing workspace update key')
  const { installer, signature } = await downloadRelease(binding.origin, key)
  if (!workspaceRelease(installer, signature, key, binding.origin, Number(installed), confirmed))
    return
  const work =
    confirmed === undefined
      ? null
      : await workspaceRestartSample(controlSocketPath(data) ?? '').catch(() => null)
  if (confirmed !== undefined && (!work || work.work.incomplete))
    throw new Error('Workspace state is unavailable')
  const force = work && workspaceRestartSessions(work.work, true) === null
  // Stage the signed package even during a turn. The installer guards activation
  // under the install lock, after downloading and verifying the archive.
  const { stdout, stderr } = await exec('/bin/sh', [
    '-c',
    installer.toString('utf8'),
    'sh',
    force ? '--upgrade' : '--auto-upgrade',
  ]).catch((error: unknown) => {
    const detail =
      error && typeof error === 'object' && 'stderr' in error
        ? String(error.stderr).trim().split('\n').at(-1)?.slice(0, 240)
        : undefined
    throw new Error(detail || 'Workspace installer failed', { cause: error })
  })
  console.log((stdout || stderr).trim())
}

void main().catch((error: unknown) => {
  // execFile errors can include the entire installer and subprocess environment details.
  const message = error instanceof Error ? error.message.split('\n')[0] : 'Update failed'
  console.error(message)
  process.exitCode = 1
})
