import { randomUUID } from 'node:crypto'
import { mkdir, mkdtemp, readFile, readdir, realpath, rm, writeFile } from 'node:fs/promises'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { afterEach, describe, expect, it } from 'vitest'
import type { SessionRecord } from '../storage'
import { LayerIndex, type Binding } from './index'
import { digest } from './seed'
import { LayerManager } from './manager'

const cleanups: Array<() => Promise<void>> = []
afterEach(async () => {
  for (const clean of cleanups.splice(0).reverse()) await clean()
})
async function sample() {
  const data = await realpath(await mkdtemp(join(tmpdir(), 'layer-index-')))
  cleanups.push(() => rm(data, { recursive: true, force: true }))
  const create = () => {
    const index = new LayerIndex(data)
    cleanups.push(() => index.close())
    return index
  }
  const index = create()
  const file = join(data, 'state', 'layerfs-sessions.v1.json')
  const bindingId = randomUUID()
  const sessionId = randomUUID()
  const row: SessionRecord = {
    id: sessionId,
    agentId: 'codex',
    acpSessionId: 'instance',
    projectPath: '/repo',
    title: null,
    createdAt: 2,
    updatedAt: 2,
    lastViewedAt: null,
    parentId: null,
    origin: 'user',
    description: null,
    branch: null,
  }
  const binding: Binding = {
    bindingId,
    sessionId,
    source: { path: '/repo', oid: 'a'.repeat(40), repoKey: digest('repo') },
    agentId: 'codex',
    request: digest(1),
    owner: digest(2),
    fingerprint: digest(3),
    phase: 'blocked',
    intentId: randomUUID(),
    stage: 'accepted',
    generation: 1,
    branch: 's-' + bindingId.replaceAll('-', ''),
    gitBranch: 'tutti/' + bindingId,
    checkpoints: [],
    actions: [],
    changed: 'unknown',
  }
  async function save() {
    await index.own()
    index.records(() => [row])
    index.bindings.set(row.id, binding)
    await index.commit()
    await index.close()
  }
  return { data, index, file, create, binding, row, save }
}

describe.runIf(process.platform === 'linux' && !!process.getuid?.())(
  'LayerFS durable host ownership',
  () => {
    it('does not create files on a legacy host or write a shell to sessions.json', async () => {
      const { index, data, create, row, save } = await sample()
      expect(await index.load(new Set())).toEqual([])
      expect(await readdir(data)).toEqual([])
      await save()
      expect(await readdir(join(data, 'state'))).toEqual(['layerfs-sessions.v1.json'])
      const restored = create()
      expect(await restored.load(new Set())).toMatchObject([row])
      expect(restored.binding(row.id)?.sessionId).toBe(row.id)
    })
    it('persists managed descendants without including ordinary session records', async () => {
      const { index, create, binding, row } = await sample()
      const child: SessionRecord = {
        ...row,
        id: randomUUID(),
        acpSessionId: 'child',
        origin: 'subagent',
        parentId: row.id,
      }
      const nested: SessionRecord = {
        ...child,
        id: randomUUID(),
        acpSessionId: 'nested',
        parentId: child.id,
      }
      const ordinary = { ...row, id: randomUUID() }
      const records = new Map([ordinary, row, child, nested].map((r) => [r.id, r]))
      await index.own()
      index.bindings.set(row.id, binding)
      index.registerChild(child.id, row.id)
      index.registerChild(nested.id, child.id)
      index.records(() => index.sessionRows((id) => records.get(id)))
      await index.commit()
      await index.close()
      const restored = create()
      expect(await restored.load(new Set([ordinary.id]))).toMatchObject([row, child, nested])
      expect(restored.binding(nested.id)?.sessionId).toBe(row.id)
      expect(restored.binding(ordinary.id)).toBeUndefined()
    })
    it('keeps a cancellation that arrived before an intent was reserved, scoped to its creator', async () => {
      const { data, file } = await sample()
      const open = async () => {
        const manager = new LayerManager(data, () => ({ TUTTI_LAYERFS: '1' }), {
          project: () => true,
          busy: () => false,
          session: () => undefined,
          changed: () => {},
          quiesce: async () => {
            throw new Error('Unexpected session')
          },
        })
        cleanups.push(() => manager.close())
        expect(await manager.load(() => undefined, new Set())).toEqual([])
        return manager
      }
      const manager = await open()
      const intentId = randomUUID()
      const actor = 'personal-window'
      const cancelled = { intentId, stage: 'cancelled' }
      expect(manager.operation(actor, intentId)).toBeNull()
      expect(
        await Promise.all([manager.cancel(actor, intentId), manager.cancel(actor, intentId)]),
      ).toEqual([cancelled, cancelled])
      await manager.close()
      const stored = await readFile(file, 'utf8')
      expect(stored).not.toContain(intentId)
      expect(stored).not.toContain(actor)
      const restored = await open()
      expect(restored.operation('other-window', intentId)).toBeNull()
      expect(restored.operation(actor, intentId)).toEqual(cancelled)
      expect(await restored.cancel(actor, intentId)).toEqual(cancelled)
      expect(restored.index.bindings.size).toBe(0)
    })
    it.each([false, true])(
      'reconciles an interrupted cancellation with durable session = %s',
      async (saved) => {
        const { data, index, binding, row } = await sample()
        await index.own()
        binding.owner = digest(index.host, 'window')
        binding.cancel = true
        binding.stage = 'mounted'
        const key = digest('seed')
        const project = 'tutti/p-' + key.slice(0, 30)
        const { repoKey, oid } = binding.source
        const base = 'b'.repeat(66)
        index.seeds.set(key, { key, project, base, repoKey, oid })
        const name = 'm-' + binding.bindingId.replaceAll('-', '')
        binding.phase = 'ready'
        binding.seedKey = key
        binding.project = project
        binding.base = binding.last = base
        binding.generation = 1
        binding.mount = {
          id: digest('view'),
          handle: 'host:' + name,
          branch: binding.branch,
          commit: base,
          path: join(data, 'layerfs', 'views', name),
          identity: '8:2:3',
          bottom: '3:4',
        }
        index.records(() => (saved ? [row] : []))
        index.bindings.set(row.id, binding)
        await index.commit()
        await index.close()
        const expected = saved ? 'uncertain' : 'cancelled'
        for (let restart = 0; restart < 2; restart++) {
          const manager = new LayerManager(data, () => ({}), {
            project: () => true,
            busy: () => false,
            changed: () => {},
            session: () => undefined,
            quiesce: async () => {
              throw new Error('Cannot start a session during recovery')
            },
          })
          cleanups.push(() => manager.close())
          const rows: SessionRecord[] = []
          rows.push(...(await manager.load((id) => rows.find((item) => item.id === id), new Set())))
          expect(manager.index.broken).toBe(false)
          expect(rows).toHaveLength(saved ? 1 : 0)
          expect(manager.operation('window', binding.intentId)).toMatchObject({
            stage: expected,
            sessionId: row.id,
          })
          if (saved) expect(manager.index.binding(row.id)?.cancel).toBeUndefined()
          await manager.close()
        }
      },
    )
    it.each(['ENOSPC', 'EDQUOT', 'EIO'])(
      'does not acknowledge an in-memory dispatch after a failed %s barrier',
      async (code) => {
        const { data, binding, file, row, create } = await sample()
        const manager = new LayerManager(data, () => ({}), {
          project: () => true,
          busy: () => false,
          changed: () => {},
          session: () => undefined,
          quiesce: async () => {
            throw new Error('Unexpected session work')
          },
        })
        cleanups.push(() => manager.close())
        const index = manager.index
        await index.own()
        binding.owner = digest(index.host, 'window')
        binding.stage = 'dispatching'
        index.bindings.set(row.id, binding)
        index.records(() => [row])
        await index.commit()
        const before = await readFile(file)
        index.records(() => {
          throw Object.assign(new Error('Simulated storage refusal'), { code })
        })
        binding.stage = 'accepted'
        const [commit, response] = await Promise.allSettled([
          index.commit(),
          manager.receipt('window', binding.intentId),
        ])
        expect(index.broken).toBe(true)
        expect(await readFile(file)).toEqual(before)
        await manager.close()
        const restored = create()
        expect(await restored.load(new Set())).toMatchObject([row])
        expect(restored.binding(row.id)?.stage).toBe('dispatching')
        expect(response).toMatchObject({ status: 'rejected', reason: { reason: 'index' } })
        expect(commit).toMatchObject({
          status: 'rejected',
          reason: { reason: code === 'EIO' ? 'index' : 'space' },
        })
      },
    )
    it('can close while acquiring its lock without leaving a live owner behind', async () => {
      const { index, create } = await sample()
      const acquiring = index.own()
      const closing = index.close()
      const [attempt] = await Promise.allSettled([acquiring, closing])
      expect(attempt.status).toBe('rejected')
      await closing
      const next = create()
      await next.own()
    })
    it('finishes admitted writes before releasing the lock and rejects new writes while closing', async () => {
      const { index, row, binding, create } = await sample()
      await index.own()
      index.records(() => [row])
      index.bindings.set(row.id, binding)
      const results = await Promise.allSettled([index.commit(), index.close(), index.commit()])
      expect(results.map((r) => r.status)).toEqual(['fulfilled', 'fulfilled', 'rejected'])
      const next = create()
      expect(await next.load(new Set())).toMatchObject([row])
    })
    it('shares a write barrier only until its snapshot has been taken', async () => {
      const { index, row, binding, create } = await sample()
      await index.own()
      index.bindings.set(row.id, binding)
      let snapshots = 0
      index.records(() => {
        snapshots++
        return [row]
      })
      const owner = digest(index.host, 'window')
      const a = randomUUID()
      const b = randomUUID()
      const first = index.commit()
      const second = index.cancelUnreserved(owner, a)
      await Promise.resolve()
      expect(snapshots).toBe(1)
      const third = index.cancelUnreserved(owner, b)
      await Promise.all([first, second, third])
      expect(snapshots).toBe(2)
      await index.close()
      const next = create()
      expect(await next.load(new Set())).toMatchObject([row])
      expect(next.isCancelled(owner, a)).toBe(true)
      expect(next.isCancelled(owner, b)).toBe(true)
    })
    it('takes an exclusive kernel lease until the writer closes', async () => {
      const { index, create } = await sample()
      await index.own()
      const other = create()
      await expect(other.own()).rejects.toMatchObject({ reason: 'busy' })
      await index.close()
      await other.own()
    })
    it.each([
      'schema',
      'malformed',
      'missing',
      'duplicate',
      'worktree',
      'collision',
      'path',
      'checksum',
      'repeated action',
      'unfinished action',
      'missing action',
      'invalid phase',
      'invalid automatic save setting',
      'mount without a project',
      'invalid owner',
      'invalid creator',
      'extra root',
    ])('preserves the original bytes on a %s failure', async (fault) => {
      const { file, save, row, create } = await sample()
      await save()
      const { contents } = JSON.parse(await readFile(file, 'utf8'))
      if (fault === 'schema') contents.schema++
      if (fault === 'missing') contents.bindings = []
      if (fault === 'duplicate') contents.bindings.push(contents.bindings[0])
      if (fault === 'worktree') contents.sessions[0].worktree = { path: '/other' }
      if (fault === 'path') contents.sessions[0].projectPath = '/other'
      const binding = contents.bindings[0]
      const action = {
        id: randomUUID(),
        key: digest('action'),
        actor: digest('local'),
        generation: 1,
        kind: 'save',
      }
      if (fault === 'repeated action') binding.actions = [action, action]
      if (fault === 'unfinished action')
        binding.actions = [{ ...action, complete: true, failed: 'dirty' }]
      if (fault === 'missing action') binding.actions = [{ ...action, kind: null }]
      if (fault === 'invalid phase') binding.phase = 'notReady'
      if (fault === 'invalid automatic save setting') binding.autoSave = 'false'
      if (fault === 'mount without a project') binding.mount = {}
      if (fault === 'invalid owner') binding.owner = ''
      if (fault === 'invalid creator') binding.creator = ''
      if (fault === 'extra root') contents.sessions[0].scratch = true
      const bytes =
        fault === 'malformed'
          ? '{'
          : JSON.stringify({
              contents,
              checksum: fault === 'checksum' ? 'changed' : digest(contents),
            })
      await writeFile(file, bytes)
      const restored = create()
      expect(await restored.load(new Set(fault === 'collision' ? [row.id] : []))).toEqual([])
      expect(restored.broken).toBe(true)
      await expect(restored.commit()).rejects.toMatchObject({ reason: 'index' })
      expect(await readFile(file, 'utf8')).toBe(bytes)
    })
    it('retains a first-turn ambiguity until the user checks it, without sending anything', async () => {
      const { data, row, binding, index, save } = await sample()
      await index.own()
      const actor = 'window'
      binding.owner = digest(index.host, actor)
      binding.stage = 'dispatching'
      binding.phase = 'suspended'
      const key = digest('seed')
      const project = 'tutti/p-' + key.slice(0, 30)
      const { repoKey, oid } = binding.source
      binding.seedKey = key
      binding.project = project
      binding.base = binding.last = 'b'.repeat(66)
      index.seeds.set(key, { key, project, base: binding.base, repoKey, oid })
      await save()
      const load = async () => {
        const manager = new LayerManager(data, () => ({}), {
          project: () => true,
          busy: () => false,
          changed: () => {},
          session: () => undefined,
          quiesce: async () => {
            throw new Error('Unexpected session work')
          },
        })
        cleanups.push(() => manager.close())
        const rows: SessionRecord[] = []
        rows.push(...(await manager.load((id) => rows.find((item) => item.id === id), new Set())))
        expect(rows).toHaveLength(1)
        return manager
      }
      const manager = await load()
      const sessionId = row.id
      const pending = () => manager.operation(actor, binding.intentId)
      expect(pending()?.stage).toBe('uncertain')
      const action = { sessionId, generation: binding.generation, operationId: randomUUID() }
      expect(await manager.status(sessionId)).toMatchObject({ dispatchPending: true })
      await expect(manager.mutate('reviewDispatch', action, 'another')).rejects.toMatchObject({
        reason: 'denied',
      })
      expect(pending()?.stage).toBe('uncertain')
      await manager.mutate('reviewDispatch', action, actor)
      expect(pending()?.stage).toBe('reviewed')
      await manager.close()
      const restored = await load()
      expect(restored.operation(actor, binding.intentId)?.stage).toBe('reviewed')
      await restored.mutate('reviewDispatch', action, actor)
      expect(restored.index.binding(sessionId)?.actions.filter((a) => a.complete)).toHaveLength(1)
      expect(await restored.status(sessionId)).not.toHaveProperty('dispatchPending', true)
    })
    it('replays a definitive refusal without changing it to an unknown delivery', async () => {
      const { data, index, binding, row } = await sample()
      await index.own()
      const actor = 'window'
      binding.owner = digest(index.host, actor)
      await index.close()
      const manager = new LayerManager(data, () => ({}), {
        project: () => true,
        busy: () => true,
        changed: () => {},
        session: () => undefined,
        quiesce: async () => {},
      })
      cleanups.push(() => manager.close())
      await manager.index.own()
      manager.index.records(() => [row])
      manager.index.bindings.set(binding.sessionId, binding)
      const action = { sessionId: row.id, generation: 1, operationId: randomUUID() }
      for (let i = 0; i < 2; i++)
        await expect(manager.mutate('suspend', action, actor)).rejects.toMatchObject({
          reason: 'busy',
        })
      await expect(
        manager.mutate(
          'suspend',
          {
            operationId: action.operationId,
            generation: action.generation,
            sessionId: row.id,
          },
          actor,
        ),
      ).rejects.toMatchObject({ reason: 'busy' })
      expect(binding.actions).toHaveLength(1)
      await expect(
        manager.mutate('suspend', { ...action, generation: 2 }, actor),
      ).rejects.toMatchObject({ reason: 'conflict' })
    })
    it('does not run later barriers after the state directory becomes unavailable', async () => {
      const { index, file } = await sample()
      await index.own()
      await mkdir(file, { recursive: true })
      const writes = [index.commit(), index.commit()]
      expect((await Promise.allSettled(writes)).map((it) => it.status)).toEqual([
        'rejected',
        'rejected',
      ])
      expect(index.broken).toBe(true)
    })
  },
)
