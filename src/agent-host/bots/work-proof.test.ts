import { createHash } from 'node:crypto'
import { mkdir, mkdtemp, realpath, rm, symlink, truncate, writeFile } from 'node:fs/promises'
import { tmpdir } from 'node:os'
import path from 'node:path'
import { setTimeout as wait } from 'node:timers/promises'
import { deflateSync } from 'node:zlib'
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import type { SessionSummary } from '@shared/agent-host'
import type { Bot, BotRequest, BotSessionRef } from '@shared/bots'
import type { BotResultBatch } from '@shared/bot-delivery'
import type { SessionView, ThreadEntry, ToolEntry } from '@shared/thread'
import type { ArtifactStore, FoundVersion } from '../artifacts/store'
import { resultContent, toolView } from '../claude/tools'
import { commandFacts, fenced, ThreadMapper } from '../codex/mapper'
import type { ThreadItem } from '../codex/protocol'
import { SessionMapper } from '../opencode/mapper'
import { TestThread } from '../opencode/testing'
import type { SessionManager } from '../sessions'
import type { BotDeliveryReport } from './delivery'
import { beginReview, findings, passed as accepted, withProof } from './review'
import { readBotProof, recheckBotResult, recordBotResult } from './work-proof'
import { WorkReviews } from './work-reviews'

let project: string

async function prepareTests(root: string) {
  await mkdir(path.join(root, 'tests'))
  for (const name of ['pairing.test.ts', 'legacy.test.ts', 'pair.js', 'test_pair.py']) {
    await writeFile(path.join(root, 'tests', name), 'fixture')
  }
}

beforeEach(async () => {
  project = await realpath(await mkdtemp(path.join(tmpdir(), 'bot-proof-')))
  await prepareTests(project)
})

afterEach(async () => {
  await rm(project, { recursive: true, force: true })
})

function run(
  id: string,
  input: string,
  output: string,
  status: ToolEntry['status'] = 'completed',
): ToolEntry {
  return {
    kind: 'tool',
    id,
    ...commandFacts(input, project, null),
    status,
    content: [{ type: 'markdown', markdown: fenced(output) }],
    permission: null,
    permissionResult: null,
  }
}

function read(id: string, file: string, line: number, content: string): ToolEntry {
  return {
    kind: 'tool',
    id,
    ...toolView('Read', { file_path: file, offset: line }, project),
    status: 'completed',
    content: resultContent(
      'Read',
      { type: 'tool_result', tool_use_id: id, content },
      { type: 'text', file: { content, startLine: line } },
      [],
    )!,
    permission: null,
    permissionResult: null,
  }
}

const vitest = 'pnpm exec vitest run tests/pairing.test.ts'
const passed = ' Test Files  1 passed (1)\n      Tests  2 passed (2)'
const node =
  '✔ pairing (1ms)\n✔ legacy (1ms)\nℹ tests 2\nℹ suites 0\nℹ pass 2\nℹ fail 0\nℹ cancelled 0\nℹ skipped 0\nℹ todo 0\nℹ duration_ms 72.3'
const pytest = '...                                    [100%]\n3 passed in 0.05s'

function report(summary = passed, root = project) {
  return ` RUN  v5.0.5 ${root}\n\n${summary}\n   Start at  15:05:35\n   Duration  184ms (tests 8%)`
}

const success = (root = project) => run('one', vitest, report(passed, root))

type Command = Extract<ThreadItem, { type: 'commandExecution' }>

function codex(
  at: number,
  overrides: Partial<Command> = {},
  first?: Partial<Command>,
  repeated?: Partial<Command>,
) {
  const thread = new TestThread()
  thread.state.session.origin = 'bot_work'
  thread.now = at
  const mapper = new ThreadMapper({ cwd: project })
  const item: Command = {
    type: 'commandExecution',
    id: 'call_0',
    command: `/bin/bash -lc '${vitest}'`,
    cwd: project,
    status: 'completed',
    commandActions: [{ type: 'unknown', command: vitest }],
    aggregatedOutput: report(),
    exitCode: 0,
    ...overrides,
  }
  const send = (method: string, command: Command) =>
    thread.apply(
      mapper.notification(method, { threadId: 't', turnId: 'r', item: command }, thread.context())!,
    )
  send('item/started', {
    ...item,
    status: 'inProgress',
    aggregatedOutput: null,
    exitCode: null,
    ...first,
  })
  send('item/completed', item)
  if (repeated) send('item/completed', { ...item, ...repeated })
  return thread.entries
}

function openCode(
  at: number,
  name: string,
  input: Record<string, unknown>,
  text: string,
  metadata: Record<string, unknown> = {},
  repeated?: Record<string, unknown>,
) {
  const thread = new TestThread()
  thread.state.session.origin = 'bot_work'
  thread.now = at - 1
  const mapper = new SessionMapper(project)
  const ids = { sessionID: 's', assistantMessageID: 'msg_1', id: 'call_1' }
  const content = [{ type: 'text' as const, text }]
  for (const event of [
    { type: 'session.tool.input.started', data: { ...ids, name } },
    { type: 'session.tool.called', data: { ...ids, input } },
    { type: 'session.tool.success', data: { ...ids, content, metadata } },
  ] as const) {
    thread.apply(mapper.event(event, thread.context())!)
  }
  if (repeated)
    thread.apply(
      mapper.event(
        { type: 'session.tool.success', data: { ...ids, content, metadata: repeated } },
        thread.context(),
      )!,
    )
  return thread.entries
}

async function fixture(tools: ThreadEntry[] | ((at: number) => ThreadEntry[])) {
  await wait(5)
  const at = Date.now()
  const bot: BotSessionRef = {
    botId: 'owner',
    role: 'work',
    requestId: 'job',
    homeHostId: null,
    sourceKind: 'main',
  }
  const query = {
    sessionId: 'worker',
    requestId: 'job',
    botId: 'owner',
    since: at,
    project,
    hostId: null,
  }
  const summary: Partial<SessionSummary> = {
    id: query.sessionId,
    agentId: 'codex',
    origin: 'bot_work',
    bot,
    projectPath: project,
    status: 'ready',
    archivedAt: null,
    updatedAt: at,
    lastTurn: { reason: 'end_turn', endedAt: at },
  }
  const prompt: Extract<ThreadEntry, { kind: 'user' }> = {
    kind: 'user',
    id: 'ask',
    content: [],
    at,
    from: {
      sessionId: 'main',
      title: 'Owner',
      bot: { id: 'owner', name: 'Owner', level: 'commands' },
    },
  }
  const entries: ThreadEntry[] = [
    prompt,
    ...(typeof tools === 'function' ? tools(at) : tools),
    { kind: 'turn_end', id: 'end', stopReason: 'end_turn', durationMs: 0 },
  ]
  const session: Partial<SessionView> = {
    id: query.sessionId,
    agentId: summary.agentId,
    status: 'ready',
    projectPath: project,
    bot,
    origin: 'bot_work',
    queue: [],
  }
  const reader: Pick<SessionManager, 'summary' | 'botRefOf' | 'sessionFolder' | 'snapshot'> = {
    summary: () => summary as SessionSummary,
    botRefOf: () => bot,
    sessionFolder: () => summary.worktree?.path ?? project,
    snapshot: async () => ({
      entries,
      seq: 1,
      session: session as SessionView,
      older: null,
      plan: null,
    }),
  }
  const sessions = reader as SessionManager
  return {
    bot,
    entries,
    prompt,
    query,
    sessions,
    session,
    summary,
    proof: () => readBotProof(sessions, query),
  }
}

describe('Bot work evidence from stored thread entries', () => {
  it('requires the current grant and exact report when reading a material', async () => {
    const batch: BotResultBatch = {
      revision: 1,
      reportedAt: 1000,
      requestId: 'r',
      sessionId: 's',
      project,
      root: project,
      checks: [],
      materials: [
        {
          kind: 'file',
          role: 'final',
          path: 'result.md',
          state: 'available',
          fingerprint: 'a'.repeat(64),
        },
      ],
    }
    const request = {
      id: 'r',
      botId: 'b',
      sessionId: 's',
      projectPath: project,
      targetHostId: 'worker-host',
      delivery: { results: [batch] },
    } as BotRequest
    let granted = true
    let scenario: 'offline' | 'revoke' | 'foreign' = 'offline'
    const remote = vi.fn(async () => {
      if (scenario === 'offline')
        return { ok: false as const, code: 'offline' as const, message: 'offline' }
      if (scenario === 'revoke') granted = false
      const foreign = {
        ...batch,
        sessionId: 'another-session',
        preview: { key: 'result.md', text: 'Foreign contents', truncated: false },
      }
      return {
        ok: true as const,
        data: { delivery: { summary: 'Result', reportedAt: 1000, results: [foreign] } },
      }
    })
    const reviews = new WorkReviews({
      bots: new Map([['b', { id: 'b' } as Bot]]),
      requests: new Map([['r', request]]),
      sessions: {},
      active: () => true,
      now: () => 2000,
      coordination: () => null,
      access: () => granted,
      remote,
      save: vi.fn(),
      notifyChange: vi.fn(),
      send: vi.fn(),
      dispatch: vi.fn(),
      ready: vi.fn(),
    })
    expect((await reviews.result(request, 1)).materials[0]?.state).toBe('offline')
    expect(remote).toHaveBeenCalledWith({
      kind: 'work_delivery',
      op: 'read',
      hostId: 'worker-host',
      sessionId: 's',
      revision: 1,
    })
    scenario = 'foreign'
    const unknown = await reviews.result(request, 1, 'result.md')
    expect(unknown.materials[0]?.state).toBe('unverified')
    expect(unknown.preview).toBeUndefined()
    await expect(reviews.result(request, 1, 'another.md')).rejects.toThrow('Choose a material')
    await expect(reviews.result(request, 2)).rejects.toThrow('no longer available')
    scenario = 'revoke'
    await expect(reviews.result(request, 1, 'result.md')).rejects.toThrow('no longer available')
  })

  it('binds a result report to the actual local files and immutable artifact version', async () => {
    const localFile = path.join(project, 'comparison.md')
    const artifactFile = path.join(project, 'saved-html')
    const huge = path.join(project, 'large.txt')
    await writeFile(localFile, 'First comparison\n')
    const firstArtifact = '<p>First version</p>'
    await writeFile(artifactFile, firstArtifact)
    await writeFile(huge, '')
    await truncate(huge, 4 * 1024 * 1024 + 1)
    await symlink(localFile, path.join(project, 'link.md'))
    const { sessions, query, bot } = await fixture([])
    const saved = {
      artifact: { project, title: 'Comparison', deletedAt: null },
      version: { author: query.sessionId, version: 1 },
      files: [
        { path: 'index.html', hash: createHash('sha256').update(firstArtifact).digest('hex') },
      ],
    } as FoundVersion
    const store: Pick<ArtifactStore, 'get' | 'content'> = {
      get: vi.fn(async () => saved),
      content: vi.fn(async () => ({
        version: 1,
        title: 'Comparison',
        key: 'a'.repeat(64),
        files: [{ path: 'index.html', file: artifactFile, size: 20 }],
        type: null,
        strict: false,
        ownerAccountId: null,
      })),
    }
    const report: BotDeliveryReport = {
      summary: 'Ready to review',
      checks: [],
      checksMs: null,
      rule: null,
      steps: [],
      materials: [
        { role: 'final', kind: 'file', path: 'comparison.md' },
        { role: 'final', kind: 'artifact', id: 'art_example', version: 1 },
        { role: 'evidence', kind: 'file', path: 'missing.txt' },
        { role: 'process', kind: 'file', path: 'link.md' },
        { role: 'process', kind: 'file', path: 'large.txt' },
      ],
    }
    const batch = await recordBotResult(
      sessions,
      store,
      query.sessionId,
      null,
      report,
      1,
      query.since,
    )
    expect(batch).toMatchObject({
      requestId: query.requestId,
      sessionId: query.sessionId,
      project,
      root: project,
      revision: 1,
    })
    expect(batch?.materials.map((entry) => entry.state)).toEqual([
      'available',
      'available',
      'missing',
      'unverified',
      'too_large',
    ])
    expect(JSON.stringify(batch)).not.toContain('First comparison')
    expect(store.get).toHaveBeenLastCalledWith('art_example', { project, version: 1 })
    expect(
      (await recheckBotResult(sessions, store, batch!, null, 'comparison.md')).preview,
    ).toEqual({ key: 'comparison.md', text: 'First comparison\n', truncated: false })
    expect(
      (await recheckBotResult(sessions, store, batch!, null, 'art_example:1')).preview,
    ).toEqual({ key: 'art_example:1', text: firstArtifact, truncated: false })

    await writeFile(localFile, 'Second comparison\n')
    const later = await recordBotResult(
      sessions,
      store,
      query.sessionId,
      null,
      report,
      2,
      query.since + 1,
    )
    expect(later?.materials[0]?.fingerprint).not.toBe(batch?.materials[0]?.fingerprint)
    const rechecked = await recheckBotResult(sessions, store, batch!, null)
    expect(rechecked.materials.map((entry) => entry.state)).toEqual([
      'changed',
      'available',
      'missing',
      'unverified',
      'too_large',
    ])
    expect(
      (await recheckBotResult(sessions, store, batch!, null, 'comparison.md')).preview,
    ).toBeUndefined()
    await rm(artifactFile)
    expect((await recheckBotResult(sessions, store, batch!, null)).materials[1]?.state).toBe(
      'missing',
    )
    bot.homeHostId = 'other-home'
    expect(
      await recordBotResult(sessions, store, query.sessionId, null, report, 3, query.since + 2),
    ).toBeNull()
    expect(
      (await recheckBotResult(sessions, store, batch!, null)).materials.every(
        (entry) => entry.state === 'unverified',
      ),
    ).toBe(true)
  })

  it('requires a review finding even when the file is available and keeps incomplete evidence blocked', async () => {
    const h = await fixture([success()])
    const proof = (await h.proof())!
    const requirements = beginReview(
      { done_when: [{ text: 'Preserve pairing', evidence: 'vitest tests/pairing.test.ts' }] },
      h.query.since,
    )
    const checked = withProof(requirements, {
      ...proof,
      result: { revision: 1, state: 'verified' },
    })
    expect(accepted(checked)).toBe(false)
    const assess = {
      kind: 'assess' as const,
      requestId: proof.requestId,
      revision: checked.revision,
      version: proof.version,
      findings: [
        {
          criterionId: checked.criteria[0]!.id,
          evidenceRefs: [proof.evidence[0]!.id],
          outcome: 'passed' as const,
          reason: 'The regression tests cover existing pairs.',
        },
      ],
    }
    expect(accepted(findings(checked, assess))).toBe(true)
    for (const state of ['failed', 'unverified'] as const) {
      const incomplete = withProof(checked, { ...proof, result: { revision: 1, state } })
      expect(accepted(findings(incomplete, assess))).toBe(false)
    }
    const replaced = withProof(checked, { ...proof, result: { revision: 2, state: 'verified' } })
    expect(replaced.revision).toBe(checked.revision + 1)
    expect(() => findings(replaced, assess)).toThrow('current version and revision')
    expect(
      accepted(findings(withProof(checked, { ...checked.proof!, coverage: 'truncated' }), assess)),
    ).toBe(false)
  })
  it('acknowledges only a completed follow-up from the admitted Bot', async () => {
    const h = await fixture([])
    const text = 'Tutti review job revision 1\nSupply the missing evidence.'
    h.prompt.content = [{ type: 'text', text }]
    expect(await h.proof()).toHaveProperty(
      'followUp',
      createHash('sha256').update(text).digest('hex'),
    )
    h.prompt.from = undefined
    expect(await h.proof()).not.toHaveProperty('followUp')
  })

  it('returns stable, versioned references to executed checks without forwarding raw data', async () => {
    const h = await fixture([
      run('one', vitest, report('token=private\n' + passed)),
      run(
        'two',
        'pnpm exec vitest run tests/legacy.test.ts',
        report(' Test Files  1 failed (1)\n      Tests  1 failed (1)'),
        'failed',
      ),
    ])
    const first = await h.proof()
    expect(first).toMatchObject({
      sessionId: 'worker',
      project,
      requestId: 'job',
      hostId: null,
      evidence: [
        { method: 'command', entryId: 'one', outcome: 'passed', at: h.query.since },
        { method: 'command', entryId: 'two', outcome: 'failed' },
      ],
    })
    expect(first!.evidence[0].version).toEqual(first!.version)
    expect(first!.evidence[0].label).toContain('tests/pairing.test.ts')
    expect(first!.evidence[1].label).toContain('tests/legacy.test.ts')
    expect(first!.evidence[0].id).not.toEqual(first!.evidence[1].id)
    expect(JSON.stringify(first)).not.toContain('private')
    expect(await h.proof()).toEqual(first)
    expect(
      (await readBotProof(h.sessions, { ...h.query, since: h.query.since + 1 }))?.evidence ?? [],
    ).toEqual([])
  })

  it('excludes claims, shell wrappers, denied or skipped tests, empty runs and unrelated logs', async () => {
    const h = await fixture([
      { kind: 'agent', id: 'claim', markdown: passed, attachments: [], streaming: false },
      run('echo', 'echo ok', report()),
      run('pipe', vitest + ' | cat', report()),
      run('root', vitest + ' --root=/elsewhere', report()),
      run('foreign', vitest, ' RUN  v5.0.5 /other/worktree\n' + passed),
      run('wrong-count', vitest, report('Test Files  1 passed (1)\nTests  1 passed (2)')),
      run('mixed', vitest, report('Test Files  1 failed (1)\nTests  1 passed (1)')),
      run('skip', vitest, report('Test Files  1 passed (1)\nTests  1 passed | 1 skipped (2)')),
      run('empty', vitest, report('Test Files  1 passed (1)\nTests  0 passed (0)')),
      run('notests', vitest, 'No test files found, exiting with code 0'),
      run('bad', vitest, 'OK\nall checks passed'),
      run('wrong', 'cat old.log', report()),
      run('unknown', vitest, report(), 'cancelled'),
      {
        ...run('denied', vitest, report()),
        permissionResult: { optionId: 'deny', kind: 'reject_once' },
      },
      { ...run('missing', vitest, report()), rawInput: undefined },
      { ...run('undone', vitest, report()), undone: true },
      run('misleading', vitest, report(), 'failed'),
    ])
    expect((await h.proof())?.evidence).toEqual([])
  })

  it('rejects stale, foreign or unattributed turns and stops at a turn boundary', async () => {
    const h = await fixture([success()])
    h.entries.push(success())
    h.prompt.at = h.query.since - 1
    expect((await h.proof())?.evidence).toEqual([])
    h.prompt.at = h.query.since
    h.prompt.from!.bot!.id = 'foreign'
    expect((await h.proof())?.evidence).toEqual([])
    delete h.prompt.from
    expect((await h.proof())?.evidence).toEqual([])
  })

  it('keeps current evidence on a supplement and rejects an unconsumed prompt', async () => {
    const h = await fixture([success()])
    const first = await h.proof()
    h.entries.push(
      { ...h.prompt, id: 'supplement', at: Date.now() },
      run('second', 'vitest run tests/legacy.test.ts', report()),
      { kind: 'turn_end', id: 'end-2', stopReason: 'end_turn', durationMs: 1 },
    )
    h.summary.lastTurn!.endedAt = Date.now()
    const next = await h.proof()
    expect(next?.evidence).toHaveLength(2)
    expect(next?.evidence[0]).toEqual(first?.evidence[0])
    h.session.queue = [{ id: 'change', content: [], at: Date.now() }]
    expect(await h.proof()).toBeNull()
  })

  it('rejects inconsistent snapshot ownership, project, agent and execution state', async () => {
    const h = await fixture([success()])
    const initial = { ...h.session }
    for (const change of [
      { bot: { ...h.bot, role: 'main' as const } },
      { bot: { ...h.bot, homeHostId: 'other' } },
      { bot: { ...h.bot, sourceKind: 'channel' as const } },
      { projectPath: tmpdir() },
      { agentId: 'opencode' as const },
      { status: 'running' as const },
    ]) {
      Object.assign(h.session, initial, change)
      expect(await h.proof()).toBeNull()
    }
    Object.assign(h.session, initial)
    h.summary.bot = { ...h.bot, requestId: 'other' }
    expect(await h.proof()).toBeNull()
  })

  it('checks the sending device and host when a paired computer initiates the turn', async () => {
    const h = await fixture([success()])
    h.prompt.from!.hostId = 'other'
    expect((await h.proof())?.evidence).toEqual([])
    delete h.prompt.from!.hostId
    h.prompt.from!.sessionId = ''
    h.bot.homeHostId = 'home'
    const remote = () => readBotProof(h.sessions, h.query, 'home')
    expect((await remote())?.evidence).toEqual([])
    h.prompt.device = { id: 'other', name: 'other' }
    expect((await remote())?.evidence).toEqual([])
    h.prompt.device.id = 'home'
    expect((await remote())?.evidence).toHaveLength(1)
    h.prompt.from!.hostId = 'other'
    expect((await remote())?.evidence).toEqual([])
  })

  it('only uses checks in finished turns within the host clock bounds', async () => {
    const h = await fixture([success()])
    h.summary.lastTurn!.endedAt = h.query.since - 1
    expect((await h.proof())?.evidence ?? []).toEqual([])
    h.summary.lastTurn!.endedAt = h.query.since
    h.entries.pop()
    expect((await h.proof())?.evidence).toEqual([])
    h.entries.push({ kind: 'turn_end', id: 'cancel', stopReason: 'cancelled', durationMs: 1 })
    expect((await h.proof())?.evidence).toEqual([])
  })

  it('binds local and remote ownership to Bot work from the owner chat and rechecks after an await', async () => {
    const h = await fixture([success()])
    for (const override of [
      { botId: 'foreign' },
      { requestId: 'other' },
      { sessionId: 'other' },
      { hostId: 'remote' },
      { project: tmpdir() },
    ]) {
      expect(await readBotProof(h.sessions, { ...h.query, ...override })).toBeNull()
    }
    h.bot.homeHostId = 'home'
    expect(await h.proof()).toBeNull()
    expect(await readBotProof(h.sessions, h.query, 'foreign-home')).toBeNull()
    expect((await readBotProof(h.sessions, h.query, 'home'))?.hostId).toBeNull()
    h.bot.homeHostId = null
    h.bot.sourceKind = 'channel'
    expect(await h.proof()).toBeNull()
    h.bot.sourceKind = 'main'
    h.summary.origin = 'user'
    expect(await h.proof()).toBeNull()
    h.summary.origin = 'bot_work'
    const pending = h.proof()
    h.bot.requestId = 'reassigned'
    expect(await pending).toBeNull()
  })

  it('recognizes direct Node and pytest summaries and keeps skipped runs out', async () => {
    const file = path.join(project, 'tests', 'pair.js')
    const py = path.join(project, 'tests', 'test_pair.py')
    const h = await fixture([
      run('node', 'node --test ' + file, node),
      run('miss', 'node --test ' + file, node.replace('skipped 0', 'skipped 1')),
      run('py', 'python3 -m pytest -q ' + py, pytest),
      run('skip', 'pytest ' + py, '..s  [100%]\n=== 2 passed, 1 skipped in 1.00s ==='),
      run(
        'fail',
        'pytest tests/test_pair.py',
        `rootdir: ${project}\ntests/test_pair.py .F.  [100%]\n=== 1 failed, 2 passed in 1.00s ===`,
        'failed',
      ),
    ])
    const proof = await h.proof()
    expect(proof?.evidence.map((e) => [e.entryId, e.outcome])).toEqual([
      ['node', 'passed'],
      ['py', 'passed'],
      ['fail', 'failed'],
    ])
    expect(proof!.evidence[0].label).toContain('tests/pair.js')
    expect(proof!.evidence[1].label).toContain('tests/test_pair.py')
    expect(JSON.stringify(proof!.evidence)).not.toContain(project)
  })

  it('binds real mapped Codex and OpenCode commands to the supplied workspace and target', async () => {
    const h = await fixture(codex)
    expect((await h.proof())?.evidence).toMatchObject([
      { entryId: 't:call_0', label: expect.stringContaining('tests/pairing.test.ts') },
    ])
    const remote = await fixture((at) =>
      openCode(at, 'shell', { command: vitest, workdir: project }, report()),
    )
    remote.summary.agentId = remote.session.agentId = 'opencode'
    expect((await remote.proof())?.evidence).toMatchObject([
      { entryId: 't:call_1', label: expect.stringContaining('tests/pairing.test.ts') },
    ])
  })

  it('rejects Codex action text that hides the actual shell command', async () => {
    for (const command of [
      'cat previous.log',
      `/bin/bash -lc 'echo ok && ${vitest}'`,
      `sh ${vitest}`,
    ]) {
      const h = await fixture((at) => codex(at, { command }))
      expect((await h.proof())?.evidence).toEqual([])
    }
  })

  it('rejects a foreign or changed Codex working directory despite matching stdout', async () => {
    for (const cwd of [tmpdir(), '', path.join(project, 'tests')]) {
      const h = await fixture((at) => codex(at, { cwd }))
      expect((await h.proof())?.evidence).toEqual([])
    }
    const changed = await fixture((at) => codex(at, {}, { cwd: tmpdir() }))
    expect((await changed.proof())?.evidence).toEqual([])
  })

  it('requires Codex status, process exit and runner summary to agree', async () => {
    const aggregatedOutput = report(' Test Files  1 failed (1)\n      Tests  1 failed (1)')
    const h = await fixture((at) => codex(at, { exitCode: 1 }))
    expect((await h.proof())?.evidence).toEqual([])
    for (const exitCode of [0, 1]) {
      const failed = await fixture((at) =>
        codex(at, { status: 'failed', aggregatedOutput, exitCode }),
      )
      expect((await failed.proof())?.evidence.map((e) => e.outcome)).toEqual(
        exitCode ? ['failed'] : [],
      )
    }
  })

  it('checks OpenCode shell workdir and native exit even on a success event', async () => {
    for (const [workdir, exit] of [
      [project, 2],
      [project, '0'],
      [tmpdir(), 0],
      ['../other', 0],
      ['', 0],
      [null, 0],
    ]) {
      const h = await fixture((at) =>
        openCode(at, 'shell', { command: vitest, workdir }, report(), {
          status: 'completed',
          exit,
        }),
      )
      h.summary.agentId = h.session.agentId = 'opencode'
      expect((await h.proof())?.evidence).toEqual([])
    }
  })

  it('keeps the original nonzero exit when a later completion contradicts it', async () => {
    const h = await fixture((at) => codex(at, { exitCode: 2 }, undefined, { exitCode: 0 }))
    const remote = await fixture((at) =>
      openCode(at, 'shell', { command: vitest }, report(), { exit: 2 }, { exit: 0 }),
    )
    remote.summary.agentId = remote.session.agentId = 'opencode'
    for (const work of [h, remote]) {
      expect(work.entries[1]).toMatchObject({ execution: { exitCode: 2 } })
      expect((await work.proof())?.evidence).toEqual([])
    }
  })

  it('keeps missing exit codes unknown and rejects starts before the prompt', async () => {
    const h = await fixture((at) => codex(at, { exitCode: null }))
    const remote = await fixture((at) => openCode(at, 'shell', { command: vitest }, report()))
    remote.summary.agentId = remote.session.agentId = 'opencode'
    for (const work of [h, remote]) {
      expect(work.entries[1]).not.toHaveProperty('execution.exitCode')
      expect((await work.proof())?.evidence).toHaveLength(1)
      await wait(5)
      work.prompt.at = work.summary.lastTurn!.endedAt = Date.now()
      expect((await work.proof())?.evidence).toEqual([])
    }
  })

  it('uses the host-observed start of the actual command or read within the turn', async () => {
    const file = path.join(project, 'guide.md')
    await writeFile(file, 'Pair\n')
    const read = (at: number) =>
      openCode(at, 'read', { path: file }, `Read file ${file}, lines 1-1\n1: Pair`)
    const shell = (at: number) => openCode(at, 'shell', { command: vitest }, report(), { exit: 0 })
    for (const map of [codex, shell, read]) {
      const h = await fixture(map)
      if (map !== codex) h.summary.agentId = h.session.agentId = 'opencode'
      const started = h.query.since
      h.prompt.at = h.query.since = 1
      expect((await h.proof())?.evidence).toMatchObject([{ at: started }])
      h.summary.lastTurn!.endedAt = started - 1
      expect((await h.proof())?.evidence).toEqual([])
    }
  })

  it('rejects a numbered document printed from another folder or with a nonzero exit', async () => {
    const file = path.join(project, 'guide.md')
    await writeFile(file, 'Pair\n')
    const command = 'nl -ba ' + file
    const text = '     1\tPair'
    const h = await fixture((at) =>
      codex(at, { command, commandActions: [], cwd: tmpdir(), aggregatedOutput: text }),
    )
    expect((await h.proof())?.evidence).toEqual([])
    const remote = await fixture((at) => openCode(at, 'shell', { command }, text, { exit: 1 }))
    remote.summary.agentId = remote.session.agentId = 'opencode'
    expect((await remote.proof())?.evidence).toEqual([])
  })

  it('rejects unbound, misleading, contradictory and foreign test results', async () => {
    const file = path.join(project, 'tests', 'pair.js')
    const py = path.join(project, 'tests', 'test_pair.py')
    const h = await fixture([
      run('summary', vitest, passed),
      { ...success(), id: 'plain', content: [{ type: 'markdown', markdown: report() }] },
      run('missing-file', 'vitest run tests/absent.test.ts', report()),
      run('wrong-file', vitest, report(' ✓ tests/legacy.test.ts (2 tests) 5ms\n' + passed)),
      run('failed-row', vitest, report(' FAIL  tests/pairing.test.ts > failed\n' + passed)),
      run('verbose-empty', vitest + ' --reporter=verbose', report()),
      run('wrong-root', vitest, report(passed, tmpdir())),
      run('echo', 'echo ' + vitest, report()),
      { ...success(), id: 'wrong-title', title: 'cat old.log' },
      { ...success(), id: 'other-location', locations: [{ path: tmpdir() }] },
      run('interrupted', vitest, report() + '\n[Command was aborted before completion]'),
      run('no-node-root', 'node --test tests/pair.js', node),
      run('node-echo', 'node --test ' + file, node.slice(node.indexOf('ℹ tests'))),
      run('node-failed-row', 'node --test ' + file, node.replace('✔', '✖')),
      run('node-skip', 'node --test ' + file, node + '\n# SKIP'),
      run('py-empty', 'pytest -q', pytest),
      run('py-echo', 'pytest -q ' + py, '3 passed in 0.05s'),
      run('py-duplicate', 'pytest -q ' + py, pytest + '\n' + pytest),
      run('py-wrong', 'pytest -q ' + py, 'rootdir: /other\n' + pytest),
      run('py-other', 'pytest -q ' + py, 'tests/else.py ' + pytest),
    ])
    expect((await h.proof())?.evidence).toEqual([])
  })

  it('requires a matching reported file for an ambiguous Vitest substring filter', async () => {
    await mkdir(path.join(project, 'nested', 'tests'), { recursive: true })
    await writeFile(path.join(project, 'nested', 'tests', 'pairing.test.ts'), 'fixture')
    const h = await fixture([
      success(),
      run('wrong', vitest, report(' ✓ nested/tests/pairing.test.ts (2 tests) 5ms\n' + passed)),
      run('explicit', vitest, report(' ✓ tests/pairing.test.ts (2 tests) 5ms\n' + passed)),
    ])
    expect((await h.proof())?.evidence).toMatchObject([{ entryId: 'explicit' }])
  })

  it('redacts credentials in target names even when the target exists', async () => {
    const key = 'ghp_abcdef0123456789abcdef0123456789'
    const name = `tests/${key}.test.ts`
    await writeFile(path.join(project, name), 'fixture')
    const h = await fixture([run('verified', 'vitest run ' + name, report())])
    const proof = await h.proof()
    expect(proof?.evidence).toHaveLength(1)
    expect(JSON.stringify(proof)).not.toContain(key)
  })

  it('checks the exact numbered lines against a non-Git document without exposing its contents', async () => {
    const file = path.join(project, 'guide.md')
    await writeFile(file, 'Introduction\nPair manually\nKeep existing tokens\n')
    const h = await fixture([
      read('current', file, 2, 'Pair manually\nKeep existing tokens'),
      read('stale', file, 2, 'Old setup'),
      read('wrong-line', file, 1, 'Pair manually'),
      read('outside', path.join(project, '..', 'guide.md'), 2, 'Pair manually'),
      { ...read('absent', file, 1, 'Introduction'), content: [] },
    ])
    h.summary.agentId = h.session.agentId = 'claude-code'
    const proof = await h.proof()
    expect(proof?.evidence).toMatchObject([
      { entryId: 'current', method: 'document', outcome: 'passed' },
    ])
    expect(proof!.evidence[0].label).toContain('guide.md lines 2-3')
    expect(proof!.evidence[0].label).not.toContain(project)
    expect(JSON.stringify(proof)).not.toContain('Pair manually')
    await writeFile(file, 'Introduction\nChanged\nKeep existing tokens\n')
    const changed = await h.proof()
    expect(changed?.version).not.toEqual(proof!.version)
    expect(changed?.evidence).toEqual([])
  })

  it('checks the path, range and numbered text of OpenCode read results', async () => {
    const file = path.join(project, 'guide.md')
    await writeFile(file, 'Introduction\nPair manually\nKeep existing tokens\n')
    const header = `Read file ${file}, lines 2-3`
    const output = header + '\n2: Pair manually\n3: Keep existing tokens'
    for (const result of [
      output,
      output.replace(file, path.join(project, 'other.md')),
      output.replace('2-3', '1-3'),
      output.replace('2-3', '2-4'),
      output.replace('2: ', '1: '),
      output.replace('Pair manually', 'Unrelated text'),
    ]) {
      const h = await fixture((at) => openCode(at, 'read', { path: file }, result))
      h.summary.agentId = h.session.agentId = 'opencode'
      const proof = await h.proof()
      if (result !== output) expect(proof?.evidence).toEqual([])
      else
        expect(proof?.evidence).toMatchObject([
          { method: 'document', label: 'Document guide.md lines 2-3' },
        ])
    }
  })

  it('uses only a direct numbered print of the exact document in the Codex worktree', async () => {
    const file = path.join(project, 'guide.md')
    await writeFile(file, 'Pair\n\nDone\n')
    const text = '     1\tPair\n     2\t\n     3\tDone\n'
    const h = await fixture([
      run('numbered', 'nl -ba ' + file, text),
      run('echoed', 'echo ' + file, text),
      run('piped', 'cat -n ' + file + ' | head', text),
      run('relative', 'cat -n guide.md', text),
      run('other', 'cat -n ' + path.join(tmpdir(), 'guide.md'), text),
      run('incomplete', 'cat -n ' + file, '     1\tPair'),
      run('edited', 'cat -n ' + file, text.replace('Pair', 'Skip')),
      run('unnumbered', 'cat ' + file, text),
    ])
    const proof = await h.proof()
    expect(proof?.evidence).toMatchObject([
      { entryId: 'numbered', method: 'document', label: 'Document guide.md lines 1-3' },
    ])
    expect(JSON.stringify(proof)).not.toContain('Pair')
  })

  it('rejects missing worktrees, symlinks and oversized snapshots', async () => {
    const h = await fixture([success()])
    h.summary.worktree = {
      path: project,
      branch: 'work',
      state: 'missing',
      base: 'main',
      baseOid: 'a',
    }
    expect(await h.proof()).toBeNull()
    delete h.summary.worktree
    const file = path.join(project, 'large.bin')
    await writeFile(file, '')
    await truncate(file, 128 * 1024 * 1024)
    expect(await h.proof()).toBeNull()
    await rm(file)
    await symlink(tmpdir(), file, 'junction')
    expect(await h.proof()).toBeNull()
  })

  it('binds checks to the linked tree and invalidates them on untracked edits at the same HEAD', async () => {
    const root = path.join(project, 'linked')
    const common = path.join(project, '.git')
    const gitDir = path.join(common, 'worktrees', 'linked')
    await mkdir(gitDir, { recursive: true })
    await mkdir(path.join(common, 'refs', 'heads'), { recursive: true })
    await mkdir(root)
    const commit = Buffer.from('tree 4b825dc642cb6eb9a060e54bf8d69288fbee4904\n\nfixture\n')
    const object = Buffer.concat([Buffer.from(`commit ${commit.length}\0`), commit])
    const oid = createHash('sha1').update(object).digest('hex')
    const objects = path.join(common, 'objects', oid.slice(0, 2))
    await mkdir(objects, { recursive: true })
    await writeFile(path.join(objects, oid.slice(2)), deflateSync(object))
    await writeFile(path.join(common, 'HEAD'), 'ref: refs/heads/main\n')
    await writeFile(path.join(common, 'refs', 'heads', 'main'), oid + '\n')
    await writeFile(path.join(common, 'refs', 'heads', 'work'), oid + '\n')
    await writeFile(path.join(gitDir, 'HEAD'), 'ref: refs/heads/work\n')
    await writeFile(path.join(gitDir, 'commondir'), '../..\n')
    await writeFile(path.join(gitDir, 'gitdir'), path.join(root, '.git') + '\n')
    await writeFile(path.join(root, '.git'), 'gitdir: ' + gitDir + '\n')
    const target = path.join(root, 'pair.ts')
    await prepareTests(root)
    await writeFile(target, 'one')
    const h = await fixture([success(root)])
    h.summary.worktree = { path: root, branch: 'work', state: 'ready', base: 'main', baseOid: oid }
    const first = await h.proof()
    expect(first?.version).toContain(oid)
    expect(first?.evidence).toHaveLength(1)
    await writeFile(path.join(project, 'pair.ts'), 'different project tree')
    expect(await h.proof()).toEqual(first)
    await writeFile(target, 'two')
    const next = await h.proof()
    expect(next?.version).toContain(oid)
    expect(next?.version).not.toEqual(first!.version)
    expect(next?.evidence).toEqual([])
    await wait(5)
    h.entries.push(
      { ...h.prompt, id: 'retest', at: Date.now() },
      { ...success(root), id: 'retested' },
      { kind: 'turn_end', id: 'end-2', stopReason: 'end_turn', durationMs: 1 },
    )
    h.summary.lastTurn!.endedAt = Date.now()
    expect((await h.proof())?.evidence).toMatchObject([{ entryId: 'retested' }])
    h.summary.worktree.branch = 'other'
    expect(await h.proof()).toBeNull()
  })
})
