import assert from 'node:assert/strict'
import { execFile } from 'node:child_process'
import { randomUUID } from 'node:crypto'
import { mkdir, readFile, writeFile } from 'node:fs/promises'
import { join } from 'node:path'
import { setTimeout as wait } from 'node:timers/promises'
import { promisify } from 'node:util'
import { expect, it, vi } from 'vitest'
import type { LayerSummary } from '@shared/layerfs'
import { AcpConnection } from '../acp/connection'
import { estimatedTokens } from '../bots/context-budget'
import { ContextDelivery } from '../bots/context-delivery'
import { startTestHost, type TestHost } from '../testing/harness'
import { createLayerFixture } from '../testing/layer-fixture'
import { elapsed, git } from '../testing/workspace-load'

const binary = process.env.TUTTI_TEST_LAYERFS_BIN
const file = 'src/api/parse.cjs'
const tool = 'query_workspace_changes'
const check = promisify(execFile)
const operation = (sessionId: string) => ({ sessionId, generation: 1, operationId: randomUUID() })
const parse = (revision: number) => `module.exports = input => {
  if (!(input instanceof Uint8Array)) throw new TypeError('bytes expected')
  return input.length + ${revision}
}
`
function folder(layer?: LayerSummary) {
  assert(layer?.phase === 'ready')
  return layer.cwd
}

async function fixture(run: (h: TestHost, baseOid: string) => Promise<void>) {
  const { data, dispose } = await createLayerFixture('lc-')
  const project = join(data, 'repo')
  let instance: TestHost | undefined
  try {
    vi.stubEnv('TUTTI_LAYERFS', '1')
    vi.stubEnv('TUTTI_LAYERFS_BIN', binary!)
    await mkdir(join(project, 'src/api'), { recursive: true })
    await mkdir(join(project, 'docs'))
    await writeFile(join(project, file), 'module.exports = text => text.length\n')
    await git(project, 'init', '-b', 'main', '--template=')
    await git(project, 'add', '.')
    await git(project, 'commit', '-m', 'api')
    const baseOid = await git(project, 'rev-parse', 'HEAD')
    instance = await startTestHost({
      projectDir: project,
      userDataPath: data,
      promptSuggestions: false,
      onTerminalCall: () => ({ result: { kind: 'closed' } }),
    })
    const client = instance.connect()
    await client.request('projects.add', { path: project })
    expect(
      await client.request('layerfs.capabilities', {
        protocol: 1,
        verify: true,
        projectPath: project,
      }),
    ).toMatchObject({ verified: true, baseOid })
    client.disconnect()
    await run(instance, baseOid)
    expect(await git(project, 'status', '--porcelain')).toBe('')
    expect(await git(project, 'rev-parse', 'HEAD')).toBe(baseOid)
  } finally {
    await instance?.stop()
    vi.unstubAllEnvs()
    await dispose()
  }
}

function reader(h: TestHost, baseOid: string) {
  const client = h.connect()
  async function create() {
    const s = await client.request('sessions.createLayerfs', {
      projectPath: h.project,
      agentId: 'fake-agent',
      baseOid,
      requestId: randomUUID(),
      intentId: randomUUID(),
    })
    await client.open(s.id)
    await client.untilStatus(s.id, 'ready')
    const root = folder(s.layerfs)
    let checkpoint = s.layerfs!.checkpoint!
    async function save() {
      const request = { ...operation(s.id), expectedCommit: checkpoint }
      const result = await client.request('layerfs.save', request)
      expect(result.checkpoint).not.toBe(checkpoint)
      checkpoint = result.checkpoint!
      return { checkpoint, request }
    }
    return { id: s.id, root, save, pause: () => client.request('layerfs.suspend', operation(s.id)) }
  }
  return { client, create }
}

// Both arms run the same real runtime check against the publisher's last saved source.
// Only an explicit user inspection can change the fixture's choice of call signature.
async function invoke(cwd: string, bytes: boolean, expected: number) {
  const result = await check(
    process.execPath,
    [
      '-e',
      `const f=require('./${file}')
try { console.log(f(${bytes ? 'Uint8Array.of(65)' : "'a'"})) }
catch(e){if(e instanceof TypeError && e.message==='bytes expected') console.log('stale');else throw e}`,
    ],
    { cwd },
  )
  const printed = result.stdout.trim()
  if (printed === 'stale') return false
  expect(printed).toBe(String(expected))
  return true
}

it.runIf(binary)(
  'attributes a subscribed change once, measures a user-approved attachment and leaves unrelated inboxes idle',
  () =>
    fixture(async (h, base) => {
      const { client, create } = reader(h, base)
      const a = await create(),
        b = await create(),
        c = await create()
      const prompt = vi.spyOn(AcpConnection.prototype, 'prompt')
      const count = (sessionId: string) =>
        client.events.filter(
          (e) => e.type === 'layerfs.changed' && e.sessionId === sessionId && e.count > 0,
        ).length
      async function follow(target: string, path: string) {
        const { issued } = await client.request('layerfs.share', {
          sessionId: a.id,
          target,
          paths: ['src/api', 'notes'],
          history: false,
          fork: false,
          details: true,
          durationMs: 600_000,
        })
        const grantId = issued.find((g) => g.target === target)!.id
        await client.request('layerfs.subscribe', { sessionId: target, grantId, paths: [path] })
        return grantId
      }
      const irrelevant = await follow(c.id, 'notes')
      const rows = []
      try {
        for (const enabled of [false, true, true, false, true, false, false, true]) {
          const seq: number = rows.length + 1
          if (seq > 1) {
            await writeFile(join(a.root, file), 'module.exports = text => text.length\n')
            await a.save()
          }
          const grantId = enabled ? await follow(b.id, 'src/api') : undefined
          const before = count(b.id)
          const calls = prompt.mock.calls.length
          await writeFile(join(a.root, file), parse(seq))
          await mkdir(join(a.root, 'misc'), { recursive: true })
          await writeFile(join(a.root, 'misc/log.md'), String(seq))
          const start = performance.now()
          const { checkpoint, request } = await a.save()
          const saved = elapsed(start)
          if (enabled) await client.until(() => count(b.id) > before)
          else await wait(320)
          const notified = enabled ? elapsed(start) : null
          const page = await client.request('layerfs.query', { sessionId: b.id, unread: true })
          const queried = elapsed(start)
          expect(page.complete).toBe(true)
          expect(page.unread).toBe(Number(enabled))
          expect(page.events).toHaveLength(Number(enabled))
          let observed = false
          if (grantId) {
            const event = page.events[0]!
            expect(event.commit).toBe(checkpoint)
            expect(event.paths.map((p) => p.path)).toEqual([file])
            const diff = await client.request('layerfs.file', {
              sessionId: b.id,
              grantId,
              eventId: event.eventId,
              path: file,
            })
            expect(diff.after).toBe(parse(seq))
            observed = diff.after!.includes('Uint8Array')
          }
          const verdict = await invoke(a.root, observed, seq + 1)
          expect(verdict).toBe(enabled)
          if (!verdict) expect(await invoke(a.root, true, seq + 1)).toBe(true)
          expect((await client.request('layerfs.save', request)).checkpoint).toBe(checkpoint)
          await wait(250)
          expect(count(b.id) - before).toBe(Number(enabled))
          expect(count(c.id)).toBe(0)
          const idlePrompts = prompt.mock.calls.length - calls
          expect(idlePrompts).toBe(0)
          const text = 'Review the API for iteration ' + seq
          const queue = {
            sessionId: b.id,
            content: [{ type: 'text' as const, text }],
            requestId: randomUUID(),
            ...(enabled ? { layerToken: page.watermark } : {}),
          }
          await client.request('sessions.queue', queue)
          await client.until(
            () => client.entries(b.id).filter((e) => e.kind === 'turn_end').length === seq,
          )
          await client.untilStatus(b.id, 'ready')
          const wire = prompt.mock.calls
            .slice(calls)
            .filter(([, blocks]) => JSON.stringify(blocks).includes(text))
          expect(wire).toHaveLength(1)
          const contents = JSON.stringify(wire[0]![1])
          expect(contents.includes(file)).toBe(enabled)
          expect(contents).not.toContain('misc/log.md')
          expect(
            JSON.stringify(client.entries(b.id).filter((e) => e.kind === 'user')),
          ).not.toContain(file)
          expect(await readFile(join(b.root, file), 'utf8')).toBe(
            'module.exports = text => text.length\n',
          )
          rows.push({
            enabled,
            seq,
            saved,
            notified,
            queried,
            notifications: count(b.id) - before,
            unrelated: count(c.id),
            idlePrompts,
            briefBytes: Buffer.byteLength(page.brief ?? ''),
            wireBytes: Buffer.byteLength(contents),
            estimatedTokens: estimatedTokens(contents),
            retries: Number(!verdict),
          })
          if (grantId) {
            await client.request('layerfs.ack', { sessionId: b.id, watermark: page.watermark })
            await client.request('layerfs.share', { sessionId: a.id, revoke: grantId })
          }
        }
        await client.request('layerfs.share', { sessionId: a.id, revoke: irrelevant })
        if (process.env.TUTTI_TEST_LAYERFS_EVIDENCE === '1')
          process.stdout.write('TUTTI_COORDINATION_MEASURE ' + JSON.stringify(rows) + '\n')
      } finally {
        prompt.mockRestore()
        for (const item of [c, b, a]) await item.pause()
      }
    }),
  300_000,
)

function tools(h: TestHost, sessionId: string, root: string) {
  const [server] = h.host.artifactService.servers(sessionId, root, 'all')
  assert(server?.type === 'http')
  const { url, headers } = server
  async function rpc(method: 'tools/list' | 'tools/call', params: Record<string, unknown>) {
    const response = await fetch(url, {
      method: 'POST',
      headers: {
        ...Object.fromEntries(headers.map(({ name, value }) => [name, value])),
        'Content-Type': 'application/json',
        Accept: 'application/json, text/event-stream',
      },
      body: JSON.stringify({ jsonrpc: '2.0', id: 1, method, params }),
    })
    expect(response.ok).toBe(true)
    const payload = (await response.json()) as {
      result?: { tools?: { name: string }[]; isError?: boolean; content?: unknown[] }
      error?: { message: string }
    }
    if (!payload.result) throw new Error(payload.error?.message ?? 'Missing test response')
    return payload.result
  }
  return {
    hasTool: async () => (await rpc('tools/list', {})).tools?.some((t) => t.name === tool),
    query: async (requestId: string) =>
      rpc('tools/call', { name: tool, arguments: { requestId, paths: ['src/api'] } }),
  }
}

it.runIf(binary)(
  'routes a saved revision only to an explicitly linked personal task without modifying its execution evidence',
  () =>
    fixture(async (h, base) => {
      const { client, create } = reader(h, base)
      const source = await create()
      const manager = h.host.bots
      const bot = await client.request('bots.create', {
        name: 'Maintainer',
        handle: 'maintainer',
        agentId: 'fake-agent',
        roleMarkdown: '# Maintain the example project',
        grants: [
          { kind: 'project', hostId: null, path: h.project, name: 'Sample', level: 'commands' },
        ],
      })
      await client.request('bots.update', {
        botId: bot.id,
        changes: { coordination: { enabled: true } },
      })
      const { sessionId } = await client.request('bots.sendMain', {
        botId: bot.id,
        requestId: randomUUID(),
        text: 'Check the parser contract.',
      })
      const session = await client.open(sessionId)
      await client.untilEntry(sessionId, (e) => e.kind === 'turn_end')
      await client.untilStatus(sessionId, 'ready')
      const task = await manager.dispatch({
        botId: bot.id,
        projectPath: h.project,
        title: 'Parser contract',
        prompt: 'Read the public interface.',
        level: 'read',
        source: { kind: 'main', sessionId },
        targetHostId: null,
        worktree: false,
      })
      await vi.waitFor(
        async () => {
          expect((await manager.workOf(bot.id)).find((t) => t.id === task.id)?.status).toBe(
            'delivered',
          )
        },
        { timeout: 20_000 },
      )
      await client.untilStatus(sessionId, 'ready')
      const api = tools(h, sessionId, session.session.projectPath)
      const grant = {
        sessionId: source.id,
        target: sessionId,
        requestId: task.id,
        paths: ['src/api'],
        durationMs: 600_000,
        history: false,
        details: false,
        fork: false,
      }
      const apply = () => client.request('layerfs.share', grant)
      const calls = vi.spyOn(h.host.artifactService, 'notifySessionToolsChanged')
      const current = async () => {
        const all = await manager.workOf(bot.id)
        expect(all).toHaveLength(1)
        return JSON.stringify({
          id: all[0]!.id,
          session: all[0]!.sessionId,
          review: all[0]!.acceptance,
          result: all[0]!.summary,
        })
      }
      try {
        const evidence = await current()
        expect(await api.hasTool()).toBe(false)
        calls.mockClear()
        const issued = (await apply()).issued[0]!
        expect(issued.requestId).toBe(task.id)
        expect(await api.hasTool()).toBe(true)
        await writeFile(join(source.root, file), parse(1))
        await writeFile(join(source.root, 'another.cjs'), 'module.exports = true\n')
        const { checkpoint } = await source.save()
        const review = await api.query(task.id)
        expect(review.isError).not.toBe(true)
        expect(JSON.stringify(review.content)).toContain(checkpoint)
        expect(JSON.stringify(review.content)).toContain(file)
        expect(JSON.stringify(review.content)).not.toContain('another.cjs')
        expect(JSON.stringify(review.content)).not.toContain('Uint8Array')
        const turn = { sessionId, messageId: randomUUID(), text: 'What changed?' }
        const scope = manager.ownerContextScope(sessionId)
        assert(scope)
        const added = new ContextDelivery(scope)
        const hidden = await manager.mainTurnContext(bot.id, turn, 4096, undefined, added)
        expect(hidden).toContain(file)
        expect(hidden).not.toContain('another.cjs')
        const note = hidden!.slice(hidden!.indexOf('Shared file checkpoints.'))
        expect(estimatedTokens(note)).toBeLessThanOrEqual(400)
        const accepted = added.commit(scope, undefined)
        expect(accepted).toBeDefined()
        const next = await manager.mainTurnContext(
          bot.id,
          turn,
          4096,
          undefined,
          new ContextDelivery(scope, accepted),
        )
        expect(next ?? '').not.toContain(file)
        expect(await current()).toEqual(evidence)
        expect(calls).toHaveBeenCalledWith(sessionId)
        calls.mockClear()
        await client.request('layerfs.share', { sessionId: source.id, revoke: issued.id })
        expect(calls).toHaveBeenCalledWith(sessionId)
        expect(await api.hasTool()).toBe(false)
        expect((await client.request('layerfs.access', { sessionId })).received).toEqual([])
        expect(await current()).toEqual(evidence)
        const revoked = await manager.mainTurnContext(bot.id, turn, 4096)
        expect(revoked ?? '').not.toContain(file)
        if (process.env.TUTTI_TEST_LAYERFS_EVIDENCE === '1')
          process.stdout.write(
            'TUTTI_COORDINATION_BOT ' +
              JSON.stringify({
                existing: 1,
                related: 1,
                afterRevocation: 0,
                delta: Buffer.byteLength(note),
                estimatedTokens: estimatedTokens(note),
                repeated: 0,
              }) +
              '\n',
          )
      } finally {
        calls.mockRestore()
        await source.pause()
      }
    }),
  300_000,
)
