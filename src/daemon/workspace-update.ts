// Run outside the daemon's systemd unit so replacing it cannot interrupt the installer.
import { execFile } from 'node:child_process'
import { readFile } from 'node:fs/promises'
import os from 'node:os'
import path from 'node:path'
import { setTimeout as delay } from 'node:timers/promises'
import { promisify } from 'node:util'
import { callControl } from './control'
import { controlSocketPath, DATA_ENV } from './paths'
import { readWorkspaceBinding } from './workspace'
import {
  previousWorkspaceRevision,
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
  for (;;) {
    const allowResume = resume && performance.now() - start >= 30_000
    const sample = await workspaceRestartSample(socket)
    const sessions = sample && workspaceRestartSessions(sample.work, allowResume)
    if (sample && sessions) {
      await delay(2_000)
      const check = await workspaceRestartPlan(socket, allowResume)
      if (check?.pid === sample.pid && JSON.stringify(check.sessions) === JSON.stringify(sessions))
        return true
    } else if (sample && canStopService) {
      const pid = openCodeServicePid(sample.work)
      const stop = pid && (await prepareIdleOpenCodeStop(pid))
      if (stop) {
        await delay(2_000)
        const check = await workspaceRestartSample(socket)
        if (check?.pid === sample.pid && openCodeServicePid(check.work) === pid && (await stop())) {
          // Even a successful stop must pass two fresh checks with no blocking processes.
          canStopService = false
          continue
        }
      }
    }
    if (!wait || performance.now() >= deadline) return false
    await delay(15_000)
  }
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
    { encoding: 'buffer', maxBuffer: 32 * 1024 },
  )
  return stdout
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
  const url = `${to}/workspace/install.sh`
  const [installer, signature] = await Promise.all([download(url), download(url + '.sig')])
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
  const url = `${binding.origin}/workspace/install.sh`
  const [installer, signature] = await Promise.all([download(url), download(url + '.sig')])
  if (!workspaceRelease(installer, signature, key, binding.origin, Number(installed))) return
  // Stage the signed package even during a turn. The installer guards activation
  // under the install lock, after downloading and verifying the archive.
  const { stdout, stderr } = await exec('/bin/sh', [
    '-c',
    installer.toString('utf8'),
    'sh',
    '--auto-upgrade',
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
