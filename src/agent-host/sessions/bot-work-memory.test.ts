import { mkdir, mkdtemp, rm } from 'node:fs/promises'
import { tmpdir } from 'node:os'
import path from 'node:path'
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import type { BotRequestSourceKind } from '@shared/bots'
import type { StopReason } from '@shared/thread'
import type { AgentManager } from '../agents'
import type { SessionOptions } from '../connection'
import { Diagnostics } from '../diagnostics'
import { indexText } from '../memory/index-text'
import type { Projects } from '../projects'
import type { ScratchFolders } from '../scratch'
import { SessionManager, type SessionEvents, type SessionMemoryDeps } from '../sessions'
import { returnedFile, sessionsFile } from '../storage'

describe('SessionManager bot_work memory prompt assembly (#4951)', () => {
  let tmpDir: string
  let registeredProject: string
  let extraFolder: string
  let scratchDir: string
  let botFolder: string
  const managers: SessionManager[] = []

  beforeEach(async () => {
    tmpDir = await mkdtemp(path.join(tmpdir(), 'tutti-bot-work-memory-'))
    registeredProject = path.join(tmpDir, 'project-alpha')
    extraFolder = path.join(tmpDir, 'extra-notes')
    scratchDir = path.join(tmpDir, 'scratch-job')
    botFolder = path.join(tmpDir, 'bot-workspace')
    await Promise.all([
      mkdir(registeredProject, { recursive: true }),
      mkdir(extraFolder, { recursive: true }),
      mkdir(scratchDir, { recursive: true }),
      mkdir(botFolder, { recursive: true }),
    ])
  })

  afterEach(async () => {
    for (const m of managers.splice(0)) {
      m.shutdown()
      await m.flush()
    }
    await rm(tmpDir, { recursive: true, force: true })
  })

  function createHarness(options: { ownInstructions?: boolean; personal?: boolean } = {}) {
    const ownInstructions = options.ownInstructions ?? true
    const registered = new Map<string, { path: string; name: string }>([
      [registeredProject, { path: registeredProject, name: 'project-alpha' }],
    ])
    const attachCalls: SessionOptions[] = []
    const promptCalls: string[] = []
    let nextAcp = 1

    const connection = {
      isClosed: false,
      ownInstructions,
      systemPromptAppend: ownInstructions,
      closed: new Promise<void>(() => {}),
      register: () => {},
      unregister: () => {},
      newSession: vi.fn(async (_cwd: string, sessionOptions: SessionOptions) => {
        attachCalls.push(sessionOptions)
        return { sessionId: `acp-bot-mem-${nextAcp++}`, config: [], commands: [] }
      }),
      loadSession: vi.fn(async () => ({ config: [], commands: [] })),
      prompt: vi.fn(async (_sid: string, content: Array<{ type: string; text?: string }>) => {
        promptCalls.push(
          content
            .filter((part) => part.type === 'text' && typeof part.text === 'string')
            .map((part) => part.text)
            .join('\n'),
        )
        return { stopReason: 'end_turn' as StopReason, tokens: null, models: [] }
      }),
      cancel: async () => {},
      closeSession: async () => {},
    }
    const runtime = {
      agentId: 'claude-code' as const,
      kettu: true,
      init: {
        capabilities: {
          loadSession: true,
          closeSession: true,
          mcpHttp: true,
          prompt: { image: false, audio: false, embeddedContext: false },
        },
      },
      connection,
    }
    const memory: SessionMemoryDeps = {
      enabled: true,
      index: async (project, tools, botMemory) =>
        indexText({
          project: project ? { name: path.basename(project), entries: [] } : null,
          global: [],
          tools,
          botMemory,
        }),
      botIndex: async () => '- [prefer-concise] Keep updates concise',
      save: async () => {
        throw new Error('unexpected save')
      },
      remove: async () => {
        throw new Error('unexpected remove')
      },
      undo: async () => 'gone',
    }

    const sessions = new SessionManager({
      platform: 'darwin',
      agents: {
        has: () => true,
        assertEnabled: () => {},
        runningConfig: () => null,
        sessionsChanged: () => {},
        restoreConfig: (_agentId: string, config: unknown[]) => config,
        status: () => ({ capabilities: runtime.init.capabilities, limits: [] }),
        whileOpening: (_agentId: string, start: Promise<unknown>) => start,
        runtime: () => runtime,
        ensureReady: async () => runtime,
        name: () => 'Claude Code',
        signedIn: () => {},
        authRequired: () => {},
        hasContext: () => false,
        refreshLimits: async () => {},
      } as unknown as AgentManager,
      projects: {
        list: () => [...registered.values()],
        find: (value: string) => registered.get(value),
        resolveDirectory: async (folder: string) => folder,
        add: async (folder: string) => {
          const item = { path: folder, name: path.basename(folder) }
          registered.set(folder, item)
          return item
        },
      } as unknown as Projects,
      scratch: {
        contains: (folder: string) => folder === scratchDir,
        create: async () => scratchDir,
      } as unknown as ScratchFolders,
      memory,
      botContextScope: () => (options.personal ? 'personal-owner-scope' : null),
      botTurnContext: async () => null,
      mcp: {
        servers: () => [{ type: 'http', name: 'kettu', url: 'http://127.0.0.1:1/mcp' }],
        library: () => [],
        detached: () => {},
        turnEnded: () => {},
        guide: () => 'Tutti guide.',
      } as never,
      file: sessionsFile(tmpDir, () => {}),
      returned: returnedFile(tmpDir, () => {}),
      portOpen: () => false,
      threads: null,
      reportsDir: path.join(tmpDir, 'reports'),
      diagnostics: new Diagnostics(),
      git: () => null,
      events: new Proxy({} as SessionEvents, { get: () => () => {} }),
      settings: () => ({ startModes: {} }) as never,
    })
    managers.push(sessions)
    return { sessions, attachCalls, promptCalls }
  }

  it('keeps project memory and withholds private Bot memory in delegated work', async () => {
    const { sessions, attachCalls } = createHarness()
    await sessions.load()

    await sessions.createBotWorkSession({
      projectPath: registeredProject,
      agentId: 'claude-code',
      model: null,
      prompt: 'Inspect project tests',
      title: 'Inspect tests',
      level: 'read',
      bot: {
        botId: 'bot-orch',
        role: 'work',
        homeHostId: null,
        botName: 'Orchestrator',
        botHandle: 'orch',
        sourceKind: 'main',
      },
    })

    expect(attachCalls).toHaveLength(1)
    const memoryText = attachCalls[0]!.memory?.text ?? ''
    expect(memoryText).not.toContain('<kettu-bot-memory bot="Orchestrator">')
    expect(memoryText).not.toContain('When this work is done, in the same last turn')
    expect(memoryText).toContain('Project memory (project-alpha):')
    expect(attachCalls[0]!.systemPromptAppend).not.toContain(
      'When this work is done, in the same last turn',
    )
  })

  it.each<BotRequestSourceKind>(['channel', 'routine', 'webhook', 'handoff'])(
    'withholds private Bot memory in registered-project work triggered by %s',
    async (sourceKind) => {
      const { sessions, attachCalls, promptCalls } = createHarness()
      await sessions.load()

      const { sessionId } = await sessions.createBotWorkSession({
        projectPath: registeredProject,
        agentId: 'claude-code',
        model: null,
        prompt: 'Handle external trigger',
        title: `External ${sourceKind}`,
        level: 'read',
        bot: {
          botId: 'bot-orch',
          role: 'work',
          homeHostId: null,
          botName: 'Orchestrator',
          botHandle: 'orch',
          sourceKind,
        },
      })

      expect(sessions.isExternalBotSession(sessionId)).toBe(sourceKind !== 'handoff')
      expect(attachCalls).toHaveLength(1)
      const memoryText = attachCalls[0]!.memory?.text ?? ''
      expect(memoryText).not.toContain('When this work is done, in the same last turn')
      expect(memoryText).toContain('Project memory (project-alpha):')
      await vi.waitFor(() => expect(promptCalls).toHaveLength(1))
      expect(promptCalls[0]).toContain('Handle external trigger')
      const delivered = [memoryText, attachCalls[0]!.systemPromptAppend, promptCalls[0]].join('\n')
      expect(delivered).not.toContain('When this work is done, in the same last turn')
      expect(delivered).not.toContain('<kettu-bot-memory')
      expect(delivered).not.toContain('Keep updates concise')
    },
  )

  it('withholds private Bot memory in project-less work', async () => {
    const { sessions, attachCalls } = createHarness()
    await sessions.load()

    await sessions.createBotWorkSession({
      projectPath: extraFolder,
      registerProject: false,
      agentId: 'claude-code',
      model: null,
      prompt: 'Summarize notes',
      title: 'Extra folder job',
      level: 'read',
      bot: {
        botId: 'bot-orch',
        role: 'work',
        homeHostId: null,
        botName: 'Orchestrator',
        botHandle: 'orch',
        sourceKind: 'main',
      },
    })

    await sessions.createBotWorkSession({
      projectPath: scratchDir,
      agentId: 'claude-code',
      model: null,
      prompt: 'Process webhook event',
      title: 'Scratch webhook job',
      level: 'read',
      bot: {
        botId: 'bot-orch',
        role: 'work',
        homeHostId: null,
        botName: 'Orchestrator',
        botHandle: 'orch',
        sourceKind: 'webhook',
      },
    })

    expect(attachCalls).toHaveLength(2)
    const extraMem = attachCalls[0]!.memory?.text ?? ''
    expect(extraMem).not.toContain('When this work is done, in the same last turn')
    expect(extraMem).toContain('This session has no project, so it has only global memory.')
    expect(extraMem).not.toContain('layer "project"')

    const scratchMem = attachCalls[1]!.memory?.text ?? ''
    expect(scratchMem).not.toContain('When this work is done, in the same last turn')
    expect(scratchMem).toContain('This session has no project, so it has only global memory.')
    expect(scratchMem).not.toContain('layer "project"')
  })

  it('withholds private Bot memory in remote work', async () => {
    const { sessions, attachCalls } = createHarness()
    await sessions.load()

    await sessions.create({
      agentId: 'claude-code',
      projectPath: registeredProject,
      prompt: [{ type: 'text', text: 'Remote project task' }],
      bot: {
        botId: 'bot-remote',
        role: 'work',
        homeHostId: 'host-home',
        botName: 'RemoteBot',
        botHandle: 'remote',
        sourceKind: 'channel',
      },
    })

    await sessions.create({
      agentId: 'claude-code',
      projectPath: null,
      prompt: [{ type: 'text', text: 'Remote scratch task' }],
      bot: {
        botId: 'bot-remote',
        role: 'work',
        homeHostId: 'host-home',
        botName: 'RemoteBot',
        botHandle: 'remote',
        sourceKind: 'main',
      },
    })

    expect(attachCalls).toHaveLength(2)
    expect(attachCalls[0]!.memory?.text).not.toContain(
      'When this work is done, in the same last turn',
    )
    expect(attachCalls[1]!.memory?.text).not.toContain(
      'When this work is done, in the same last turn',
    )
  })

  it('withholds private Bot memory in harnesses using a prompt prefix', async () => {
    const { sessions, promptCalls } = createHarness({ ownInstructions: false })
    await sessions.load()

    await sessions.createBotWorkSession({
      projectPath: registeredProject,
      agentId: 'claude-code',
      model: null,
      prompt: 'Check build scripts',
      title: 'Ahead text check',
      level: 'read',
      bot: {
        botId: 'bot-orch',
        role: 'work',
        homeHostId: null,
        botName: 'Orchestrator',
        botHandle: 'orch',
        sourceKind: 'main',
      },
    })

    await vi.waitFor(() => expect(promptCalls).toHaveLength(1))
    expect(promptCalls[0]).not.toContain('<kettu-bot-memory bot="Orchestrator">')
    expect(promptCalls[0]).not.toContain('When this work is done, in the same last turn')
  })

  it('sends private Bot memory on the authorized owner turn without freezing it', async () => {
    const { sessions, attachCalls, promptCalls } = createHarness({ personal: true })
    await sessions.load()

    const { sessionId } = await sessions.createBotMainSession({
      workspaceDir: botFolder,
      workspaceScoped: false,
      title: 'Orchestrator',
      bot: {
        id: 'bot-orch',
        name: 'Orchestrator',
        handle: 'orch',
        description: '',
        avatar: { kind: 'preset', preset: 'fox', palette: 'fox' },
        agentId: 'claude-code',
        model: null,
        effort: null,
        grants: [],
        limits: {
          maxConcurrent: 3,
          maxDaily: 50,
          timeLimitMinutes: 60,
          maxUnattendedRounds: 10,
        },
        paused: false,
        mainSessionId: null,
        createdAt: 1,
        updatedAt: 1,
      },
    })

    expect(attachCalls).toHaveLength(1)
    const memoryText = attachCalls[0]!.memory?.text ?? ''
    expect(memoryText).not.toContain('<kettu-bot-memory')
    expect(memoryText).not.toContain('When this work is done, in the same last turn')
    expect(attachCalls[0]!.systemPromptAppend).not.toContain('Keep updates concise')

    await sessions.prompt(sessionId, [{ type: 'text', text: 'Owner asks a question' }], 'test')
    await vi.waitFor(() => expect(promptCalls).toHaveLength(1))
    expect(promptCalls[0]).toContain('Keep updates concise')
    expect(promptCalls[0]).toContain('Owner asks a question')
  })
})
