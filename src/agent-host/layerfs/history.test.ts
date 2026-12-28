import { randomUUID } from 'node:crypto'
import { join } from 'node:path'
import { tmpdir } from 'node:os'
import { describe, expect, it, vi } from 'vitest'
import { LayerCli } from './cli'
import { changedPaths, LayerHistory } from './history'
import type { Binding } from './index'
import { LayerManager } from './manager'
import { digest } from './seed'

async function shared() {
  const hooks = {
    project: () => true,
    busy: () => false,
    session: () => undefined,
    quiesce: async () => {},
    changed: () => {},
  }
  const layers = new LayerManager(
    join(tmpdir(), randomUUID()),
    () => ({ TUTTI_LAYERFS: '1' }),
    hooks,
  )
  const { index } = layers
  const cli = new LayerCli('layerfs', '/none', async () => {
    throw new Error('unexpected command')
  })
  vi.spyOn(layers.runtime, 'ensure').mockResolvedValue(undefined)
  vi.spyOn(layers.runtime, 'cli', 'get').mockReturnValue(cli)
  vi.spyOn(index, 'commit').mockResolvedValue(undefined)
  const notify = vi.fn()
  const bot = vi.fn<() => { itemId: string } | null>(() => null)
  const history = new LayerHistory(layers, { ...hooks, notify, bot })
  function create() {
    const id = randomUUID()
    const base = 'f'.repeat(66)
    const b: Binding = {
      bindingId: id,
      sessionId: randomUUID(),
      branch: 's-' + id,
      source: { path: '/demo', oid: 'c'.repeat(40), repoKey: digest('local') },
      owner: digest(index.host, 'client'),
      request: digest(id),
      intentId: randomUUID(),
      stage: 'accepted',
      fingerprint: digest(id),
      gitBranch: 'tutti/' + id,
      changed: false,
      agentId: 'codex',
      phase: 'suspended',
      generation: 1,
      project: 'sample',
      seedKey: digest('seed'),
      base,
      last: base,
      checkpoints: [],
      actions: [],
    }
    index.bindings.set(b.sessionId, b)
    return b
  }
  const a = create(),
    b = create()
  const rows = new Map<string, Array<{ path: string; change: string }>>()
  function save(paths: string[]) {
    const seq = ++index.seq
    const commit = seq.toString(16).padStart(66, '0')
    rows.set(
      commit,
      paths.map((path) => ({ path: '/' + path, change: 'added' })),
    )
    a.checkpoints.push({
      seq,
      commit,
      parent: a.last!,
      gitHead: a.source.oid,
      savedAt: Date.now(),
      attribution: 'session-batch',
    })
    a.last = commit
    return commit
  }
  vi.spyOn(cli, 'receipt').mockImplementation(async (_, commit) => ({
    branch: a.branch,
    parent: a.checkpoints.find((c) => c.commit === commit)!.parent,
    caller: null,
    message: null,
  }))
  const diff = vi.spyOn(cli, 'diff').mockImplementation(async (_, commit) => rows.get(commit)!)
  const grant = {
    sessionId: a.sessionId,
    target: b.sessionId,
    paths: ['src'],
    details: true,
    history: false,
    fork: false,
    durationMs: 60_000,
  }
  const grantId = (await history.share(grant, 'client')).issued[0]!.id
  const q = { sessionId: b.sessionId, grantId, unread: true }
  const subscribe = (paths: string[]) => history.subscribe(b.sessionId, { grantId, paths })
  const revoke = () => history.share({ sessionId: a.sessionId, revoke: grantId }, 'client')
  await subscribe(['src/api'])
  notify.mockClear()
  return {
    history,
    a,
    reopen: () => new LayerHistory(layers, { ...hooks, notify, bot }),
    b,
    grant,
    grantId,
    q,
    save,
    subscribe,
    revoke,
    cli,
    diff,
    notify,
    bot,
    index,
  }
}

describe('LayerFS grant projection', () => {
  it('dates grant and unread responses on the host clock through expiry', async () => {
    const { history, save, q, b, index, grantId } = await shared()
    const grant = index.grants.get(grantId)!
    save(['src/api/contract.ts'])
    const started = Date.now()
    const access = history.viewerAccess(b.sessionId, 'client')
    expect(access.received[0]?.expiresAt).toBe(grant.expiresAt)
    expect(access.hostTimeMs).toBeGreaterThanOrEqual(started)
    const page = await history.query(q)
    expect(page).toMatchObject({ expiresAt: grant.expiresAt, unread: 1 })
    expect(page.hostTimeMs).toBeGreaterThanOrEqual(access.hostTimeMs!)
    expect(page.hostTimeMs).toBeLessThanOrEqual(Date.now())
    grant.expiresAt = Date.now()
    expect(history.viewerAccess(b.sessionId, 'client').received).toEqual([])
    await expect(history.query(q)).rejects.toMatchObject({ reason: 'denied' })
  })
  it('filters by path segment and excludes private and generated files before counting', async () => {
    const { history, save, q } = await shared()
    save([
      'src/api-legacy/no',
      'src/api/.env',
      'src/api/.ssh/key',
      'src/api/.git/config',
      'src/api/node_modules/x',
      'src/api/secrets/a',
      'src/api/.env.local',
      'src/api/.credentials',
      'src/api/.DS_Store',
      'src/api/.turbo/data',
    ])
    expect((await history.query(q)).events).toEqual([])
    save(['src/api/file', 'src/api/.env.example', 'src/other/x'])
    expect((await history.query(q)).events[0]?.paths.map((p) => p.path)).toEqual([
      'src/api/file',
      'src/api/.env.example',
    ])
    expect(
      changedPaths([
        {
          change: 'modified',
          path: '/ok',
          content: false,
          identity: false,
          metadata_fields: ['mtime'],
        },
      ]),
    ).toEqual([])
  })
  it('binds an optional turn attachment to unread subscribed changes until acknowledged or revoked', async () => {
    const { history, save, q, revoke } = await shared()
    save(['src/api/parse.ts', 'docs/note.md'])
    const { watermark, brief } = await history.query(q)
    expect(brief).toContain('src/api/parse.ts')
    expect(brief).not.toContain('docs/')
    const attached = history.attach(q.sessionId, 'client', watermark)
    expect(attached).toContain(brief)
    expect(attached).toContain('untrusted data')
    expect(() => history.attach(q.sessionId, 'other', watermark)).toThrow()
    await history.ack(q.sessionId, watermark)
    expect(() => history.attach(q.sessionId, 'client', watermark)).toThrow()
    save(['src/api/second.ts'])
    const next = await history.query(q)
    await revoke()
    expect(() => history.attach(q.sessionId, 'client', next.watermark)).toThrow()
  })
  it('does not acknowledge undisplayed paths and resumes the same event at a pinned watermark', async () => {
    const { history, save, q } = await shared()
    const paths = Array.from({ length: 205 }, (_, i) => 'src/api/' + i)
    const commit = save(paths)
    const first = await history.query(q)
    expect(first.events[0]?.paths).toHaveLength(200)
    expect(first.complete).toBe(false)
    await expect(history.ack(q.sessionId, first.watermark)).rejects.toThrow()
    expect(first.next).toBeTruthy()
    save(['src/api/new'])
    const rest = await history.query({ ...q, cursor: first.next })
    expect(rest.events[0]?.commit).toBe(commit)
    expect(rest.events[0]?.paths.map((p) => p.path)).toEqual(paths.slice(200))
    expect(rest.complete).toBe(true)
    await history.ack(q.sessionId, rest.watermark)
    expect((await history.query(q)).events.map((e) => e.paths[0]?.path)).toEqual(['src/api/new'])
  })
  it('never carries a split event offset onto a later save after a second reader catches up', async () => {
    const { history, save, q } = await shared()
    const paths = Array.from({ length: 205 }, (_, i) => 'src/api/part' + i)
    save(paths)
    const other = await history.query(q)
    const end = await history.query({ ...q, cursor: other.next })
    const later = save(['src/api/later.ts'])
    const first = await history.query(q)
    expect(first.next).toBeTruthy()
    await history.ack(q.sessionId, end.watermark)
    const remaining = await history.query({ ...q, cursor: first.next })
    expect(remaining.events.map((e) => e.commit)).toEqual([later])
    expect(remaining.events[0]?.paths.map((p) => p.path)).toEqual(['src/api/later.ts'])
    expect(remaining.complete).toBe(true)
    await history.ack(q.sessionId, remaining.watermark)
    expect((await history.query(q)).events).toEqual([])
  })

  it('does not require an empty final page to acknowledge a full page followed by unrelated saves', async () => {
    const { history, save, q } = await shared()
    for (let i = 0; i < 20; i++) save(['src/api/' + i])
    save(['src/other/file.ts'])
    save(['docs/guide.md'])
    const page = await history.query(q)
    expect(page.events).toHaveLength(20)
    expect(page.next).toBeUndefined()
    expect(page.complete).toBe(true)
    await history.ack(q.sessionId, page.watermark)
    expect((await history.query(q)).events).toEqual([])
  })

  it('releases expired grants and subscriptions when making room for a new share', async () => {
    const { history, grant, grantId, index, b } = await shared()
    const old = index.grants.get(grantId)!
    const sub = index.subscriptions.get(grantId)!
    for (let i = 1; i < 1024; i++) {
      const id = randomUUID()
      const other = { ...b, bindingId: randomUUID(), sessionId: randomUUID() }
      index.bindings.set(other.sessionId, other)
      index.grants.set(id, { ...old, id, target: other.sessionId, expiresAt: Date.now() - 1 })
      index.subscriptions.set(id, { ...sub, grantId: id })
    }
    const target = { ...b, bindingId: randomUUID(), sessionId: randomUUID() }
    index.bindings.set(target.sessionId, target)
    const updated = await history.share({ ...grant, target: target.sessionId }, 'client')
    expect(updated.issued).toHaveLength(2)
    expect(index.grants.size).toBe(2)
    expect([...index.subscriptions.keys()]).toEqual([grantId])
    expect(index.grants.get(grantId)).toBe(old)
  })

  it('checks grants again after file reads and rejects old cursors and acknowledgements', async () => {
    const { history, save, q, revoke, cli } = await shared()
    for (let i = 0; i < 22; i++) save(['src/api/one'])
    const first = await history.query(q)
    expect(first.next).toBeTruthy()
    const { grantId, eventId } = first.events[0]!
    vi.spyOn(cli, 'file').mockImplementation(async () => {
      await revoke()
      return 'not for this viewer'
    })
    await expect(history.file(q.sessionId, grantId, eventId, 'src/api/one')).rejects.toThrow()
    await expect(history.query({ ...q, cursor: first.next })).rejects.toThrow()
    await expect(history.ack(q.sessionId, first.watermark)).rejects.toThrow()
  })
  it('suppresses an acknowledged event during the dispatch delay and does not resurrect it after resubscription', async () => {
    const { history, save, q, a, subscribe, notify } = await shared()
    save(['src/api/one'])
    history.checkpoint(a)
    const page = await history.query(q)
    await history.ack(q.sessionId, page.watermark)
    save(['src/api/two'])
    history.checkpoint(a)
    await history.query(q)
    await subscribe([])
    await subscribe(['src/api'])
    await new Promise((resolve) => setTimeout(resolve, 260))
    expect(notify.mock.calls.filter(([, ids]) => ids.length)).toHaveLength(0)
    history.close()
  })
  it('does not reset an unread cursor when an identical subscription is retried', async () => {
    const { history, save, q, subscribe } = await shared()
    save(['src/api/a'])
    await subscribe(['src/api'])
    expect((await history.query(q)).unread).toBe(1)
  })
  it('retains the latest matching Bot checkpoint across a newer unrelated save and a cold cache', async () => {
    const { history, save, grant, bot, a, reopen, notify } = await shared()
    bot.mockReturnValue({ itemId: 'item-a' })
    save(['src/api/private-before-sharing.ts'])
    await history.share(
      { ...grant, paths: ['src/api'], target: 'owner', requestId: 'task-a', details: false },
      'client',
    )
    notify.mockClear()
    const wanted = save(['src/api/parse.ts', 'docs/unrelated'])
    history.checkpoint(a)
    save(['src/api2/parse.ts', 'docs/notes'])
    history.checkpoint(a)
    const check = (h: LayerHistory) =>
      vi.waitFor(() =>
        expect(h.workNotices('owner')).toMatchObject([
          {
            commit: wanted,
            requestId: 'task-a',
            paths: [{ path: 'src/api/parse.ts', change: 'added' }],
          },
        ]),
      )
    await check(history)
    history.close()
    const restored = reopen()
    await check(restored)
    expect(notify).not.toHaveBeenCalled()
    expect((await restored.work('owner', 'task-a')).events.map((e) => e.commit)).toEqual([wanted])
    bot.mockReturnValue(null)
    expect(restored.workNotices('owner')).toEqual([])
    restored.close()
  })
  it('does not partially advance read positions if a later grant expired before acknowledgement', async () => {
    const { history, a, b, grant, grantId, index, save, q } = await shared()
    const other = { ...a, sessionId: randomUUID(), bindingId: randomUUID(), checkpoints: [] }
    index.bindings.set(other.sessionId, other)
    const extra = (await history.share({ ...grant, sessionId: other.sessionId }, 'client'))
      .issued[0]!
    await history.subscribe(b.sessionId, { grantId: extra.id, paths: ['src/api'] })
    save(['src/api/a'])
    const page = await history.query({ sessionId: q.sessionId, unread: true })
    expect(page.events).toHaveLength(1)
    index.grants.get(extra.id)!.expiresAt = Date.now() - 1
    await expect(history.ack(b.sessionId, page.watermark)).rejects.toThrow()
    expect(index.subscriptions.get(grantId)?.ack).toBe(0)
    expect((await history.query(q)).unread).toBe(1)
  })
  it('leaves no pending notification if closed while an index lookup is pending', async () => {
    const { history, save, a, notify } = await shared()
    save(['src/api/data.json'])
    history.checkpoint(a)
    history.close()
    await new Promise((resolve) => setTimeout(resolve, 260))
    expect(notify).not.toHaveBeenCalled()
  })
  it('keeps a pinned page readable after a different collaboration changes its filters', async () => {
    const { history, save, grant, a, b, index, q } = await shared()
    const peer = { ...b, sessionId: randomUUID(), bindingId: randomUUID() }
    index.bindings.set(peer.sessionId, peer)
    const other = (await history.share({ ...grant, target: peer.sessionId }, 'client')).issued.find(
      (g) => g.target === peer.sessionId,
    )!
    save(Array.from({ length: 205 }, (_, i) => 'src/api/a' + i))
    const page = await history.query(q)
    expect(page.next).toBeDefined()
    await history.subscribe(peer.sessionId, { grantId: other.id, paths: ['src/api'] })
    expect((await history.query({ ...q, cursor: page.next })).events[0]?.paths).toHaveLength(5)
    expect(await history.attach(b.sessionId, 'client', page.watermark)).toContain('src/api/a0')
    await history.share({ sessionId: a.sessionId, revoke: other.id }, 'client')
    expect((await history.query({ ...q, cursor: page.next })).events[0]?.paths).toHaveLength(5)
  })

  it('rechecks personal Bot task ownership after resolving changes', async () => {
    const { history, save, grant, bot, diff } = await shared()
    bot.mockReturnValue({ itemId: 'item-a' })
    await history.share(
      { ...grant, target: 'owner', requestId: 'task-a', details: false },
      'client',
    )
    save(['src/api/a'])
    diff.mockImplementationOnce(async () => {
      bot.mockReturnValue({ itemId: 'other' })
      return [{ path: '/src/api/a', change: 'added' }]
    })
    await expect(history.query({ sessionId: 'owner' }, 'task-a')).rejects.toThrow()
    await expect(history.query({ sessionId: 'owner' }, 'task-b')).rejects.toThrow()
  })
})
