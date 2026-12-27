import { describe, expect, it, vi } from 'vitest'
import type { AgentStatus } from '@shared/agent-host'
import type { RoutineRun, RoutineView } from '@shared/routines'
import {
  CREATE_ROUTINE,
  DELETE_ROUTINE,
  RUN_ROUTINE,
  RoutineTools,
  UPDATE_ROUTINE,
  type RoutineAnswer,
  type RoutineAsk,
} from './tools'

function makeAgent(id: 'claude-code' | 'codex'): AgentStatus {
  return {
    id,
    name: id === 'claude-code' ? 'Claude Code' : 'Codex',
    installed: true,
    registered: true,
    disabled: false,
    state: 'ready',
    capabilities: { mcpHttp: true },
  } as unknown as AgentStatus
}

function makeRoutine(overrides: Partial<RoutineView> = {}): RoutineView {
  return {
    id: 'r-0123456789ab',
    name: 'Daily Check',
    prompt: 'Check status',
    agentId: 'claude-code',
    projectPath: '/repo/app',
    options: [],
    trigger: {
      kind: 'schedule',
      schedule: { kind: 'every', minutes: 60, from: 1_700_000_000_000 },
    },
    scope: { level: 'read', web: false },
    timeLimitMinutes: 60,
    keptRunSessions: 100,
    enabled: true,
    createdAt: 1_700_000_000_000,
    updatedAt: 1_700_000_000_000,
    checkedThrough: 1_700_000_000_000,
    state: 'on',
    pause: null,
    unseen: { failed: 0, ended: 0 },
    runs: 0,
    nextRunAt: 1_700_003_600_000,
    activeRun: null,
    lastRun: null,
    sessions: 2,
    ...overrides,
  }
}

describe('RoutineTools directApply vs Strict permissions', () => {
  it('applies create, update, and run directly with receipt when directApply is true, while delete_routine always asks', async () => {
    let routine = makeRoutine()
    let direct = true
    const asks: RoutineAsk[] = []
    const receipts: Array<{ action: string; kind: string }> = []
    let resolveAsk: ((answer: RoutineAnswer) => void) | null = null

    const createSpy = vi.fn(async () => routine)
    const updateSpy = vi.fn(async (_id: string, changes: { name?: string }) => {
      routine = { ...routine, ...(changes.name ? { name: changes.name } : {}) }
      return routine
    })
    const deleteSpy = vi.fn(async () => undefined)
    const runSpy = vi.fn(async () => ({ id: 'run-1', status: 'running' }) as RoutineRun)

    const tools = new RoutineTools({
      list: async () => ({ routines: [routine], problem: null }),
      create: createSpy,
      update: updateSpy,
      delete: deleteSpy,
      runNow: runSpy,
      agents: () => [makeAgent('claude-code'), makeAgent('codex')],
      agentOptions: () => null,
      optionsStale: async () => false,
      readOptions: async () => {},
      sessionAgent: () => 'claude-code',
      sessionProject: () => '/repo/app',
      project: async (p) => p,
      directApply: () => direct,
      recordApplied: (_sid, ask, outcome) => {
        receipts.push({ action: ask.action, kind: outcome.kind })
        return `receipt-${receipts.length}`
      },
      ask: (_sid, ask) => {
        asks.push(ask)
        return {
          entryId: `card-${asks.length}`,
          answer: new Promise<RoutineAnswer>((resolve) => {
            resolveAsk = resolve
          }),
        }
      },
      settle: () => {},
      now: () => 1_700_000_000_000,
    })

    const caller = { sessionId: 'sess-1', project: '/repo/app' }

    // 1. create, update, and run apply directly without asking.
    const created = await tools.call(caller, CREATE_ROUTINE, {
      name: 'Daily Check',
      prompt: 'Check status',
      schedule: { kind: 'every', minutes: 60 },
    })
    expect(created.isError).toBeUndefined()
    expect(createSpy).toHaveBeenCalledTimes(1)

    const updated = await tools.call(caller, UPDATE_ROUTINE, {
      routine: 'r-0123456789ab',
      name: 'Morning Check',
    })
    expect(updated.isError).toBeUndefined()
    expect(updateSpy).toHaveBeenCalledTimes(1)

    const ran = await tools.call(caller, RUN_ROUTINE, { routine: 'r-0123456789ab' })
    expect(ran.isError).toBeUndefined()
    expect(runSpy).toHaveBeenCalledTimes(1)
    expect(asks).toHaveLength(0)
    expect(receipts).toEqual([
      { action: 'create', kind: 'done' },
      { action: 'update', kind: 'done' },
      { action: 'run', kind: 'done' },
    ])

    // 2. delete_routine ALWAYS opens a confirmation card even when directApply is true.
    const pendingDelete = tools.call(caller, DELETE_ROUTINE, { routine: 'r-0123456789ab' })
    await new Promise((r) => setTimeout(r, 10))
    expect(asks).toHaveLength(1)
    expect(asks[0]!.action).toBe('delete')
    expect(deleteSpy).not.toHaveBeenCalled()
    resolveAsk!({ decision: 'decline' })
    await pendingDelete

    // 3. Turning Strict permissions on restores confirmation cards for create_routine.
    direct = false
    const pendingCreate = tools.call(caller, CREATE_ROUTINE, {
      name: 'Strict Check',
      enabled: false,
      prompt: 'Check status',
      schedule: { kind: 'every', minutes: 60 },
    })
    await new Promise((r) => setTimeout(r, 10))
    expect(asks).toHaveLength(2)
    expect(asks[1]!.action).toBe('create')
    expect(asks[1]!.routine.enabled).toBe(false)
    resolveAsk!({ decision: 'decline' })
    await pendingCreate
  })
})

describe('personal Bot follow-up authorization', () => {
  it('requires its own confirmed card and rejects a changed owner turn before writing', async () => {
    const ask = Promise.withResolvers<RoutineAsk>()
    const answer = Promise.withResolvers<RoutineAnswer>()
    const create = vi.fn(async () => makeRoutine())
    const source = { botId: 'bot-1', messageId: 'msg-1' }
    const bindFollowUp = vi.fn(async () => ({
      ...source,
      botName: 'Home',
      itemId: 'item-1',
      itemTitle: 'Review',
      projectPath: '/repo/app',
      baseline: 'a'.repeat(64),
    }))
    const tools = new RoutineTools({
      list: async () => ({ routines: [], problem: null }),
      create,
      update: async () => makeRoutine(),
      delete: async () => {},
      runNow: async () => ({}) as RoutineRun,
      agents: () => [makeAgent('codex')],
      agentOptions: () => null,
      readOptions: async () => {},
      sessionAgent: () => 'codex',
      sessionProject: () => '/repo/app',
      project: async (p) => p,
      directApply: () => true,
      bindFollowUp,
      ask: (_sid, fields) => {
        ask.resolve(fields)
        return { entryId: 'card-1', answer: answer.promise }
      },
      settle: () => {},
      now: () => 1_700_000_000_000,
    })
    const call = tools.call({ sessionId: 'chat-1', project: '/repo/app' }, CREATE_ROUTINE, {
      prompt: 'Read the release manifest.',
      project: '/repo/app',
      schedule: { kind: 'once', at: '2099-01-01T09:00', timeZone: 'UTC' },
      followUp: {
        kind: 'check-in',
        itemId: 'item-1',
        ownerQuote: 'Check the manifest again at 9.',
      },
    })
    const card = await Promise.race([ask.promise, call])
    expect(card).toMatchObject({
      action: 'create',
      routine: {
        followUp: { kind: 'check-in', messageId: 'msg-1', itemId: 'item-1' },
        scope: { level: 'read', web: false },
        reportMode: 'changes',
      },
    })
    expect(create).not.toHaveBeenCalled()
    source.messageId = 'msg-2'
    answer.resolve({ decision: 'confirm' })
    expect((await call).isError).toBe(true)
    expect(create).not.toHaveBeenCalled()
  })
})

describe('Routine confirmation at the calling session boundary', () => {
  function setup(rank: 1 | 2 | 3 | 4 | null, overrides: Partial<RoutineView> = {}) {
    const current = makeRoutine(overrides)
    const asks: RoutineAsk[] = []
    const create = vi.fn(async () => current)
    const update = vi.fn(async () => current)
    const runNow = vi.fn(async () => ({ id: 'run-1', status: 'running' }) as RoutineRun)
    const tools = new RoutineTools({
      list: async () => ({ routines: [current], problem: null }),
      create,
      update,
      runNow,
      delete: async () => {},
      agents: () => [makeAgent('claude-code')],
      agentOptions: () => null,
      readOptions: async () => {},
      sessionAgent: () => 'claude-code',
      sessionProject: () => '/repo/app',
      project: async (p) => p,
      directApply: () => true,
      sessionRank: () => rank,
      ask: (_id, fields) => {
        asks.push(fields)
        return { entryId: 'card', answer: Promise.resolve({ decision: 'decline' as const }) }
      },
      settle: () => {},
      now: () => 1_700_000_000_000,
    })
    const caller = { sessionId: 'chat', project: '/repo/app' }
    return { asks, create, update, runNow, tools, caller, routine: current.id }
  }

  it.each([
    [null, { scope: 'edit' }],
    [1, { permissionMode: 'accept-edits' }],
    [2, { scope: 'commands' }],
    [3, { permissionMode: 'full-access' }],
    [3, { web: true }],
    [3, { allowSubsessions: true }],
    [3, { project: '/repo/other' }],
  ] as const)('asks before creating beyond rank %s with %j', async (rank, settings) => {
    const h = setup(rank)
    await h.tools.call(h.caller, CREATE_ROUTINE, {
      prompt: 'Check',
      schedule: { kind: 'every', minutes: 60 },
      ...settings,
    })
    expect(h.asks.map((c) => c.action)).toEqual(['create'])
    expect(h.create).not.toHaveBeenCalled()
  })

  it('checks the old and new privileges and the target of a run', async () => {
    const h = setup(2, { permissionMode: 'full-access' })
    await h.tools.call(h.caller, UPDATE_ROUTINE, { routine: h.routine, permissionMode: 'ask' })
    await h.tools.call(h.caller, RUN_ROUTINE, { routine: h.routine })
    expect(h.asks.map((c) => c.action)).toEqual(['update', 'run'])
    expect(h.update).not.toHaveBeenCalled()
    expect(h.runNow).not.toHaveBeenCalled()
    const next = setup(1)
    await next.tools.call(next.caller, UPDATE_ROUTINE, { routine: next.routine, scope: 'commands' })
    expect(next.asks).toHaveLength(1)
    expect(next.update).not.toHaveBeenCalled()
  })

  it.each([{ readRoots: ['/outside'] }, { botId: 'bot-2' }])(
    'asks before running with %j',
    async (settings) => {
      const h = setup(3, settings)
      await h.tools.call(h.caller, RUN_ROUTINE, { routine: h.routine })
      expect(h.asks.map((c) => c.action)).toEqual(['run'])
      expect(h.runNow).not.toHaveBeenCalled()
    },
  )

  it('keeps direct changes within the current project and permission level', async () => {
    const h = setup(2)
    await h.tools.call(h.caller, UPDATE_ROUTINE, { routine: h.routine, scope: 'edit' })
    expect(h.asks).toHaveLength(0)
    expect(h.update).toHaveBeenCalledTimes(1)
  })
})
