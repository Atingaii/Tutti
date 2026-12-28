import { randomUUID } from 'node:crypto'
import type { LayerStart, LayerSummary } from '@shared/layerfs'
import { startTestHost, type TestHost } from '../testing/harness'
import { execFile } from 'node:child_process'
import { mkdir, readFile, readdir, rmdir, writeFile } from 'node:fs/promises'
import { join } from 'node:path'
import { createLayerFixture } from '../testing/layer-fixture'
import { promisify } from 'node:util'
import { expect, it, vi } from 'vitest'
import * as memory from '../idle-release'
import { AcpConnection } from '../acp/connection'
import { LayerError } from '../layerfs/failure'
import { actualMount, LayerRuntime, type Mounted } from '../layerfs/environment'
import { LayerCli } from '../layerfs/cli'
import { layerEnv, SeedPool, type Seed } from '../layerfs/seed'
import { observeStorageWrites } from '../storage'

const binary = process.env.TUTTI_TEST_LAYERFS_BIN

async function underPressure<T>(run: () => Promise<T>): Promise<T> {
  const pressure = vi
    .spyOn(memory, 'readMemory')
    .mockResolvedValue({ state: 'critical', available: 1 })
  try {
    return await run()
  } finally {
    pressure.mockRestore()
  }
}

it.runIf(binary)(
  'checks the installed LayerFS Linux protocol from seed through a local review ref',
  async () => {
    const { data, dispose } = await createLayerFixture('lf-')
    const env = layerEnv({ ...process.env, HOME: data })
    const runtime = new LayerRuntime(data, () => ({ ...env, TUTTI_LAYERFS_BIN: binary }))
    const src = join(data, 'repo')
    const git = async (cwd: string, ...args: string[]) =>
      (
        await promisify(execFile)(
          'git',
          ['-c', 'user.name=Test', '-c', 'user.email=test@example.invalid', ...args],
          { cwd, env },
        )
      ).stdout.trim()
    try {
      await mkdir(src)
      await git(src, 'init', '-b', 'main', '--template=')
      await writeFile(join(src, 'source.txt'), 'test\n')
      await git(src, 'add', '.')
      await git(src, 'commit', '-m', 'source')
      await writeFile(join(src, 'source.txt'), 'not committed\n')
      await runtime.verify()
      const source = await runtime.git.source(src)
      expect(await runtime.capabilities(true, false, src)).toMatchObject({
        verified: true,
        baseOid: source.oid,
        version: '2.0.1',
      })
      const seeds = new Map<string, Seed>()
      const pool = new SeedPool(
        'sample',
        runtime.staging,
        (k) => seeds.get(k),
        async (s) => {
          seeds.set(s.key, s)
        },
      )
      const prepare = () => pool.prepare(runtime.git, runtime.cli, source)
      const [one, two] = await Promise.all([prepare(), prepare()])
      expect(one).toEqual(two)
      expect(seeds.size).toBe(1)
      const { project, base } = one
      const cli = runtime.cli.as('tutti-lab')
      await cli.fork(project, 'test', 'main', base)
      const mount = await runtime.mount(cli, project, 'test', base, 'test')
      await runtime.git.startBranch(mount.path, 'tutti/one', source.oid)
      const saved = await cli.save(mount.handle, 'test', base, 'init')
      expect((await cli.receipt(project, saved)).parent).toBe(base)
      expect(await readFile(join(mount.path, 'source.txt'), 'utf8')).toBe('test\n')
      await writeFile(join(mount.path, 'source.txt'), 'test two\n')
      await git(mount.path, 'add', 'source.txt')
      await git(mount.path, 'commit', '-m', 'change')
      const tip = await cli.save(mount.handle, 'test', saved, 'change')
      expect(await cli.diff(project, tip, saved)).toContainEqual(
        expect.objectContaining({ path: '/source.txt' }),
      )
      expect(await cli.file(project, 'test', tip, '/source.txt')).toBe('test two\n')
      expect((await cli.log(project, 'test', tip)).commits).toContain(tip)
      await runtime.unmount(project, { ...mount, commit: tip })
      const restored = await runtime.mount(cli, project, 'test', tip, 'next')
      expect(mount.id).not.toBe(restored.id)
      const input = {
        owner: 'lab',
        binding: 'one',
        generation: 2,
        target: restored.path,
        branch: 'tutti/one',
        source,
      }
      const preview = await runtime.delivery.preview(input)
      const approved = runtime.delivery.claim(input, preview.token)
      await runtime.delivery.publish(input, approved, async () => {})
      expect(await git(src, 'show', preview.branch + ':source.txt')).toBe('test two')
      expect(await readFile(join(src, 'source.txt'), 'utf8')).toBe('not committed\n')
      await runtime.unmount(project, restored)
    } finally {
      runtime.close()
      await dispose()
    }
  },
  240_000,
)

it.runIf(binary)(
  'releases an empty mount directory and a committed verification whose reply was lost',
  async () => {
    const { data, dispose } = await createLayerFixture('lp-')
    const runtime = new LayerRuntime(data, () => ({
      ...process.env,
      HOME: data,
      TUTTI_LAYERFS_BIN: binary,
    }))
    const mount = runtime.mount.bind(runtime)
    const record: { active?: { project: string; mount: Mounted }; saved?: string } = {}
    try {
      await runtime.ensure(true)
      const rejected = vi.spyOn(runtime.cli, 'mount').mockRejectedValueOnce(new LayerError('mount'))
      try {
        await expect(
          runtime.mount(runtime.cli, 'tutti/sample', 'test', 'a'.repeat(66), 'm-refused'),
        ).rejects.toMatchObject({ reason: 'mount' })
        expect.soft(await readdir(runtime.views)).toEqual([])
      } finally {
        rejected.mockRestore()
        await rmdir(join(runtime.views, 'm-refused')).catch((error: NodeJS.ErrnoException) => {
          if (error.code !== 'ENOENT') throw error
        })
      }
      const capture = vi.spyOn(runtime, 'mount').mockImplementation(async (...args) => {
        record.active = { project: args[1], mount: await mount(...args) }
        return record.active.mount
      })
      const save = LayerCli.prototype.save
      const lost = vi.spyOn(LayerCli.prototype, 'save').mockImplementationOnce(async function (
        this: LayerCli,
        ...args
      ) {
        record.saved = await save.call(this, ...args)
        throw new LayerError('unknown')
      })
      try {
        await expect(runtime.verify()).rejects.toMatchObject({ reason: 'unknown' })
        expect(lost).toHaveBeenCalledTimes(1)
        expect(record.saved).toMatch(/^[a-f0-9]{66}$/)
        expect(runtime.verified).toBe(false)
        expect(await readdir(runtime.views)).toEqual([])
      } finally {
        capture.mockRestore()
        lost.mockRestore()
      }
      await runtime.verify()
      expect(runtime.verified).toBe(true)
      expect(await readdir(runtime.views)).toEqual([])
    } finally {
      // The failing implementation can leave this fixture mounted. Only release our own clean view.
      const { active, saved } = record
      if (active && saved && (await actualMount(active.mount.path)) === active.mount.identity) {
        await runtime.unmount(active.project, { ...active.mount, commit: saved })
      }
      runtime.close()
      await dispose()
    }
  },
  240_000,
)

function cwd(status: LayerSummary | undefined) {
  if (status?.phase !== 'ready')
    throw new Error('Workspace unavailable: ' + (status?.reason ?? status?.phase))
  return status.cwd
}

it.runIf(binary)(
  'persists and gates real LayerFS sessions, scoped history and review delivery across a host restart',
  async () => {
    const { data, dispose } = await createLayerFixture('lw-')
    const src = join(data, 'repo')
    const git = async (dir: string, ...args: string[]) =>
      (
        await promisify(execFile)(
          'git',
          ['-c', 'user.name=Test', '-c', 'user.email=lab@example.invalid', ...args],
          { cwd: dir, env: layerEnv({ ...process.env, HOME: data }) },
        )
      ).stdout.trim()
    let pty = false
    const terminalChecks: string[] = []
    let instance: TestHost | undefined
    const start = async () => {
      const h = await startTestHost({
        userDataPath: data,
        projectDir: src,
        onTerminalCall: (call) => {
          if (call.kind === 'workspaceIdle')
            terminalChecks.push(call.inspect ? 'status' : 'barrier')
          return call.kind === 'workspaceIdle' && !pty
            ? { result: { kind: 'closed' } }
            : { error: { code: 'restricted', message: 'Busy' } }
        },
      })
      instance = h
      return h
    }
    const operation = (sessionId: string, generation = 1) => ({
      sessionId,
      generation,
      operationId: randomUUID(),
    })
    try {
      vi.stubEnv('TUTTI_LAYERFS_BIN', binary!)
      vi.stubEnv('TUTTI_LAYERFS', '1')
      await mkdir(join(src, 'src'), { recursive: true })
      await git(src, 'init', '-b', 'main', '--template=')
      await writeFile(join(src, 'src/data.txt'), 'v0\n')
      await git(src, 'add', 'src')
      await git(src, 'commit', '-m', 'initial')
      const baseOid = await git(src, 'rev-parse', 'HEAD')
      await writeFile(join(src, 'src/data.txt'), 'private edits\n')
      const h = await start()
      const window = h.connect(),
        duplicate = h.connect()
      const device = { name: 'Phone', id: 'c'.repeat(32) }
      const legacy = h.connect(device)
      const peer = h.connect({ ...device, id: 'f'.repeat(32), layerfsV1: true })
      await window.request('projects.add', { path: src })
      expect(await window.request('projects.noProject', undefined)).toMatchObject({
        layerfs: 'enabled',
      })
      expect(await legacy.request('projects.noProject', undefined)).not.toHaveProperty('layerfs')
      const query = { protocol: 1 as const, projectPath: src }
      await expect(legacy.request('layerfs.capabilities', query)).rejects.toThrow()
      expect(
        await window.request('layerfs.capabilities', { ...query, verify: true }),
      ).toMatchObject({ verified: true, enabled: true, baseOid })
      const params = (): LayerStart => ({
        requestId: randomUUID(),
        intentId: randomUUID(),
        agentId: 'fake-agent',
        baseOid,
        projectPath: src,
      })
      const input = {
        ...params(),
        prompt: [{ type: 'text' as const, text: 'Workspace continuity' }],
      }
      const low = vi
        .spyOn(h.host.layers.runtime, 'checkCapacity')
        .mockRejectedValueOnce(new LayerError('space'))
      try {
        await expect(window.request('sessions.createLayerfs', input)).rejects.toThrow(
          'LayerFS: space',
        )
        expect(await window.request('layerfs.operation', { intentId: input.intentId })).toBeNull()
        expect(h.host.layers.index.bindings.size).toBe(0)
      } finally {
        low.mockRestore()
      }
      const [a, repeated] = await Promise.all(
        [window, duplicate].map((port) => port.request('sessions.createLayerfs', input)),
      )
      expect(a.id).toBe(repeated.id)
      const reordered = await duplicate.request('sessions.createLayerfs', {
        prompt: [{ text: 'Workspace continuity', type: 'text' }],
        requestId: input.requestId,
        intentId: input.intentId,
        projectPath: src,
        baseOid,
        agentId: 'fake-agent',
      })
      expect(reordered.id).toBe(a.id)
      const root = cwd(a.layerfs)
      const sessionId = a.id
      await window.open(sessionId)
      await window.untilEntry(sessionId, (entry) => entry.kind === 'turn_end')
      await window.untilStatus(sessionId, 'ready')
      expect(window.entries(sessionId).filter((e) => e.kind === 'user')).toHaveLength(1)
      expect(await window.request('layerfs.operation', { intentId: input.intentId })).toMatchObject(
        { sessionId, stage: 'accepted' },
      )
      expect(await peer.request('layerfs.operation', { intentId: input.intentId })).toBeNull()
      await expect(
        window.request('sessions.createLayerfs', { ...input, language: 'zh-CN' }),
      ).rejects.toThrow()
      expect(await readFile(join(root, 'src/data.txt'), 'utf8')).toBe('v0\n')
      const pending = params()
      await underPressure(async () => {
        expect(await window.request('layerfs.capabilities', query)).toMatchObject({
          verified: false,
          reason: 'pressure',
        })
        await expect(window.request('sessions.createLayerfs', pending)).rejects.toThrow(
          'LayerFS: pressure',
        )
        expect(await window.request('layerfs.operation', { intentId: pending.intentId })).toBeNull()
        expect(h.host.layers.index.bindings.size).toBe(1)
        expect((await window.request('sessions.createLayerfs', input)).id).toBe(sessionId)
        expect(await window.request('layerfs.status', { sessionId })).toMatchObject({
          phase: 'ready',
          cwd: root,
        })
      })
      const second = await window.request('sessions.createLayerfs', pending)
      const target = second.id
      await window.open(target)
      await window.untilStatus(target, 'ready')
      await h.host.sessions.flush()
      const regularIndex = join(data, 'state', 'sessions.json')
      const writes: string[] = []
      const unsubscribe = observeStorageWrites(data, ({ file }) => writes.push(file))
      try {
        h.host.sessions.renameByAgent(target, 'Independent title', { ownSession: true })
        await h.host.sessions.flush()
      } finally {
        unsubscribe()
      }
      expect(writes).not.toContain(regularIndex)
      const stored: unknown = JSON.parse(
        await readFile(join(data, 'state', 'layerfs-sessions.v1.json'), 'utf8'),
      )
      expect(stored).toMatchObject({
        contents: {
          sessions: expect.arrayContaining([
            expect.objectContaining({ id: target, customTitle: 'Independent title' }),
          ]),
        },
      })
      expect(cwd(second.layerfs)).not.toBe(root)
      expect(h.host.sessions.toolFolder(sessionId)).toBe(root)
      expect(h.host.sessions.toolFolder(target)).toBe(cwd(second.layerfs))
      expect((await window.request('sessions.list', {})).filter((s) => s.layerfs)).toHaveLength(2)
      expect((await legacy.request('sessions.list', {})).map((s) => s.id)).not.toContain(sessionId)
      expect(await legacy.request('sessions.list', { since: 0 })).toMatchObject({ changed: [] })
      await expect(legacy.request('sessions.open', { sessionId })).rejects.toThrow()
      await expect(legacy.request('sessions.usages', { sessionIds: [sessionId] })).rejects.toThrow()
      await expect(legacy.request('fs.stat', { path: root })).rejects.toThrow()
      await expect(legacy.request('files.list', { projectPath: root })).rejects.toThrow()
      expect(await peer.request('sessions.list', { since: 1 })).toMatchObject({ full: true })
      const grant = {
        sessionId,
        target,
        details: true,
        paths: ['src'],
        history: true,
        durationMs: 600_000,
        fork: false,
      }
      await expect(peer.request('layerfs.share', grant)).rejects.toThrow()
      const grantId = (await window.request('layerfs.share', grant)).issued[0]!.id
      await window.request('layerfs.subscribe', { sessionId: target, grantId, paths: ['src'] })
      await window.request('files.create', { projectPath: root, path: 'new.txt', kind: 'file' })
      await window.request('files.write', {
        projectPath: root,
        path: 'new.txt',
        text: 'not shared\n',
        version: null,
      })
      await writeFile(join(root, 'src/data.txt'), 'v1\n')
      const initial = (await window.request('layerfs.status', { sessionId })).checkpoint!
      const save = { ...operation(sessionId), expectedCommit: initial }
      await expect(window.request('layerfs.suspend', operation(sessionId))).rejects.toThrow()
      const beforeTerminal = terminalChecks.length
      pty = true
      await expect(
        window.request('layerfs.save', { ...save, operationId: randomUUID() }),
      ).rejects.toThrow()
      const checkBusy = async () => {
        const active = await window.request('layerfs.status', { sessionId })
        expect(active).toMatchObject({
          phase: 'ready',
          reason: 'busy',
          checkpoint: initial,
          fsDirty: true,
          gitDirty: true,
        })
      }
      await checkBusy()
      await expect(window.request('layerfs.suspend', operation(sessionId))).rejects.toThrow(
        'LayerFS: busy',
      )
      await checkBusy()
      pty = false
      const idle = await window.request('layerfs.status', { sessionId })
      expect(idle).toMatchObject({ phase: 'ready', fsDirty: true, gitDirty: true })
      expect(idle.reason).toBeUndefined()
      const saved = await underPressure(() => window.request('layerfs.save', save))
      expect(saved).toMatchObject({ phase: 'ready', fsDirty: false, gitDirty: true })
      expect(terminalChecks.slice(beforeTerminal)).toEqual([
        'barrier',
        'status',
        'barrier',
        'status',
        'status',
        'barrier',
      ])
      expect(saved.checkpoint).not.toBe(initial)
      expect(await window.request('layerfs.save', save)).toEqual(saved)
      await expect(
        window.request('layerfs.save', { ...save, operationId: randomUUID() }),
      ).rejects.toThrow()
      await window.until(() =>
        window.events.some(
          (e) => e.type === 'layerfs.changed' && e.sessionId === target && e.count === 1,
        ),
      )
      const unread = { sessionId: target, unread: true }
      const page = await window.request('layerfs.query', unread)
      expect(page).toMatchObject({
        complete: true,
        unread: 1,
        events: [{ grantId, sessionId, paths: [{ path: 'src/data.txt', change: 'modified' }] }],
      })
      const file = {
        sessionId: target,
        grantId,
        eventId: page.events[0]!.eventId,
        path: 'src/data.txt',
      }
      expect(await window.request('layerfs.file', file)).toMatchObject({
        before: 'v0\n',
        after: 'v1\n',
        summaryOnly: false,
      })
      expect(
        await window.request('layerfs.compare', {
          sessionId: target,
          grantId,
          eventId: file.eventId,
        }),
      ).toMatchObject({
        source: saved.checkpoint,
        target: second.layerfs?.checkpoint,
        paths: [{ path: 'src/data.txt', change: 'modified' }],
        complete: true,
      })
      await expect(window.request('layerfs.file', { ...file, path: 'new.txt' })).rejects.toThrow()
      await expect(peer.request('layerfs.query', unread)).rejects.toThrow()
      await expect(peer.request('layerfs.file', file)).rejects.toThrow()
      await expect(
        peer.request('layerfs.ack', { sessionId: target, watermark: page.watermark }),
      ).rejects.toThrow()
      await expect(
        peer.request('layerfs.fork', { ...params(), sessionId, checkpoint: saved.checkpoint! }),
      ).rejects.toThrow()
      const fork = { ...params(), sessionId, checkpoint: saved.checkpoint! }
      await expect(window.request('layerfs.fork', { ...fork, grantId })).rejects.toThrow()
      await window.request('layerfs.ack', { sessionId: target, watermark: page.watermark })
      expect((await window.request('layerfs.query', unread)).unread).toBe(0)
      const child = await window.request('layerfs.fork', {
        ...fork,
        requestId: randomUUID(),
        intentId: randomUUID(),
      })
      const branch = cwd(child.layerfs)
      await window.open(child.id)
      await window.untilStatus(child.id, 'ready')
      expect(await readFile(join(branch, 'src/data.txt'), 'utf8')).toBe('v1\n')
      expect(await readFile(join(cwd(second.layerfs), 'src/data.txt'), 'utf8')).toBe('v0\n')
      // Automatic saves belong to one workspace and must not commit to its Git branch.
      const forkId = { sessionId: child.id }
      const enable = { ...operation(child.id), enabled: true }
      const gitBefore = await git(branch, 'rev-parse', 'HEAD')
      const before = await window.request('layerfs.status', forkId)
      expect(before.autoSave).toBeFalsy()
      expect(await window.request('layerfs.autoSave', enable)).toMatchObject({ autoSave: true })
      await expect(
        window.request('layerfs.autoSave', { ...enable, enabled: false }),
      ).rejects.toThrow('LayerFS: conflict')
      const turn = async (text: string) => {
        const ended = () => window.entries(child.id).filter((e) => e.kind === 'turn_end').length
        const count = ended()
        await writeFile(join(branch, 'src/data.txt'), text)
        await window.request('sessions.queue', {
          ...forkId,
          content: [{ type: 'text', text }],
          requestId: randomUUID(),
        })
        await window.until(() => ended() > count)
        await window.untilStatus(child.id, 'ready')
      }
      await turn('automatic')
      const after = await window.request('layerfs.status', forkId)
      expect(after).toMatchObject({
        phase: 'ready',
        autoSave: true,
        fsDirty: false,
        gitDirty: true,
      })
      expect(after.checkpoint).not.toBe(before.checkpoint)
      expect((await window.request('layerfs.history', forkId)).items[0]).toMatchObject({
        commit: after.checkpoint,
        parent: before.checkpoint,
      })
      expect(await git(branch, 'rev-parse', 'HEAD')).toBe(gitBefore)
      await window.request('layerfs.autoSave', { ...operation(child.id), enabled: false })
      await turn('manual')
      expect(await window.request('layerfs.status', forkId)).toMatchObject({
        autoSave: false,
        checkpoint: after.checkpoint,
        fsDirty: true,
      })
      await window.request('layerfs.save', {
        ...operation(child.id),
        expectedCommit: after.checkpoint!,
      })
      await window.request('layerfs.autoSave', { ...operation(child.id), enabled: true })
      expect((await window.request('layerfs.status', { sessionId })).autoSave).toBeFalsy()
      expect(await readFile(join(root, 'src/data.txt'), 'utf8')).toBe('v1\n')
      await window.request('layerfs.suspend', operation(child.id))
      await window.request('layerfs.suspend', operation(target))
      await window.request('layerfs.suspend', operation(sessionId))
      await expect(window.request('fs.stat', { path: root })).rejects.toThrow()
      await h.stop()
      expect(
        await readFile(join(data, 'state', 'sessions.json'), 'utf8').catch(() => ''),
      ).not.toContain(sessionId)
      vi.stubEnv('TUTTI_LAYERFS', '0')
      const restarted = await start()
      const again = restarted.connect()
      expect((await again.request('sessions.list', {})).filter((s) => s.layerfs)).toHaveLength(3)
      expect(await again.request('layerfs.status', forkId)).toMatchObject({
        phase: 'suspended',
        autoSave: true,
      })
      await expect(
        again.request('layerfs.autoSave', { ...operation(child.id), enabled: true }),
      ).rejects.toThrow('LayerFS: disabled')
      expect(
        await again.request('layerfs.autoSave', { ...operation(child.id), enabled: false }),
      ).toMatchObject({ phase: 'suspended', autoSave: false })
      expect(restarted.host.sessions.toolName(target)).toBe('Independent title')
      expect(restarted.host.sessions.toolFolder(sessionId)).toBeNull()
      expect(await again.request('layerfs.operation', { intentId: input.intentId })).toMatchObject({
        stage: 'accepted',
        sessionId,
      })
      expect((await again.request('layerfs.query', unread)).events).toHaveLength(0)
      await expect(again.request('sessions.createLayerfs', params())).rejects.toThrow()
      await again.request('layerfs.share', { sessionId, revoke: grantId })
      await expect(again.request('layerfs.file', file)).rejects.toThrow()
      // Opening history cannot require a live mount or a model catalog refresh.
      const snapshot = await again.request('sessions.open', { sessionId })
      expect(snapshot.session.status).toBe('closed')
      expect(snapshot.entries.filter((e) => e.kind === 'user')).toHaveLength(1)
      expect(JSON.stringify(snapshot.entries)).toContain('Workspace continuity')
      const empty = await again.request('sessions.open', { sessionId: target })
      expect(empty.session.status).toBe('closed')
      expect(empty.entries.filter((e) => e.kind === 'user')).toHaveLength(0)
      expect((await again.request('sessions.snapshot', { sessionId })).entries).toEqual(
        snapshot.entries,
      )
      expect(await readdir(join(data, 'layerfs', 'views'))).toEqual([])
      const resumed = await underPressure(() =>
        again.request('layerfs.resume', operation(sessionId)),
      )
      expect(resumed.generation).toBe(2)
      const next = cwd(resumed)
      expect(restarted.host.sessions.toolFolder(sessionId)).toBe(next)
      expect(restarted.host.sessions.toolFolder(target)).toBeNull()
      expect(
        (await again.request('sessions.open', { sessionId })).entries.filter(
          (e) => e.kind === 'user',
        ),
      ).toHaveLength(1)
      expect(next).not.toBe(root)
      await expect(again.request('files.list', { projectPath: root })).rejects.toThrow()
      await expect(again.request('layerfs.suspend', operation(sessionId))).rejects.toThrow()
      await expect(
        again.request('layerfs.previewDelivery', { sessionId, generation: 2 }),
      ).rejects.toThrow()
      await git(next, 'add', 'new.txt', 'src')
      await git(next, 'commit', '-m', 'isolated')
      const preview = await again.request('layerfs.previewDelivery', { sessionId, generation: 2 })
      expect(preview.files.map((f) => f.path).sort()).toEqual(['new.txt', 'src/data.txt'])
      const confirm = { ...operation(sessionId, 2), token: preview.token }
      expect(await again.request('layerfs.deliver', confirm)).toMatchObject({
        deliveredBranch: preview.branch,
      })
      expect(await again.request('layerfs.deliver', confirm)).toMatchObject({
        deliveredBranch: preview.branch,
      })
      expect(await git(src, 'rev-parse', preview.branch)).toBe(preview.tip)
      expect(await git(src, 'rev-parse', 'HEAD')).toBe(baseOid)
      expect(await readFile(join(src, 'src/data.txt'), 'utf8')).toBe('private edits\n')
      await again.request('layerfs.suspend', operation(sessionId, 2))
      expect(
        legacy.events.some((event) => event.type === 'session.summary' && !!event.summary.layerfs),
      ).toBe(false)
    } finally {
      await instance?.stop()
      vi.unstubAllEnvs()
      await dispose()
    }
  },
  300_000,
)

it.runIf(binary).each(['local', 'workspace'])(
  'delivers one subscribed checkpoint to the next authorized turn and forks that exact revision (%s)',
  async (mode) => {
    const { data, dispose } = await createLayerFixture('ls-')
    const projectPath = join(data, 'repo')
    const relative = 'src/api/parse.ts'
    const original = 'export const parse = (data: string) => data.length\n'
    const revised = original.replace('string', 'Uint8Array')
    const git = async (...args: string[]) =>
      (
        await promisify(execFile)(
          'git',
          ['-c', 'user.name=Test', '-c', 'user.email=test@example.invalid', ...args],
          {
            cwd: projectPath,
            env: layerEnv({ ...process.env, HOME: data }),
          },
        )
      ).stdout.trim()
    let instance: TestHost | undefined
    const prompt = vi.spyOn(AcpConnection.prototype, 'prompt')
    try {
      vi.stubEnv('TUTTI_LAYERFS_BIN', binary!)
      vi.stubEnv('TUTTI_LAYERFS', '1')
      await mkdir(join(projectPath, 'src/api'), { recursive: true })
      await mkdir(join(projectPath, 'docs'))
      await git('init', '-b', 'main', '--template=')
      await writeFile(join(projectPath, relative), original)
      await writeFile(join(projectPath, 'docs/index.md'), 'Notes\n')
      await git('add', 'src', 'docs')
      await git('commit', '-m', 'original')
      const baseOid = await git('rev-parse', 'HEAD')
      instance = await startTestHost({
        userDataPath: data,
        projectDir: projectPath,
        onTerminalCall: () => ({ result: { kind: 'closed' } }),
      })
      const browser = {
        name: 'Browser',
        id: 'a'.repeat(32),
        workspaceOwner: '9'.repeat(64),
        layerfsV1: true as const,
      }
      const client = instance.connect(mode === 'workspace' ? browser : undefined)
      const second =
        mode === 'workspace' ? instance.connect({ ...browser, id: 'b'.repeat(32) }) : undefined
      await client.request('projects.add', { path: projectPath })
      expect(
        await client.request('layerfs.capabilities', { protocol: 1, projectPath, verify: true }),
      ).toMatchObject({ verified: true, baseOid })
      const params = (): LayerStart => ({
        projectPath,
        baseOid,
        agentId: 'fake-agent',
        intentId: randomUUID(),
        requestId: randomUUID(),
      })
      async function create() {
        const request = params()
        const result = await client.request('sessions.createLayerfs', request)
        if (second) {
          const intent = { intentId: request.intentId }
          expect(await second.request('layerfs.operation', intent)).toBeNull()
          expect(await client.request('layerfs.operation', intent)).toMatchObject({
            sessionId: result.id,
          })
        }
        expect(
          await client.request('sessions.checkSend', {
            scope: 'sessions.createLayerfs',
            requestId: request.requestId,
          }),
        ).toEqual({ sent: true })
        await client.open(result.id)
        await client.untilStatus(result.id, 'ready')
        return { id: result.id, root: cwd(result.layerfs), initial: result.layerfs!.checkpoint! }
      }
      const a = await create(),
        b = await create(),
        c = await create()
      const sessionId = a.id
      const operation = (id: string) => ({
        sessionId: id,
        generation: 1,
        operationId: randomUUID(),
      })
      async function share(target: string, path: string, fork: boolean) {
        const { issued } = await client.request('layerfs.share', {
          sessionId,
          target,
          paths: ['src/api', 'docs'],
          durationMs: 600_000,
          history: true,
          details: true,
          fork,
        })
        const grantId = issued.find((g) => g.target === target)!.id
        await client.request('layerfs.subscribe', { sessionId: target, grantId, paths: [path] })
        return grantId
      }
      await second?.open(sessionId)
      const grantId = await share(b.id, 'src/api', true)
      if (second) {
        const issued = await second.request('layerfs.access', { sessionId })
        expect(issued.issued.map((g) => g.id)).toEqual([grantId])
        expect(
          second.events.filter((e) => e.type === 'layerfs.changed' && e.sessionId === sessionId),
        ).toEqual([
          { type: 'layerfs.changed', sessionId, issuedOnly: true, eventIds: [], count: 0 },
        ])
        expect(
          client.events.filter((e) => e.type === 'layerfs.changed' && e.sessionId === sessionId),
        ).toEqual([])
        await second.open(b.id)
        expect(
          (await second.request('layerfs.access', { sessionId: b.id })).received,
        ).toMatchObject([{ id: grantId }])
      }
      await share(c.id, 'docs', false)
      const own = join(b.root, 'pending.txt')
      await writeFile(own, 'work in progress\n')
      const write = async (text: string, expectedCommit: string) => {
        await writeFile(join(a.root, relative), text)
        return (await client.request('layerfs.save', { ...operation(a.id), expectedCommit }))
          .checkpoint!
      }
      const notice = (target: string) =>
        client.events.filter(
          (e) => e.type === 'layerfs.changed' && e.sessionId === target && e.count > 0,
        )
      const first = await write(revised, a.initial)
      await client.until(() => notice(b.id).length > 0)
      const unread = (target: string) =>
        client.request('layerfs.query', { sessionId: target, unread: true })
      const page = await unread(b.id)
      expect(page).toMatchObject({
        unread: 1,
        complete: true,
        events: [{ commit: first, paths: [{ path: relative }] }],
      })
      expect(notice(b.id)).toHaveLength(1)
      if (second) {
        await second.until(() =>
          second.events.some(
            (e) => e.type === 'layerfs.changed' && e.sessionId === b.id && e.count > 0,
          ),
        )
        const same = await second.request('layerfs.query', { sessionId: b.id, unread: true })
        expect(same.events).toEqual(page.events)
      }
      expect(page.brief).toContain(relative)
      expect((await unread(c.id)).events).toEqual([])
      const file = { sessionId: b.id, grantId, eventId: page.events[0]!.eventId, path: relative }
      expect(await client.request('layerfs.file', file)).toMatchObject({
        before: original,
        after: revised,
        summaryOnly: false,
      })
      expect(await readFile(own, 'utf8')).toBe('work in progress\n')
      const send = {
        sessionId: b.id,
        content: [{ type: 'text' as const, text: 'Review related changes' }],
        layerToken: page.watermark,
        requestId: randomUUID(),
      }
      prompt.mockClear()
      expect(await client.request('sessions.queue', send)).toEqual({ itemId: null })
      await client.untilEntry(b.id, (entry) => entry.kind === 'turn_end')
      await client.untilStatus(b.id, 'ready')
      expect(await client.request('sessions.queue', send)).toEqual({ itemId: null })
      const received = prompt.mock.calls.filter(([, blocks]) =>
        JSON.stringify(blocks).includes(relative),
      )
      expect(received).toHaveLength(1)
      expect(JSON.stringify(received[0]![1])).toContain('Review related changes')
      expect(JSON.stringify(received[0]![1])).not.toContain('Uint8Array')
      const visible = client.entries(b.id).filter((e) => e.kind === 'user')
      expect(visible).toHaveLength(1)
      expect(JSON.stringify(visible)).toContain('Review related changes')
      expect(JSON.stringify(visible)).not.toContain(relative)
      await client.request('layerfs.ack', { sessionId: b.id, watermark: page.watermark })
      const last = await write('broken\n', first)
      expect(last).not.toBe(first)
      const fork = { ...params(), sessionId, checkpoint: first, grantId }
      const d = await client.request('layerfs.fork', fork)
      expect(
        await client.request('sessions.checkSend', {
          scope: 'layerfs.fork',
          requestId: fork.requestId,
        }),
      ).toEqual({ sent: true })
      expect(
        await client.request('sessions.checkSend', {
          scope: 'sessions.createLayerfs',
          requestId: fork.requestId,
        }),
      ).toEqual({ sent: false })
      expect((await client.request('layerfs.fork', fork)).id).toBe(d.id)
      const cancelled = params()
      const intentId = cancelled.intentId
      expect(await client.request('layerfs.cancel', { intentId })).toEqual({
        intentId,
        stage: 'cancelled',
      })
      await expect(client.request('sessions.createLayerfs', cancelled)).rejects.toThrow(
        'LayerFS: cancelled',
      )
      expect(await client.request('layerfs.operation', { intentId })).toEqual({
        intentId,
        stage: 'cancelled',
      })
      expect(
        await client.request('sessions.checkSend', {
          scope: 'sessions.createLayerfs',
          requestId: cancelled.requestId,
        }),
      ).toEqual({ sent: false })
      await client.open(d.id)
      await client.untilStatus(d.id, 'ready')
      expect(await readFile(join(cwd(d.layerfs), relative), 'utf8')).toBe(revised)
      expect(await readFile(join(a.root, relative), 'utf8')).toBe('broken\n')
      for (const root of [b.root, c.root, projectPath])
        expect(await readFile(join(root, relative), 'utf8')).toBe(original)
      expect(await readFile(own, 'utf8')).toBe('work in progress\n')
      expect(notice(c.id)).toHaveLength(0)
      expect((await unread(b.id)).events.map((e) => e.commit)).toEqual([last])
      await second?.open(sessionId)
      const beforeRevoke = second?.events.length ?? 0
      await client.request('layerfs.share', { sessionId, revoke: grantId })
      expect((await unread(b.id)).events).toEqual([])
      if (second) {
        expect((await second.request('layerfs.access', { sessionId: b.id })).received).toEqual([])
        expect(
          second.events
            .slice(beforeRevoke)
            .filter((e) => e.type === 'layerfs.changed' && e.sessionId === sessionId),
        ).toEqual([
          { type: 'layerfs.changed', sessionId, issuedOnly: true, eventIds: [], count: 0 },
        ])
      }
      await expect(client.request('layerfs.file', file)).rejects.toThrow()
      await expect(client.request('layerfs.query', { sessionId: b.id, grantId })).rejects.toThrow()
      await client.request('layerfs.save', { ...operation(b.id), expectedCommit: b.initial })
      for (const item of [d, c, b, a]) await client.request('layerfs.suspend', operation(item.id))
    } finally {
      prompt.mockRestore()
      await instance?.stop()
      vi.unstubAllEnvs()
      await dispose()
    }
  },
  300_000,
)

it.runIf(binary)(
  'reconciles missing file and ref receipts across two restarts without replaying the first message',
  async () => {
    const { data, dispose } = await createLayerFixture('lr-')
    const projectPath = join(data, 'repo')
    const env = layerEnv({ ...process.env, HOME: data })
    const git = async (dir: string, ...args: string[]) =>
      (
        await promisify(execFile)(
          'git',
          ['-c', 'user.name=Test', '-c', 'user.email=test@example.invalid', ...args],
          { cwd: dir, env },
        )
      ).stdout.trim()
    const prompt = vi.spyOn(AcpConnection.prototype, 'prompt')
    let instance: TestHost | undefined
    const start = async () => {
      await instance?.stop()
      const h = await startTestHost({
        // Count all prompt calls in this recovery case, with no unrelated suggestion fork.
        promptSuggestions: false,
        userDataPath: data,
        projectDir: projectPath,
        onTerminalCall: () => ({ result: { kind: 'closed' } }),
      })
      instance = h
      return { layers: h.host.layers, p: h.connect() }
    }
    try {
      vi.stubEnv('TUTTI_LAYERFS_BIN', binary!)
      vi.stubEnv('TUTTI_LAYERFS', '1')
      await mkdir(projectPath)
      await git(projectPath, 'init', '-b', 'main', '--template=')
      await writeFile(join(projectPath, 'note'), 'base\n')
      await git(projectPath, 'add', 'note')
      await git(projectPath, 'commit', '-m', 'baseline')
      const baseOid = await git(projectPath, 'rev-parse', 'HEAD')
      const a = await start()
      await a.p.request('projects.add', { path: projectPath })
      expect(
        await a.p.request('layerfs.capabilities', { protocol: 1, projectPath, verify: true }),
      ).toMatchObject({ baseOid })
      const request: LayerStart = {
        projectPath,
        agentId: 'fake-agent',
        requestId: randomUUID(),
        intentId: randomUUID(),
        baseOid,
        prompt: [{ type: 'text', text: 'A message sent once' }],
      }
      const summary = await a.p.request('sessions.createLayerfs', request)
      const sessionId = summary.id
      const operation = () => ({ sessionId, generation: 1, operationId: randomUUID() })
      const folder = cwd(summary.layerfs)
      await a.p.open(sessionId)
      await a.p.untilEntry(sessionId, (e) => e.kind === 'turn_end')
      await a.p.untilStatus(sessionId, 'ready')
      const state = await a.p.request('layerfs.status', { sessionId })
      const before = state.checkpoint!
      await writeFile(join(folder, 'note'), 'checkpointed\n')
      const save = { ...operation(), expectedCommit: before }
      const primary = a.layers.runtime.cli
      const branch = a.layers.index.binding(sessionId)!
      const head = vi.spyOn(primary, 'head')
      // Lose the first head read after the real workspace commit has returned.
      head
        .mockRejectedValueOnce(new LayerError('unknown'))
        .mockRejectedValueOnce(new LayerError('unknown'))
      await expect(a.p.request('layerfs.save', save)).rejects.toThrow()
      head.mockRestore()
      const committed = await primary.head(branch.project!, branch.branch)
      expect(committed).not.toBe(before)
      expect(branch.last).toBe(before)
      expect(branch.saving).toBeDefined()
      // Recreate a crash between a prompt crossing the wire and its acknowledgement being written.
      branch.stage = 'dispatching'
      await a.layers.index.commit()

      const b = await start()
      await b.p.until(() => b.layers.index.binding(sessionId)?.phase !== 'reconciling', 30_000)
      const restored = await b.p.request('layerfs.status', { sessionId })
      expect(restored).toMatchObject({
        phase: 'ready',
        cwd: folder,
        fsDirty: false,
        checkpoint: committed,
        dispatchPending: true,
        reason: 'dispatch',
      })
      expect(await b.p.request('layerfs.save', save)).toMatchObject({ checkpoint: committed })
      expect(
        (await b.p.request('layerfs.history', { sessionId })).items.filter(
          (c) => c.commit === committed,
        ),
      ).toHaveLength(1)
      const send = {
        sessionId,
        content: [{ type: 'text' as const, text: 'One more message' }],
        requestId: randomUUID(),
      }
      await expect(b.p.request('sessions.queue', send)).rejects.toThrow()
      const review = operation()
      await b.p.request('layerfs.reviewDispatch', review)
      await b.p.request('layerfs.reviewDispatch', review)
      expect(prompt).toHaveBeenCalledTimes(1)
      expect(JSON.stringify(prompt.mock.calls[0]?.[1])).toContain('A message sent once')
      await b.p.open(sessionId)
      await b.p.request('sessions.queue', send)
      await b.p.until(
        () => b.p.entries(sessionId).filter((e) => e.kind === 'turn_end').length === 2,
        30_000,
      )
      await b.p.untilStatus(sessionId, 'ready')
      expect(prompt).toHaveBeenCalledTimes(2)
      expect(JSON.stringify(prompt.mock.calls[1]?.[1])).toContain('One more message')
      expect(JSON.stringify(prompt.mock.calls[1]?.[1])).not.toContain('A message sent once')
      await git(folder, 'add', 'note')
      await git(folder, 'commit', '-m', 'checkpointed')
      // A journal entry alone cannot publish anything. Reconcile without replaying the fetch.
      const aborted = await b.p.request('layerfs.previewDelivery', { sessionId, generation: 1 })
      const attempt = { ...operation(), token: aborted.token }
      const interrupted = vi
        .spyOn(b.layers.runtime.delivery, 'publish')
        .mockImplementationOnce(async (_input, _approved, journal) => {
          await journal()
          throw new LayerError('unknown')
        })
      await expect(b.p.request('layerfs.deliver', attempt)).rejects.toThrow()
      expect(interrupted).toHaveBeenCalledTimes(1)
      interrupted.mockRestore()
      expect(await b.p.request('layerfs.status', { sessionId })).toMatchObject({
        phase: 'ready',
        cwd: folder,
      })
      await expect(b.p.request('layerfs.deliver', attempt)).rejects.toThrow('LayerFS: stale')
      expect(await git(projectPath, 'branch', '--list', aborted.branch)).toBe('')
      const preview = await b.p.request('layerfs.previewDelivery', { sessionId, generation: 1 })
      const deliver = { ...operation(), token: preview.token }
      const delivery = b.layers.runtime.delivery
      const publish = delivery.publish.bind(delivery)
      const lost = vi.spyOn(delivery, 'publish').mockImplementationOnce(async (...args) => {
        await publish(...args)
        throw new LayerError('unknown')
      })
      await expect(b.p.request('layerfs.deliver', deliver)).rejects.toThrow()
      expect(lost).toHaveBeenCalledTimes(1)
      lost.mockRestore()
      expect(await git(projectPath, 'rev-parse', preview.branch)).toBe(preview.tip)

      vi.stubEnv('TUTTI_LAYERFS', '0')
      const c = await start()
      await c.p.until(() => c.layers.index.binding(sessionId)?.phase !== 'reconciling', 30_000)
      const recovered = await c.p.request('layerfs.deliver', deliver)
      expect(recovered).toMatchObject({
        phase: 'ready',
        cwd: folder,
        deliveredBranch: preview.branch,
      })
      expect(
        await git(projectPath, 'branch', '--format=%(refname:short)', '--list', 'tutti-review/*'),
      ).toBe(preview.branch)
      expect(await git(projectPath, 'rev-parse', 'HEAD')).toBe(baseOid)
      expect(await readFile(join(projectPath, 'note'), 'utf8')).toBe('base\n')
      expect(await readFile(join(folder, 'note'), 'utf8')).toBe('checkpointed\n')
      expect(prompt).toHaveBeenCalledTimes(2)
      const current = c.layers.index.binding(sessionId)!
      // An external, normal unmount still lacks a Tutti suspension receipt.
      await c.layers.runtime.unmount(current.project!, current.mount!)
      const status = await c.p.request('layerfs.status', { sessionId })
      expect(status.phase).toBe('broken')
      expect(status).not.toHaveProperty('cwd')
      await expect(c.p.request('layerfs.resume', operation())).rejects.toThrow()
      expect((await c.p.request('layerfs.history', { sessionId })).items[0]?.gitHead).toBe(
        preview.tip,
      )
      await expect(
        c.p.request('sessions.queue', { ...send, requestId: randomUUID() }),
      ).rejects.toThrow()
      expect(prompt).toHaveBeenCalledTimes(2)
      // The name of a delivered ref can be reused by the user. Never acknowledge the new tip.
      await git(projectPath, 'branch', '-m', preview.branch, 'retained')
      await git(projectPath, 'branch', preview.branch, baseOid)
      await expect(c.p.request('layerfs.deliver', deliver)).rejects.toThrow('LayerFS: stale')
      expect(await git(projectPath, 'rev-parse', preview.branch)).toBe(baseOid)
      expect(await git(projectPath, 'rev-parse', 'retained')).toBe(preview.tip)
    } finally {
      await instance?.stop()
      vi.unstubAllEnvs()
      prompt.mockRestore()
      await dispose()
    }
  },
  300_000,
)
