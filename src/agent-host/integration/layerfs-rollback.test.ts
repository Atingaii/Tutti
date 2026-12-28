// Run this exact file against the candidate, the previous host and the candidate again.
// The caller owns and backs up one private fixture between processes. No user data is accepted.
import assert from 'node:assert/strict'
import { execFile } from 'node:child_process'
import { createHash, randomUUID } from 'node:crypto'
import { lstat, mkdir, readdir, readFile, realpath, writeFile } from 'node:fs/promises'
import { basename, join } from 'node:path'
import { promisify } from 'node:util'
import { it, vi } from 'vitest'
import { startTestHost, type TestPort } from '../testing/harness'

const stage = process.env.TUTTI_TEST_LAYERFS_ROLLBACK
const base = process.env.TUTTI_TEST_LAYERFS_FIXTURE
const initial = 'The original session before switching versions'
const content = (text: string) => [{ type: 'text' as const, text }]
const hash = (bytes: Buffer) => createHash('sha256').update(bytes).digest('hex')
const operation = (sessionId: string, generation: number) => ({
  sessionId,
  generation,
  operationId: randomUUID(),
})

async function git(cwd: string, ...args: string[]) {
  const result = await promisify(execFile)(
    'git',
    ['-c', 'user.name=Lab', '-c', 'user.email=lab@example.invalid', ...args],
    {
      cwd,
      env: {
        PATH: process.env.PATH,
        HOME: process.env.HOME,
        LC_ALL: 'C',
        GIT_CONFIG_NOSYSTEM: '1',
        GIT_CONFIG_GLOBAL: '/dev/null',
        GIT_TERMINAL_PROMPT: '0',
      },
    },
  )
  return result.stdout.trim()
}

async function settled(client: TestPort, sessionId: string) {
  await client.open(sessionId)
  await client.until(
    () =>
      client.entries(sessionId).some((e) => e.kind === 'turn_end') &&
      client.summary(sessionId)?.status === 'ready',
    60_000,
  )
  assert.equal(client.entries(sessionId).filter((e) => e.kind === 'user').length, 1)
}

async function create(client: TestPort, projectPath: string) {
  await client.request('projects.add', { path: projectPath })
  const baseOid = await git(projectPath, 'rev-parse', 'HEAD')
  const cap = await client.request('layerfs.capabilities', {
    protocol: 1,
    projectPath,
    verify: true,
  })
  assert(cap.enabled && cap.verified && cap.baseOid === baseOid)
  const item = await client.request('sessions.createLayerfs', {
    agentId: 'fake-agent',
    projectPath,
    baseOid,
    intentId: randomUUID(),
    requestId: randomUUID(),
    prompt: content(initial),
  })
  const sessionId = item.id
  await settled(client, sessionId)
  assert.equal(item.layerfs?.phase, 'ready')
  const cwd = item.layerfs.cwd
  assert.notEqual(cwd, projectPath)
  await writeFile(join(cwd, 'tracked'), 'review only\n')
  await git(cwd, 'add', 'tracked')
  await git(cwd, 'commit', '-m', 'candidate')
  const { token, tip, branch } = await client.request('layerfs.previewDelivery', {
    sessionId,
    generation: 1,
  })
  const delivery = await client.request('layerfs.deliver', { ...operation(sessionId, 1), token })
  assert.equal(delivery.deliveredBranch, branch)
  await writeFile(join(cwd, 'unsent'), 'pending changes\n')
  assert(delivery.checkpoint)
  const saved = await client.request('layerfs.save', {
    ...operation(sessionId, 1),
    expectedCommit: delivery.checkpoint,
  })
  assert(saved.checkpoint && saved.checkpoint !== delivery.checkpoint)
  const paused = await client.request('layerfs.suspend', operation(sessionId, 1))
  assert.equal(paused.phase, 'suspended')
  assert.equal(paused.fsDirty, false)
  assert.equal(paused.gitDirty, true)
  return { sessionId, baseOid, tip, branch, checkpoint: saved.checkpoint, cwd }
}

type RecordOfRun = Awaited<ReturnType<typeof create>> & {
  index: string
  prefix: string
  digest: string
}
async function checkIsolation(root: string, projectPath: string, state: RecordOfRun) {
  assert.equal(await git(projectPath, 'rev-parse', 'HEAD'), state.baseOid)
  assert.equal(await git(projectPath, 'rev-parse', state.branch), state.tip)
  assert.equal(await git(projectPath, 'show', state.branch + ':tracked'), 'review only')
  assert.equal(await readFile(join(projectPath, 'tracked'), 'utf8'), 'original\n')
  assert.equal(await git(projectPath, 'status', '--porcelain'), '')
  assert.deepEqual(await readdir(join(root, 'layerfs', 'views')), [])
  const legacy = await readFile(join(root, 'state', 'sessions.json'), 'utf8').catch(
    (err: NodeJS.ErrnoException) => {
      if (err.code !== 'ENOENT') throw err
      return ''
    },
  )
  assert(!legacy.includes(state.sessionId))
  assert.equal(hash(await readFile(join(root, 'state', 'layerfs-sessions.v1.json'))), state.index)
  assert.equal(hash(await readFile(state.prefix)), state.digest)
}

async function ordinary(client: TestPort, projectPath: string) {
  const params = {
    projectPath,
    agentId: 'fake-agent' as const,
    prompt: content('A legacy message'),
  }
  const local = await client.request('sessions.create', { ...params, requestId: randomUUID() })
  await settled(client, local.id)
  const wt = await client.request('sessions.create', {
    ...params,
    requestId: randomUUID(),
    worktree: { branch: 'example', base: 'main' },
  })
  await settled(client, wt.id)
  assert(wt.worktree)
  const folder = wt.worktree.cwd ?? wt.worktree.path
  assert.notEqual(folder, projectPath)
  await writeFile(join(folder, 'tracked'), 'legacy worktree\n')
  return { local: local.id, worktree: wt.id, folder }
}

// Keep every phase usable by the previous release. No LayerFS module is loaded by the fixture.
it.runIf(stage && base)(
  'retains the suspended workspace, its frozen context and its review ref across a downgrade',
  async () => {
    assert(base && stage && ['prepare', 'previous', 'reopen'].includes(stage))
    assert(process.platform === 'linux' && process.getuid?.())
    const dir = await realpath(base)
    const info = await lstat(dir)
    assert(
      /^tutti-rb\.[a-zA-Z0-9]{6,16}$/.test(basename(dir)) &&
        info.uid === process.getuid?.() &&
        (info.mode & 0o077) === 0,
    )
    const root = join(dir, 'data'),
      projectPath = join(dir, 'repo')
    const current = join(dir, 'prepared.json'),
      legacy = join(dir, 'previous.json')
    const index = join(root, 'state', 'layerfs-sessions.v1.json')
    if (stage === 'prepare') {
      assert.deepEqual(await readdir(dir), [])
      await mkdir(projectPath)
      await git(projectPath, 'init', '-b', 'main', '--template=')
      await writeFile(join(projectPath, 'tracked'), 'original\n')
      await git(projectPath, 'add', 'tracked')
      await git(projectPath, 'commit', '-m', 'initial')
      await mkdir(root)
    } else {
      assert.equal(await realpath(root), root)
      assert.equal(await realpath(projectPath), projectPath)
      await checkIsolation(root, projectPath, JSON.parse(await readFile(current, 'utf8')))
    }
    vi.stubEnv('TUTTI_LAYERFS', stage === 'prepare' ? '1' : '0')
    if (stage !== 'previous') {
      const binary = process.env.TUTTI_TEST_LAYERFS_BIN
      assert(binary)
      vi.stubEnv('TUTTI_LAYERFS_BIN', binary)
    }
    const instance = await startTestHost({
      userDataPath: root,
      projectDir: projectPath,
      onTerminalCall: () => ({ result: { kind: 'closed' } }),
    })
    try {
      const client = instance.connect()
      if (stage === 'prepare') {
        const result = await create(client, projectPath)
        await instance.stop()
        const raw = await readFile(index)
        const parsed = JSON.parse(raw.toString()) as {
          contents: { sessions: { id: string; promptPrefixRef?: { hash: string } }[] }
        }
        const ref = parsed.contents.sessions.find((s) => s.id === result.sessionId)?.promptPrefixRef
        assert(ref && /^[0-9a-f]{64}$/.test(ref.hash))
        const names = ['prompt-prefixes', 'layerfs-prompt-prefixes']
        const candidates = names.map((name) => join(root, 'state', name, ref.hash + '.json'))
        const files = await Promise.all(
          candidates.map(async (file) =>
            (await lstat(file).catch(() => null))?.isFile() ? file : null,
          ),
        )
        const prefix = files.find((file) => !!file)
        assert(prefix, 'The frozen prefix must exist before switching versions')
        const state: RecordOfRun = {
          ...result,
          prefix,
          index: hash(raw),
          digest: hash(await readFile(prefix)),
        }
        await checkIsolation(root, projectPath, state)
        await writeFile(current, JSON.stringify(state), { mode: 0o600, flag: 'wx' })
        return
      }
      const state: RecordOfRun = JSON.parse(await readFile(current, 'utf8'))
      const list = await client.request('sessions.list', {})
      const { sessionId } = state
      if (stage === 'previous') {
        assert(!list.some((s) => s.id === sessionId))
        assert(!('layers' in instance.host), 'Use an unmodified previous host')
        await checkIsolation(root, projectPath, state)
        const old = await ordinary(client, projectPath)
        await instance.stop()
        await checkIsolation(root, projectPath, state)
        await writeFile(legacy, JSON.stringify(old), { mode: 0o600, flag: 'wx' })
        return
      }
      const old: Awaited<ReturnType<typeof ordinary>> = JSON.parse(await readFile(legacy, 'utf8'))
      for (const id of [old.local, old.worktree]) {
        assert.equal(list.filter((s) => s.id === id && !s.layerfs).length, 1)
        const snapshot = await client.open(id)
        assert(JSON.stringify(snapshot.entries).includes('A legacy message'))
      }
      assert.equal(await readFile(join(old.folder, 'tracked'), 'utf8'), 'legacy worktree\n')
      const item = list.find((s) => s.id === sessionId)
      assert(item && item.layerfs?.phase === 'suspended')
      assert.equal(item.layerfs.checkpoint, state.checkpoint)
      const snapshot = await client.open(sessionId)
      assert.equal(snapshot.entries.filter((e) => e.kind === 'user').length, 1)
      assert(JSON.stringify(snapshot.entries).includes(initial))
      assert.deepEqual(await readdir(join(root, 'layerfs', 'views')), [])
      const restored = await client.request('layerfs.resume', operation(sessionId, 1))
      assert.equal(restored.phase, 'ready')
      assert.notEqual(restored.cwd, state.cwd)
      assert.equal(await git(restored.cwd, 'rev-parse', 'HEAD'), state.tip)
      assert.equal(await readFile(join(restored.cwd, 'unsent'), 'utf8'), 'pending changes\n')
      assert.equal(
        (await client.request('layerfs.suspend', operation(sessionId, 2))).phase,
        'suspended',
      )
      assert.equal(await git(projectPath, 'rev-parse', state.branch), state.tip)
      assert.equal(await git(projectPath, 'rev-parse', 'HEAD'), state.baseOid)
      assert.equal(await readFile(join(old.folder, 'tracked'), 'utf8'), 'legacy worktree\n')
      assert.equal(hash(await readFile(state.prefix)), state.digest)
      await writeFile(join(dir, 'reopened'), state.index, { mode: 0o600, flag: 'wx' })
    } finally {
      await instance.stop()
      vi.unstubAllEnvs()
    }
  },
  240_000,
)
