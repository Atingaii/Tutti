// Run outside the daemon's systemd unit so replacing it cannot interrupt the installer.
import { execFile } from 'node:child_process'
import { readFile } from 'node:fs/promises'
import os from 'node:os'
import path from 'node:path'
import { promisify } from 'node:util'
import { callControl } from './control'
import { controlSocketPath, DATA_ENV } from './paths'
import { readWorkspaceBinding } from './workspace'
import { writeFileAtomic } from '../main/json-file'
import { verifyMigrationRelease, workspaceRelease } from './workspace-release'

const exec = promisify(execFile)
const base = path.join(os.homedir(), '.local', 'share', 'tutti')
const data = path.join(base, 'data')

async function idle(directory = data): Promise<boolean> {
  const socket = controlSocketPath(directory)
  if (!socket) return false
  const status = await callControl(socket, 'status', undefined, 5000)
  if (
    !status.service ||
    status.stopping ||
    status.hosts.agent.state !== 'ready' ||
    status.hosts.remote.state !== 'ready' ||
    !['idle', 'ready'].includes(status.hosts.terminal.state) ||
    status.relay?.state !== 'on' ||
    !status.relay.relays.some((relay) => relay.connection.state === 'connected')
  ) {
    console.log('Workspace is not ready. Deferring update until the next check.')
    return false
  }
  // Older services return empty lists after two seconds without a reply.
  const work = await callControl(socket, 'busy.get', {}, 1750)
  if (work.incomplete || work.sessions.length || work.terminals.length) {
    console.log('Workspace in use. Deferring update until the next check.')
    return false
  }
  return true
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
  if (process.argv[2] === '--idle') {
    // The installer checks the running service before moving the old workspace directory.
    if (!(await idle(process.env[DATA_ENV]))) process.exitCode = 75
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
  if (!(await idle())) return
  // Only the verified buffer is passed to sh. The installer checks the package hash
  // and checks busy work again after the download, while holding the install lock.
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
