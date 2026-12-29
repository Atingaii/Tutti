// Unit tests for BotManager sibling conversation splitting (`open_bot_chat`),
// anti-loop / anti-spam guardrails, brief seeding, work routing isolation, and
// SessionManager.isUserBotMainTurn gating.

import { createHash } from 'node:crypto'
import { mkdir, mkdtemp, readFile, realpath, rm, utimes, writeFile } from 'node:fs/promises'
import os from 'node:os'
import path from 'node:path'
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import type { AgentOptions, AgentStatus } from '@shared/agent-host'
import { encodeProviderModelChoice } from '@shared/agent-providers'
import type { AgentId } from '@shared/agents'
import { botChatOfSession, botChats, botRequestChatSession } from '@shared/bots'
import { botChannelKey } from '@shared/plugin-bot-channels'
import type { Routine, RoutineRun } from '@shared/routines'
import { DEFAULT_SETTINGS, type HostSettings } from '@shared/settings'
import type { FromChannel, FromSession, UserContent } from '@shared/thread'
import type { InstalledBotChannel } from '../plugins/service'
import { SessionManager } from '../sessions'
import { estimatedTokens } from './context-budget'
import { BotManager, type BotManagerDeps, type BotSessionBridge } from './manager'
import { BotStorage } from './storage'

const TG_PLUGIN = 'p111111111111'
const TG_KEY = botChannelKey(TG_PLUGIN, 'telegram')

const telegramChannel: InstalledBotChannel = {
  channelKey: TG_KEY,
  pluginId: TG_PLUGIN,
  pluginName: 'telegram-bot',
  pluginTitle: 'Telegram',
  pluginIcon: null,
  channel: {
    id: 'telegram',
    title: { en: 'Telegram' },
    shortLabel: 'TG',
    capabilities: { direct: true, group: true, pairing: true },
    connection: {
      fields: [{ key: 'botToken', type: 'secret', title: 'Bot token', required: true }],
      ownerIdentity: 'platform',
    },
  },
  permissions: ['bots.bridge'],
  missingRequiredSettings: [],
}

function makeHostSettings(): HostSettings {
  return {
    locale: 'en',
    initialSetupDone: true,
    agents: {},
    addedAgents: [],
    disabledAgents: [],
    proxy: { mode: 'environment' },
    git: { ...DEFAULT_SETTINGS.git },
    mcp: { kettu: { off: [] } },
    marketplace: { mcp: [], skills: [] },
    startModes: {},
    idleSessions: DEFAULT_SETTINGS.idleSessions,
    workflow: DEFAULT_SETTINGS.workflow,
    startedSessions: DEFAULT_SETTINGS.startedSessions,
    bots: { maxConcurrent: 6, allowAgentHandoff: true },
    usage: { fromComputer: false },
    sessionTitles: true,
    promptSuggestions: true,
    continueAfterLimit: true,
    agentPasswords: false,
    lightModel: { mode: 'small' },
    defaultAgent: 'claude-code',
    computerUse: DEFAULT_SETTINGS.computerUse,
    downloadService: false,
  }
}

interface FakeSession {
  botId: string
  nonEmpty: boolean
  archived: boolean
  title: string
  createdAt: number
}

function createHarness(tmpDir: string) {
  let seq = 0
  const sessions = new Map<string, FakeSession>()
  const createdMain: Array<{
    sessionId: string
    botId: string
    workspaceDir: string
    title: string
    level: string | undefined
    inheritAgentMode: boolean | undefined
    autoTitle: boolean | undefined
    outside: boolean | undefined
  }> = []
  const sentMessages: Array<{
    sessionId: string
    text: string
    options?: { kettu?: true; from?: FromSession; channel?: FromChannel }
  }> = []
  const notices: Array<{
    sessionId: string
    severity: 'info' | 'warning' | 'error'
    title: string
    description?: string
  }> = []
  const workReports: Array<{ sessionId: string; text: string; from: FromSession }> = []
  const dispatchCards: Array<{ sessionId: string; requestId: string; status: string }> = []
  let failNextCreateMain = false

  const bridge: BotSessionBridge = {
    createMainSession: vi.fn(
      async ({ bot, workspaceDir, title, level, inheritAgentMode, autoTitle, outside }) => {
        if (failNextCreateMain) {
          failNextCreateMain = false
          throw new Error('simulated createMainSession failure')
        }
        const sessionId = `main-${++seq}`
        sessions.set(sessionId, {
          botId: bot.id,
          nonEmpty: false,
          archived: false,
          title,
          createdAt: seq,
        })
        createdMain.push({
          sessionId,
          botId: bot.id,
          workspaceDir,
          title,
          level,
          inheritAgentMode,
          autoTitle,
          outside,
        })
        return { sessionId }
      },
    ),
    createWorkSession: vi.fn(async () => ({ sessionId: `work-${++seq}`, branch: null })),
    sendMessage: vi.fn(async (sessionId, content, options) => {
      const text = content.map((c: UserContent) => (c.type === 'text' ? c.text : '')).join('\n')
      sentMessages.push({ sessionId, text, options })
      const session = sessions.get(sessionId)
      if (session) session.nonEmpty = true
    }),
    deliverReport: vi.fn(async (sessionId, text, from) => {
      workReports.push({ sessionId, text, from })
      return true
    }),
    addNotice: vi.fn((sessionId, notice) => {
      notices.push({
        sessionId,
        severity: notice.severity,
        title: notice.title,
        description: notice.description,
      })
    }),
    readLatestReply: vi.fn(async () => 'Completed work cleanly.'),
    archiveSession: vi.fn(async (sessionId) => {
      const session = sessions.get(sessionId)
      if (session) session.archived = true
    }),
    deleteSession: vi.fn(async (sessionId) => {
      sessions.delete(sessionId)
    }),
    renameSession: vi.fn((sessionId, title) => {
      const session = sessions.get(sessionId)
      if (session) session.title = title ?? ''
    }),
    countBotWorkSessions: () => 0,
    isBotMainNonEmpty: (sessionId) => sessions.get(sessionId)?.nonEmpty ?? false,
    hasActiveMainSession: (sessionId, botId) => {
      const session = sessions.get(sessionId)
      return session !== undefined && session.botId === botId && !session.archived
    },
    botMainSessions: (botId) =>
      [...sessions.entries()]
        .filter(([, session]) => session.botId === botId)
        .map(([id, session]) => ({
          id,
          title: session.title,
          archivedAt: session.archived ? 1 : null,
          createdAt: session.createdAt,
          updatedAt: session.createdAt,
          nonEmpty: session.nonEmpty,
        })),
    chatSessionState: (sessionId, botId) => {
      const session = sessions.get(sessionId)
      if (!session || session.botId !== botId) return 'missing'
      return session.archived ? 'archived' : 'active'
    },
    sessionTitle: (sessionId) => sessions.get(sessionId)?.title ?? null,
    isSessionRunning: () => false,
    upsertReceiptJob: vi.fn((sessionId, _botId, entry) => {
      dispatchCards.push({ sessionId, requestId: entry.requestId, status: entry.status })
    }),
    addHandoffEntry: () => null,
    updateHandoffEntry: () => {},
  }

  const managers: BotManager[] = []

  function makeManager(extraDeps?: Partial<BotManagerDeps>): BotManager {
    const manager = new BotManager({
      userDataPath: tmpDir,
      platform: 'darwin',
      homeDir: tmpDir,
      hostName: () => 'Test Mac',
      settings: () => makeHostSettings(),
      projects: () => [{ path: '/Users/dev/app', name: 'app', missing: false, lastOpenedAt: 1 }],
      agents: () => [],
      sessions: bridge,
      emit: () => {},
      log: () => {},
      reportDebounceMs: 5,
      channelPlugins: {
        installedChannels: () => [telegramChannel],
        deliver: async () => {},
        hook: async () => [{ ok: true, identity: { id: '111', label: 'Bot B' } }],
      },
      ...extraDeps,
    })
    managers.push(manager)
    return manager
  }

  return {
    bridge,
    sessions,
    createdMain,
    sentMessages,
    notices,
    workReports,
    dispatchCards,
    setFailNextCreateMain: (v: boolean) => {
      failNextCreateMain = v
    },
    makeManager,
    disposeAll: async () => {
      for (const manager of managers.splice(0)) await manager.dispose()
    },
  }
}

describe('BotManager openSiblingChat (open_bot_chat)', () => {
  let tmpDir: string
  let h: ReturnType<typeof createHarness>

  beforeEach(async () => {
    tmpDir = await mkdtemp(path.join(os.tmpdir(), 'kettu-bot-open-sibling-'))
    h = createHarness(tmpDir)
  })

  afterEach(async () => {
    await h.disposeAll()
    await rm(tmpDir, { recursive: true, force: true })
  })

  it('creates a sibling bot_main chat with start_turn: false reusing + path, seeding notice and context preamble across reloads', async () => {
    const manager = h.makeManager()
    const bot = await manager.create({
      name: 'Ops Bot',
      handle: 'ops',
      agentId: 'claude-code',
      roleMarkdown: '# Ops Bot\nKeep deploys healthy.',
      grants: [
        {
          kind: 'project',
          hostId: null,
          path: '/Users/dev/app',
          name: 'app',
          level: 'commands',
        },
      ],
    })
    const { sessionId: mainSessionId } = await manager.sendMain({
      botId: bot.id,
      text: 'Let us split release prep into its own thread.',
    })
    const sentBefore = h.sentMessages.length

    expect(manager.canOpenSiblingChat(mainSessionId)).toBe(true)

    const result = await manager.openSiblingChat({
      callerSessionId: mainSessionId,
      title: 'Release prep v2.1',
      brief: 'Track v2.1 rollout checklist and canary metrics.',
      startTurn: false,
    })

    expect(result).toMatchObject({
      botId: bot.id,
      title: 'Release prep v2.1',
      started: false,
    })
    expect(result.sessionId).not.toBe(mainSessionId)
    // No agent turn was burned when startTurn is false.
    expect(h.sentMessages.length).toBe(sentBefore)

    // Exact `+` path metadata: manual title (no autoTitle overwrite), same workspace, personal chat level, not outside.
    const createdMeta = h.createdMain.find((item) => item.sessionId === result.sessionId)
    const mainMeta = h.createdMain.find((item) => item.sessionId === mainSessionId)
    expect(createdMeta).toBeDefined()
    expect(createdMeta?.workspaceDir).toBe(mainMeta?.workspaceDir)
    expect(createdMeta?.title).toBe('Release prep v2.1')
    expect(createdMeta?.autoTitle).toBeUndefined()
    expect(createdMeta?.outside).toBeUndefined()
    expect(createdMeta?.level).toBe(mainMeta?.level)
    expect(createdMeta?.inheritAgentMode).toBe(mainMeta?.inheritAgentMode)

    const updatedBot = await manager.get(bot.id)
    const siblingChat = botChatOfSession(updatedBot, result.sessionId)
    expect(siblingChat).toMatchObject({
      id: result.chatId,
      kind: 'user',
      title: 'Release prep v2.1',
      titleManuallySet: true,
      archived: false,
    })

    // Visible handoff notice seeded in the new sibling chat without waking the agent.
    expect(h.notices).toContainEqual(
      expect.objectContaining({
        sessionId: result.sessionId,
        severity: 'info',
        description: 'Track v2.1 rollout checklist and canary metrics.',
      }),
    )

    // Preamble includes the Bot's shared ROLE.md AND the seeded handoff brief.
    const preamble = await manager.mainContextPreamble(bot.id, result.sessionId)
    expect(preamble).toContain('Keep deploys healthy.')
    expect(preamble).toContain('Handoff brief from sibling chat')
    expect(preamble).toContain('Track v2.1 rollout checklist and canary metrics.')

    // Persists across BotManager reload.
    await manager.dispose()
    const reloaded = h.makeManager()
    const reloadedPreamble = await reloaded.mainContextPreamble(bot.id, result.sessionId)
    expect(reloadedPreamble).toContain('Track v2.1 rollout checklist and canary metrics.')
  })

  it('starts the first turn when start_turn: true and blocks recursive open_bot_chat until that opening turn ends', async () => {
    const manager = h.makeManager()
    const bot = await manager.create({
      name: 'Dev Bot',
      handle: 'dev',
      agentId: 'claude-code',
      roleMarkdown: '# Dev Bot',
    })
    const { sessionId: mainSessionId } = await manager.sendMain({
      botId: bot.id,
      text: 'Split CI debugging into a sibling chat and start immediately.',
    })

    const result = await manager.openSiblingChat({
      callerSessionId: mainSessionId,
      title: 'CI failure triage',
      brief: 'Inspect the failing macOS test logs and summarize the root cause.',
      startTurn: true,
    })

    expect(result.started).toBe(true)
    const openingSend = h.sentMessages.find((item) => item.sessionId === result.sessionId)
    expect(openingSend).toBeDefined()
    expect(openingSend?.text).toBe(
      'Inspect the failing macOS test logs and summarize the root cause.',
    )
    // Sent with `from` and `report: false` so SessionManager marks userTurn=false and never reports back.
    expect(openingSend?.options?.from).toMatchObject({
      sessionId: mainSessionId,
      report: false,
    })

    // Anti-recursion: during its auto-started opening turn, the sibling chat CANNOT call open_bot_chat again.
    expect(manager.isSiblingOpeningTurn(result.sessionId)).toBe(true)
    expect(manager.canOpenSiblingChat(result.sessionId)).toBe(false)
    await expect(
      manager.openSiblingChat({
        callerSessionId: result.sessionId,
        title: 'Recursive loop',
        brief: 'Must be blocked',
      }),
    ).rejects.toThrow(/only allowed during a user-initiated turn/i)

    // Once the auto-started opening turn finishes, the user's later turn in that sibling chat is allowed.
    await manager.onLocalSessionUpdate({
      sessionId: result.sessionId,
      status: 'ready',
      permissionCount: 0,
    })
    expect(manager.isSiblingOpeningTurn(result.sessionId)).toBe(false)
    expect(manager.canOpenSiblingChat(result.sessionId)).toBe(true)
  })

  it('routes future bot_work dispatched from the new sibling chat back to that sibling chat, never the original main chat', async () => {
    const manager = h.makeManager()
    const bot = await manager.create({
      name: 'Build Bot',
      handle: 'build',
      agentId: 'claude-code',
      grants: [
        {
          kind: 'project',
          hostId: null,
          path: '/Users/dev/app',
          name: 'app',
          level: 'commands',
        },
      ],
    })
    const { sessionId: mainSessionId } = await manager.sendMain({
      botId: bot.id,
      text: 'Open a sibling thread for release checks.',
    })
    const sibling = await manager.openSiblingChat({
      callerSessionId: mainSessionId,
      title: 'Release checks',
      brief: 'Run smoke checks for app.',
      startTurn: false,
    })

    const request = await manager.dispatch({
      botId: bot.id,
      targetHostId: null,
      title: 'Smoke test',
      prompt: 'Run smoke tests in app.',
      projectPath: '/Users/dev/app',
      source: { kind: 'main', sessionId: sibling.sessionId },
    })

    const storedBot = await manager.get(bot.id)
    expect(botRequestChatSession(storedBot, request)).toBe(sibling.sessionId)
    expect(request.source).toEqual({ kind: 'main', sessionId: sibling.sessionId })

    const sentBeforeReport = h.sentMessages.length
    // Complete the work session and wait for debounced report delivery.
    await manager.onLocalSessionUpdate({
      sessionId: request.sessionId!,
      status: 'running',
      permissionCount: 0,
    })
    await manager.onLocalSessionUpdate({
      sessionId: request.sessionId!,
      status: 'ready',
      permissionCount: 0,
    })
    await new Promise((resolve) => setTimeout(resolve, 40))

    const reportMessages = h.sentMessages.slice(sentBeforeReport)
    expect(
      reportMessages.some((m) => m.sessionId === sibling.sessionId && m.options?.kettu === true),
    ).toBe(true)
    expect(reportMessages.some((m) => m.sessionId === mainSessionId)).toBe(false)
  })

  it('rejects bot_work, non-Bot/routine, archived chat, handoff_to_bot turn, and external channel DM & group chats', async () => {
    const manager = h.makeManager()
    const botA = await manager.create({
      name: 'Bot A',
      handle: 'bota',
      agentId: 'claude-code',
      grants: [
        {
          kind: 'project',
          hostId: null,
          path: '/Users/dev/app',
          name: 'app',
          level: 'commands',
        },
      ],
    })
    const botB = await manager.create({
      name: 'Bot B',
      handle: 'botb',
      agentId: 'claude-code',
    })

    const { sessionId: mainA } = await manager.sendMain({ botId: botA.id, text: 'Hello' })
    const { sessionId: mainB } = await manager.sendMain({ botId: botB.id, text: 'Hello B' })

    // 1. Non-Bot / routine / unknown session
    expect(manager.canOpenSiblingChat('routine-session-1')).toBe(false)
    expect(manager.canOpenSiblingChat('user-session-1')).toBe(false)
    await expect(
      manager.openSiblingChat({
        callerSessionId: 'routine-session-1',
        title: 'Nope',
        brief: 'Not a Bot chat',
      }),
    ).rejects.toThrow(/only allowed during a user-initiated turn/i)

    // 2. bot_work session (both main-dispatched and webhook-triggered)
    const work = await manager.dispatch({
      botId: botA.id,
      targetHostId: null,
      title: 'Work task',
      prompt: 'Do work',
      projectPath: '/Users/dev/app',
      source: { kind: 'main', sessionId: mainA },
    })
    expect(manager.canOpenSiblingChat(work.sessionId!)).toBe(false)
    const webhookWork = await manager.dispatch({
      botId: botA.id,
      targetHostId: null,
      title: 'Webhook task',
      prompt: 'Handle CI webhook',
      projectPath: '/Users/dev/app',
      source: { kind: 'webhook' },
    })
    expect(manager.canOpenSiblingChat(webhookWork.sessionId!)).toBe(false)

    // 3a. Agent-initiated handoff_to_bot runs in an isolated handoff work session -> blocked.
    const peerHandoff = await manager.handoff({
      botId: botB.id,
      sessionId: mainA,
      text: 'Please handle this peer ticket.',
    })
    expect(peerHandoff.botSessionId).toBeTruthy()
    expect(manager.canOpenSiblingChat(peerHandoff.botSessionId!)).toBe(false)

    // 3b. Main-chat handoff turn on Bot B's main chat -> blocked while answering handoff.
    const mainHandoff = await manager.handoff({
      botId: botB.id,
      sessionId: mainA,
      text: 'Please handle this main-chat handoff.',
      byUser: true,
    })
    expect(mainHandoff.botSessionId).toBe(mainB)
    expect(manager.isHandoffMainTurn(mainB)).toBe(true)
    expect(manager.canOpenSiblingChat(mainB)).toBe(false)
    // Once the handoff turn finishes, normal user turns on mainB are eligible again.
    await manager.onLocalSessionUpdate({
      sessionId: mainB,
      status: 'ready',
      permissionCount: 0,
    })
    expect(manager.isHandoffMainTurn(mainB)).toBe(false)
    expect(manager.canOpenSiblingChat(mainB)).toBe(true)

    // 4. External channel DM & Group chats (both kind === 'channel' must be rejected!)
    await manager.connectChannel(botB.id, TG_KEY, { botToken: '111:aaa' })
    const conn = manager.channels
      .listChannels()
      .find((c) => c.channelKey === TG_KEY)!
      .connections!.find((c) => c.botId === botB.id)!
    const { code } = manager.channels.startPairing(TG_KEY, botB.id)
    await manager.channels.handlePluginInbound(TG_PLUGIN, {
      channel: 'telegram',
      connection: conn.id,
      dedupId: 'pair-1',
      chatId: 'dm-1',
      senderId: 'owner-1',
      senderLabel: 'Owner',
      isDirect: true,
      text: `/pair ${code}`,
    })
    await manager.channels.handlePluginInbound(TG_PLUGIN, {
      channel: 'telegram',
      connection: conn.id,
      dedupId: 'm-dm-1',
      chatId: 'dm-1',
      senderId: 'owner-1',
      senderLabel: 'Owner',
      isDirect: true,
      messageId: 'msg-dm-1',
      text: 'DM from Telegram',
    })
    await manager.channels.handlePluginInbound(TG_PLUGIN, {
      channel: 'telegram',
      connection: conn.id,
      dedupId: 'm-grp-1',
      chatId: 'grp-1',
      chatTitle: 'Team Group',
      senderId: 'owner-1',
      senderLabel: 'Owner',
      isDirect: false,
      mentioned: true,
      messageId: 'msg-grp-1',
      text: 'Group message from Telegram',
    })
    await manager.answerChannelGroup(botB.id, TG_KEY, 'grp-1', true)

    const chatsB = botChats(await manager.get(botB.id))
    const dmChat = chatsB.find((c) => c.kind === 'channel' && c.channel?.direct === true)
    const groupChat = chatsB.find((c) => c.kind === 'channel' && c.channel?.direct !== true)
    expect(dmChat?.sessionId).toBeTruthy()
    expect(groupChat?.sessionId).toBeTruthy()
    expect(manager.canOpenSiblingChat(dmChat!.sessionId!)).toBe(false)
    expect(manager.canOpenSiblingChat(groupChat!.sessionId!)).toBe(false)

    // 5. Archived sibling chat cannot open further sibling chats.
    const sibling = await manager.openSiblingChat({
      callerSessionId: mainA,
      title: 'Archive test',
      brief: 'Will be archived',
    })
    await manager.sendChat({ botId: botA.id, chatId: sibling.chatId, text: 'Make non-empty' })
    await manager.archiveChat(botA.id, sibling.chatId)
    expect(manager.canOpenSiblingChat(sibling.sessionId)).toBe(false)
  })

  it('rolls back the chat entry if createMainSession fails', async () => {
    const manager = h.makeManager()
    const bot = await manager.create({
      name: 'Rollback Bot',
      handle: 'rollback',
      agentId: 'claude-code',
    })
    const { sessionId: mainSessionId } = await manager.sendMain({ botId: bot.id, text: 'Hi' })
    const chatsBefore = botChats(await manager.get(bot.id)).length

    h.setFailNextCreateMain(true)
    await expect(
      manager.openSiblingChat({
        callerSessionId: mainSessionId,
        title: 'Should roll back',
        brief: 'Brief',
      }),
    ).rejects.toThrow(/simulated createMainSession failure/)

    expect(botChats(await manager.get(bot.id)).length).toBe(chatsBefore)
  })
})

describe('SessionManager.isUserBotMainTurn', () => {
  function check(liveEntry: {
    userTurn: boolean
    channelTurn: boolean
    origin: string
    sourceKind?: 'channel' | 'webhook'
  }): boolean {
    const fake = {
      live: new Map([
        [
          'sess-1',
          {
            userTurn: liveEntry.userTurn,
            channelTurn: liveEntry.channelTurn,
            record: {
              origin: liveEntry.origin,
              ...(liveEntry.sourceKind ? { bot: { sourceKind: liveEntry.sourceKind } } : {}),
            },
          },
        ],
      ]),
    }
    return SessionManager.prototype.isUserBotMainTurn.call(fake, 'sess-1')
  }

  it('allows only personal bot_main turns initiated directly by the user', () => {
    expect(check({ userTurn: true, channelTurn: false, origin: 'bot_main' })).toBe(true)

    // Blocked: external channel DM (channelTurn: true even when sourceKind is not 'channel')
    expect(check({ userTurn: true, channelTurn: true, origin: 'bot_main' })).toBe(false)
    // Blocked: external channel group (sourceKind: 'channel')
    expect(
      check({ userTurn: true, channelTurn: false, origin: 'bot_main', sourceKind: 'channel' }),
    ).toBe(false)
    // Blocked: auto-started / from / kettu / handoff / webhook turns (userTurn: false)
    expect(check({ userTurn: false, channelTurn: false, origin: 'bot_main' })).toBe(false)
    expect(
      check({ userTurn: false, channelTurn: false, origin: 'bot_main', sourceKind: 'webhook' }),
    ).toBe(false)
    // Blocked: non-bot_main origins (user, bot_work, routine, task, subagent)
    for (const origin of ['user', 'bot_work', 'routine', 'task', 'subagent']) {
      expect(check({ userTurn: true, channelTurn: false, origin })).toBe(false)
    }
  })
})

describe('BotManager.update agent switching model/effort preservation', () => {
  let tmpDir: string
  let h: ReturnType<typeof createHarness>

  function makeAgentStatus(id: AgentId, name: string): AgentStatus {
    return {
      id,
      name,
      harnessId: id.includes('~') ? id.slice(0, id.indexOf('~')) : id,
      installed: true,
      registered: true,
      disabled: false,
      capabilities: { mcpHttp: true },
    } as unknown as AgentStatus
  }

  function makeOptions(
    agentId: AgentId,
    models: string[],
    levels: Record<string, string[]>,
    noLevels?: string[],
  ): AgentOptions {
    const firstModel = models[0] ?? 'default'
    const firstLevels = levels[firstModel]
    return {
      agentId,
      config: [
        {
          id: 'model',
          name: 'Model',
          category: 'model',
          type: 'select',
          value: firstModel,
          choices: models.map((value) => ({ value, name: value })),
        },
        ...(firstLevels
          ? [
              {
                id: 'thought_level',
                name: 'Effort',
                category: 'thought_level' as const,
                type: 'select' as const,
                value: firstLevels[0]!,
                choices: firstLevels.map((value) => ({ value, name: value })),
              },
            ]
          : []),
      ],
      levels: Object.fromEntries(
        Object.entries(levels).map(([model, values]) => [
          model,
          {
            id: 'thought_level',
            name: 'Effort',
            category: 'thought_level' as const,
            type: 'select' as const,
            value: values[0]!,
            choices: values.map((value) => ({ value, name: value })),
          },
        ]),
      ),
      ...(noLevels ? { noLevels } : {}),
      remembered: {},
      observedAt: 1,
    }
  }

  beforeEach(async () => {
    tmpDir = await mkdtemp(path.join(os.tmpdir(), 'kettu-bot-switch-test-'))
    h = createHarness(tmpDir)
  })

  afterEach(async () => {
    await h.disposeAll()
    await rm(tmpDir, { recursive: true, force: true })
  })

  it('preserves compatible model and effort on same-harness account switch and clears on explicit null or cross-harness switch', async () => {
    const optionsByAgent = new Map<AgentId, AgentOptions>([
      [
        'antigravity~account-a',
        makeOptions('antigravity~account-a', ['gemini-4-neon', 'legacy-only'], {
          'gemini-4-neon': ['low', 'medium', 'high', 'xhigh'],
          'legacy-only': ['low', 'high'],
        }),
      ],
      [
        'antigravity~account-b',
        makeOptions(
          'antigravity~account-b',
          ['gemini-4-neon', 'flash-lite'],
          {
            'gemini-4-neon': ['low', 'medium', 'high', 'xhigh'],
          },
          ['flash-lite'],
        ),
      ],
      [
        'antigravity~account-c',
        makeOptions('antigravity~account-c', ['gemini-4-neon'], {
          'gemini-4-neon': ['low', 'medium', 'high'],
        }),
      ],
      [
        'codex',
        makeOptions('codex', ['gpt-5.4'], {
          'gpt-5.4': ['low', 'medium', 'high', 'xhigh'],
        }),
      ],
    ])
    const providerBindings = new Map<AgentId, string[]>([
      ['antigravity~account-a', ['proxy-1']],
      ['antigravity~account-b', ['proxy-1']],
      ['antigravity~account-c', []],
    ])
    const manager = h.makeManager({
      agents: () => [
        makeAgentStatus('antigravity', 'Antigravity'),
        makeAgentStatus('antigravity~account-a', 'Antigravity A'),
        makeAgentStatus('antigravity~account-b', 'Antigravity B'),
        makeAgentStatus('antigravity~account-c', 'Antigravity C'),
        makeAgentStatus('antigravity~uncached', 'Antigravity Uncached'),
        makeAgentStatus('codex', 'Codex'),
      ],
      agentOptions: (agentId) => optionsByAgent.get(agentId) ?? null,
      hasProviderBinding: (agentId, providerId) =>
        (providerBindings.get(agentId) ?? []).includes(providerId),
    })

    const bot = await manager.create({
      name: 'Quota Bot',
      handle: 'quota',
      agentId: 'antigravity~account-a',
      model: 'gemini-4-neon',
      effort: 'xhigh',
    })

    // 1. Same-harness switch with compatible model + effort preserves both.
    const switchedSame = await manager.update(bot.id, { agentId: 'antigravity~account-b' })
    expect(switchedSame.agentId).toBe('antigravity~account-b')
    expect(switchedSame.model).toBe('gemini-4-neon')
    expect(switchedSame.effort).toBe('xhigh')

    // 2. Same-harness switch to an account without cached options yet preserves both.
    const switchedUncached = await manager.update(bot.id, { agentId: 'antigravity~uncached' })
    expect(switchedUncached.agentId).toBe('antigravity~uncached')
    expect(switchedUncached.model).toBe('gemini-4-neon')
    expect(switchedUncached.effort).toBe('xhigh')

    // 3. Same-harness switch when model is compatible but effort is unsupported preserves model and clears effort.
    const switchedLowerEffort = await manager.update(bot.id, { agentId: 'antigravity~account-c' })
    expect(switchedLowerEffort.agentId).toBe('antigravity~account-c')
    expect(switchedLowerEffort.model).toBe('gemini-4-neon')
    expect(switchedLowerEffort.effort).toBeNull()

    // 4. Same-harness switch when model itself is unsupported on target clears both model and effort.
    await manager.update(bot.id, {
      agentId: 'antigravity~account-a',
      model: 'legacy-only',
      effort: 'high',
    })
    const switchedUnsupportedModel = await manager.update(bot.id, {
      agentId: 'antigravity~account-b',
    })
    expect(switchedUnsupportedModel.agentId).toBe('antigravity~account-b')
    expect(switchedUnsupportedModel.model).toBeNull()
    expect(switchedUnsupportedModel.effort).toBeNull()

    // 5. Same-harness switch when target marks the model in noLevels keeps model and clears effort.
    await manager.update(bot.id, {
      agentId: 'antigravity~account-a',
      model: 'flash-lite',
      effort: 'high',
    })
    const switchedNoLevels = await manager.update(bot.id, { agentId: 'antigravity~account-b' })
    expect(switchedNoLevels.model).toBe('flash-lite')
    expect(switchedNoLevels.effort).toBeNull()

    // 6. Explicit null still clears model/effort on same-harness switch.
    await manager.update(bot.id, {
      agentId: 'antigravity~account-a',
      model: 'gemini-4-neon',
      effort: 'xhigh',
    })
    const clearedEffort = await manager.update(bot.id, {
      agentId: 'antigravity~account-b',
      effort: null,
    })
    expect(clearedEffort.model).toBe('gemini-4-neon')
    expect(clearedEffort.effort).toBeNull()

    const clearedModel = await manager.update(bot.id, {
      agentId: 'antigravity~account-a',
      model: null,
      effort: 'high',
    })
    expect(clearedModel.model).toBeNull()
    expect(clearedModel.effort).toBe('high')

    // 7. Custom provider model follows target account provider binding on same-harness switch.
    await manager.update(bot.id, {
      agentId: 'antigravity~account-a',
      model: 'kettu-provider:proxy-1/custom-m',
      effort: 'high',
    })
    const providerKept = await manager.update(bot.id, { agentId: 'antigravity~account-b' })
    expect(providerKept.model).toBe('kettu-provider:proxy-1/custom-m')
    expect(providerKept.effort).toBe('high')
    const providerDropped = await manager.update(bot.id, { agentId: 'antigravity~account-c' })
    expect(providerDropped.model).toBeNull()
    expect(providerDropped.effort).toBeNull()

    // 8. Cross-harness switch still clears omitted model and effort to null.
    await manager.update(bot.id, {
      agentId: 'antigravity~account-a',
      model: 'gemini-4-neon',
      effort: 'xhigh',
    })
    const switchedCrossHarness = await manager.update(bot.id, { agentId: 'codex' })
    expect(switchedCrossHarness.agentId).toBe('codex')
    expect(switchedCrossHarness.model).toBeNull()
    expect(switchedCrossHarness.effort).toBeNull()

    // 9. Cross-harness switch with explicit model/effort keeps explicit values.
    const switchedCrossExplicit = await manager.update(bot.id, {
      agentId: 'antigravity~account-b',
      model: 'gemini-4-neon',
      effort: 'high',
    })
    expect(switchedCrossExplicit.agentId).toBe('antigravity~account-b')
    expect(switchedCrossExplicit.model).toBe('gemini-4-neon')
    expect(switchedCrossExplicit.effort).toBe('high')
  })
})

describe('BotManager auto-archive finished Bot work (#7038)', () => {
  let tmpDir: string
  let h: ReturnType<typeof createHarness>

  function makeAgentStatus(id: AgentId, name: string): AgentStatus {
    return {
      id,
      name,
      harnessId: id,
      state: 'ready',
      installed: true,
      registered: true,
      disabled: false,
      kettuServer: { runs: true },
      capabilities: { mcpHttp: true },
    } as unknown as AgentStatus
  }

  beforeEach(async () => {
    tmpDir = await mkdtemp(path.join(os.tmpdir(), 'kettu-bot-auto-archive-'))
    h = createHarness(tmpDir)
  })

  afterEach(async () => {
    await h.disposeAll()
    await rm(tmpDir, { recursive: true, force: true })
  })

  it('auto-archives finished read-only Bot work after delivering the completion report, and leaves it unarchived when disabled', async () => {
    let autoArchive = false
    let clock = 1_700_000_000_000
    const archivedIds: string[] = []
    h.bridge.archiveSession = vi.fn(async (sessionId: string) => {
      archivedIds.push(sessionId)
    })

    const manager = h.makeManager({
      now: () => clock,
      reportDebounceMs: 25,
      settings: () => ({ ...makeHostSettings(), autoArchiveFinishedBotWork: autoArchive }),
      agents: () => [makeAgentStatus('claude-code', 'Claude Code')],
    })
    await manager.load()
    const bot = await manager.create({
      name: 'Ops',
      handle: 'ops-auto-archive',
      agentId: 'claude-code',
      grants: [{ kind: 'project', hostId: null, path: '/Users/dev/app', level: 'read' }],
    })
    const mainSessionId = await manager.ensureMainSession(bot.id)

    // 1. Disabled by default: finished read-only work reports back and stays unarchived.
    const reqOff = await manager.dispatch({
      botId: bot.id,
      targetHostId: null,
      projectPath: '/Users/dev/app',
      title: 'Read-only check (off)',
      prompt: 'Inspect status',
      source: { kind: 'main', sessionId: mainSessionId },
    })
    await manager.onLocalSessionUpdate({
      sessionId: reqOff.sessionId!,
      status: 'ready',
      permissionCount: 0,
      lastTurnEndedAt: (clock += 1000),
      lastTurnReason: 'end_turn',
    })
    await vi.waitFor(() =>
      expect(
        h.sentMessages.some(
          (m) => m.sessionId === mainSessionId && m.text.includes('Read-only check (off)'),
        ),
      ).toBe(true),
    )
    expect(archivedIds).toEqual([])
    expect((await manager.workOf(bot.id)).find((r) => r.id === reqOff.id)?.archivedAt).toBeNull()

    // 2. Enabled: does NOT archive before the debounced report is delivered, then archives immediately after.
    autoArchive = true
    const reqOn = await manager.dispatch({
      botId: bot.id,
      targetHostId: null,
      projectPath: '/Users/dev/app',
      title: 'Read-only check (on)',
      prompt: 'Inspect logs',
      source: { kind: 'main', sessionId: mainSessionId },
    })
    await manager.onLocalSessionUpdate({
      sessionId: reqOn.sessionId!,
      status: 'ready',
      permissionCount: 0,
      lastTurnEndedAt: (clock += 1000),
      lastTurnReason: 'end_turn',
    })
    // Before debounce flushes, work session is NOT archived yet so report delivery cannot be dropped.
    expect(archivedIds).toEqual([])
    expect((await manager.workOf(bot.id)).find((r) => r.id === reqOn.id)?.archivedAt).toBeNull()

    await vi.waitFor(() => expect(archivedIds).toEqual([reqOn.sessionId!]))
    expect(
      h.sentMessages.some(
        (m) => m.sessionId === mainSessionId && m.text.includes('Read-only check (on)'),
      ),
    ).toBe(true)
    expect((await manager.workOf(bot.id)).find((r) => r.id === reqOn.id)?.archivedAt).not.toBeNull()

    // 3. Failed or cancelled Bot work stays unarchived even when the setting is enabled.
    const reqFailed = await manager.dispatch({
      botId: bot.id,
      targetHostId: null,
      projectPath: '/Users/dev/app',
      title: 'Failing check',
      prompt: 'Run failing check',
      source: { kind: 'main', sessionId: mainSessionId },
    })
    await manager.onLocalSessionUpdate({
      sessionId: reqFailed.sessionId!,
      status: 'failed',
      permissionCount: 0,
      error: 'Command failed',
      lastTurnEndedAt: (clock += 1000),
      lastTurnReason: 'failed',
    })
    await vi.waitFor(() =>
      expect(
        h.sentMessages.some(
          (m) => m.sessionId === mainSessionId && m.text.includes('Failing check'),
        ),
      ).toBe(true),
    )
    expect(archivedIds).toEqual([reqOn.sessionId!])
    expect((await manager.workOf(bot.id)).find((r) => r.id === reqFailed.id)?.archivedAt).toBeNull()

    // 4. Manual unarchive does not re-trigger auto-archive on subsequent idle updates.
    await manager.unarchiveRequests([reqOn.id])
    await manager.onLocalSessionUpdate({
      sessionId: reqOn.sessionId!,
      status: 'ready',
      permissionCount: 0,
      lastTurnEndedAt: clock,
      lastTurnReason: 'end_turn',
    })
    expect(archivedIds).toEqual([reqOn.sessionId!])
    expect((await manager.workOf(bot.id)).find((r) => r.id === reqOn.id)?.archivedAt).toBeNull()
  })

  it('waits for worktree merge/cleanup before auto-archiving delivered work and preserves pending review or unmerged worktrees', async () => {
    let clock = 1_700_000_100_000
    const archivedIds: string[] = []
    const worktreeOutcomes = new Map<string, 'removed' | 'merged_kept' | 'kept' | 'gone'>()
    const worktreeStates = new Map<string, 'active' | 'removed' | 'none'>()
    let releaseSlowCleanup: (() => void) | null = null

    h.bridge.archiveSession = vi.fn(async (sessionId: string) => {
      archivedIds.push(sessionId)
    })
    h.bridge.createWorkSession = vi.fn(async (params) => {
      const sessionId = `wt-work-${archivedIds.length + worktreeStates.size + 1}`
      worktreeStates.set(sessionId, params.worktree ? 'active' : 'none')
      return {
        sessionId,
        branch: params.worktree ? `kettu/${sessionId}` : null,
        worktree: params.worktree,
      }
    })
    h.bridge.worktreeState = (sessionId) => worktreeStates.get(sessionId) ?? null
    h.bridge.botWorkChange = vi.fn(async () => ({
      base: 'dev',
      added: 10,
      removed: 2,
      files: 1,
      uncommitted: 0,
    }))
    h.bridge.removeBotWorktree = vi.fn(async (sessionId: string) => {
      if (releaseSlowCleanup) {
        await new Promise<void>((resolve) => {
          const prev = releaseSlowCleanup
          releaseSlowCleanup = () => {
            prev?.()
            resolve()
          }
        })
      }
      const outcome = worktreeOutcomes.get(sessionId) ?? 'kept'
      if (outcome === 'removed' || outcome === 'gone') {
        worktreeStates.set(sessionId, 'removed')
      }
      return outcome
    })

    const manager = h.makeManager({
      now: () => clock,
      reportDebounceMs: 10,
      settings: () => ({ ...makeHostSettings(), autoArchiveFinishedBotWork: true }),
      agents: () => [makeAgentStatus('claude-code', 'Claude Code')],
    })
    await manager.load()
    const bot = await manager.create({
      name: 'Builder',
      handle: 'builder-auto-archive',
      agentId: 'claude-code',
      grants: [{ kind: 'project', hostId: null, path: '/Users/dev/app', level: 'commands' }],
    })
    const mainSessionId = await manager.ensureMainSession(bot.id)

    // Case A: Pending delivery card (rule: null) stays unarchived until merged & cleaned or discarded.
    const reqPending = await manager.dispatch({
      botId: bot.id,
      targetHostId: null,
      projectPath: '/Users/dev/app',
      title: 'Pending review fix',
      prompt: 'Fix issue',
      worktree: true,
      source: { kind: 'main', sessionId: mainSessionId },
    })
    const pendingSid = reqPending.sessionId!
    worktreeOutcomes.set(pendingSid, 'kept')
    await manager.reportDelivery(pendingSid, {
      summary: 'Prepared fix',
      checks: [{ name: 'Tests', ok: true }],
      checksMs: 500,
      rule: null,
      steps: [],
    })
    await manager.onLocalSessionUpdate({
      sessionId: pendingSid,
      status: 'ready',
      permissionCount: 0,
      lastTurnEndedAt: (clock += 1000),
      lastTurnReason: 'end_turn',
    })
    await vi.waitFor(() =>
      expect(
        h.sentMessages.some(
          (m) => m.sessionId === mainSessionId && m.text.includes('Pending review fix'),
        ),
      ).toBe(true),
    )
    expect(archivedIds).not.toContain(pendingSid)
    expect(
      (await manager.workOf(bot.id)).find((r) => r.id === reqPending.id)?.archivedAt,
    ).toBeNull()

    // Once merged and worktree removed via sweepDeliveries, it auto-archives automatically.
    worktreeOutcomes.set(pendingSid, 'removed')
    await (manager as unknown as { sweepDeliveries: () => Promise<void> }).sweepDeliveries()
    expect(archivedIds).toContain(pendingSid)
    expect(
      (await manager.workOf(bot.id)).find((r) => r.id === reqPending.id)?.archivedAt,
    ).not.toBeNull()

    // Case B: User discards a pending delivery card -> worktree removed -> auto-archives.
    const reqDiscard = await manager.dispatch({
      botId: bot.id,
      targetHostId: null,
      projectPath: '/Users/dev/app',
      title: 'Discardable fix',
      prompt: 'Draft change',
      worktree: true,
      source: { kind: 'main', sessionId: mainSessionId },
    })
    const discardSid = reqDiscard.sessionId!
    worktreeOutcomes.set(discardSid, 'kept')
    await manager.reportDelivery(discardSid, {
      summary: 'Draft change',
      checks: [{ name: 'Tests', ok: true }],
      checksMs: 200,
      rule: null,
      steps: [],
    })
    await manager.onLocalSessionUpdate({
      sessionId: discardSid,
      status: 'ready',
      permissionCount: 0,
      lastTurnEndedAt: (clock += 1000),
      lastTurnReason: 'end_turn',
    })
    await vi.waitFor(() =>
      expect(
        h.sentMessages.some(
          (m) => m.sessionId === mainSessionId && m.text.includes('Discardable fix'),
        ),
      ).toBe(true),
    )
    expect(archivedIds).not.toContain(discardSid)

    worktreeOutcomes.set(discardSid, 'removed')
    await manager.deliveryAction(reqDiscard.id, 'discard')
    expect(archivedIds).toContain(discardSid)

    // Case C: Undelivered worktree with NO changes -> cleanUpUndelivered removes it (even if slower than report flush) -> auto-archives.
    const reqNoChange = await manager.dispatch({
      botId: bot.id,
      targetHostId: null,
      projectPath: '/Users/dev/app',
      title: 'Read-only in git repo',
      prompt: 'Analyze repo without edits',
      worktree: true,
      source: { kind: 'main', sessionId: mainSessionId },
    })
    const noChangeSid = reqNoChange.sessionId!
    worktreeOutcomes.set(noChangeSid, 'removed')
    let release!: () => void
    releaseSlowCleanup = () => {
      release()
    }
    const slowGate = new Promise<void>((resolve) => {
      release = resolve
    })
    await manager.onLocalSessionUpdate({
      sessionId: noChangeSid,
      status: 'ready',
      permissionCount: 0,
      lastTurnEndedAt: (clock += 1000),
      lastTurnReason: 'end_turn',
    })
    // Report flushes while worktree cleanup is still running -> must NOT archive yet.
    await vi.waitFor(() =>
      expect(
        h.sentMessages.some(
          (m) => m.sessionId === mainSessionId && m.text.includes('Read-only in git repo'),
        ),
      ).toBe(true),
    )
    expect(archivedIds).not.toContain(noChangeSid)
    // Now finish worktree cleanup -> auto-archives right away.
    const triggerRelease = releaseSlowCleanup
    releaseSlowCleanup = null
    triggerRelease?.()
    await slowGate
    await vi.waitFor(() => expect(archivedIds).toContain(noChangeSid))

    // Case D: Undelivered worktree that STILL holds unmerged changes ('kept') stays unarchived.
    const reqDirty = await manager.dispatch({
      botId: bot.id,
      targetHostId: null,
      projectPath: '/Users/dev/app',
      title: 'Unreported dirty worktree',
      prompt: 'Edit without report_delivery',
      worktree: true,
      source: { kind: 'main', sessionId: mainSessionId },
    })
    const dirtySid = reqDirty.sessionId!
    worktreeOutcomes.set(dirtySid, 'kept')
    await manager.onLocalSessionUpdate({
      sessionId: dirtySid,
      status: 'ready',
      permissionCount: 0,
      lastTurnEndedAt: (clock += 1000),
      lastTurnReason: 'end_turn',
    })
    await vi.waitFor(() =>
      expect(
        h.sentMessages.some(
          (m) => m.sessionId === mainSessionId && m.text.includes('Unreported dirty worktree'),
        ),
      ).toBe(true),
    )
    expect(archivedIds).not.toContain(dirtySid)
    expect((await manager.workOf(bot.id)).find((r) => r.id === reqDirty.id)?.archivedAt).toBeNull()

    // Case E: Fast worktree cleanup finishing BEFORE report debounce must NOT drop the Bot main report,
    // and auto-archives immediately once the report flushes.
    const reqMergedFast = await manager.dispatch({
      botId: bot.id,
      targetHostId: null,
      projectPath: '/Users/dev/app',
      title: 'Fast merged delivery',
      prompt: 'Fix and merge',
      worktree: true,
      source: { kind: 'main', sessionId: mainSessionId },
    })
    const mergedFastSid = reqMergedFast.sessionId!
    worktreeOutcomes.set(mergedFastSid, 'removed')
    await manager.reportDelivery(mergedFastSid, {
      summary: 'Merged cleanly',
      checks: [{ name: 'Tests', ok: true }],
      checksMs: 300,
      rule: 'merge to dev',
      steps: [{ kind: 'merge', state: 'done', into: 'dev' }],
    })
    await manager.onLocalSessionUpdate({
      sessionId: mergedFastSid,
      status: 'ready',
      permissionCount: 0,
      lastTurnEndedAt: (clock += 1000),
      lastTurnReason: 'end_turn',
    })
    // Wait for both completion report AND auto-archive.
    await vi.waitFor(() => expect(archivedIds).toContain(mergedFastSid))
    expect(
      h.sentMessages.some(
        (m) => m.sessionId === mainSessionId && m.text.includes('Fast merged delivery'),
      ),
    ).toBe(true)
    expect(
      (await manager.workOf(bot.id)).find((r) => r.id === reqMergedFast.id)?.archivedAt,
    ).not.toBeNull()
  })

  it('respects running work, pinned/detached guards, transient context holds, routine exclusion, and remote archive results', async () => {
    let clock = 1_700_000_200_000
    const archivedIds: string[] = []
    const remoteArchived: Array<{ hostId: string; sessionId: string }> = []
    let remoteArchiveAllowed = true
    const runningWorkIds = new Set<string>()
    const pinnedIds = new Set<string>()
    const holdReasons = new Map<string, string>()

    h.bridge.archiveSession = vi.fn(async (sessionId: string) => {
      archivedIds.push(sessionId)
    })
    h.bridge.hasRunningWork = (sessionId) => runningWorkIds.has(sessionId)
    h.bridge.sessionHoldReason = (sessionId) => holdReasons.get(sessionId) ?? null
    h.bridge.workState = (sessionId) => ({
      status: 'ready',
      permissionCount: 0,
      error: null,
      lastTurnEndedAt: clock,
      workPending: false,
      ...(pinnedIds.has(sessionId) ? { pinnedAt: clock - 500 } : {}),
    })

    const manager = h.makeManager({
      now: () => clock,
      reportDebounceMs: 5,
      settings: () => ({ ...makeHostSettings(), autoArchiveFinishedBotWork: true }),
      agents: () => [makeAgentStatus('claude-code', 'Claude Code')],
      remote: async (call) => {
        if (call.kind === 'list_targets') {
          return {
            ok: true,
            data: [
              {
                hostId: 'remote-box',
                name: 'Remote Box',
                platform: 'linux',
                online: true,
                self: false,
                projects: [{ path: '/srv/app', name: 'app' }],
                agents: [{ id: 'claude-code', name: 'Claude Code', ready: true, mcp: true }],
              },
            ],
          }
        }
        if (call.kind === 'dispatch_session') {
          return { ok: true, data: { sessionId: `remote-work-${++clock}`, branch: null } }
        }
        if (call.kind === 'read_session_reply') {
          return { ok: true, data: 'Remote done.' }
        }
        if (call.kind === 'archive_session') {
          if (!remoteArchiveAllowed) {
            return { ok: false, code: 'failed', message: 'bot_work_disabled on remote host' }
          }
          remoteArchived.push({ hostId: call.hostId, sessionId: call.sessionId })
          return { ok: true, data: null }
        }
        return { ok: true, data: null }
      },
    })
    await manager.load()
    const bot = await manager.create({
      name: 'GuardBot',
      handle: 'guard-bot',
      agentId: 'claude-code',
      grants: [
        { kind: 'project', hostId: null, path: '/Users/dev/app', level: 'read' },
        { kind: 'project', hostId: 'remote-box', path: '/srv/app', level: 'read' },
      ],
    })
    const mainSessionId = await manager.ensureMainSession(bot.id)

    // 1. Busy descendant/terminal (`hasRunningWork`) prevents auto-archive.
    const reqBusy = await manager.dispatch({
      botId: bot.id,
      targetHostId: null,
      projectPath: '/Users/dev/app',
      title: 'Running bg terminal',
      prompt: 'Check',
      source: { kind: 'main', sessionId: mainSessionId },
    })
    runningWorkIds.add(reqBusy.sessionId!)
    await manager.onLocalSessionUpdate({
      sessionId: reqBusy.sessionId!,
      status: 'ready',
      permissionCount: 0,
      lastTurnEndedAt: (clock += 1000),
      lastTurnReason: 'end_turn',
    })
    await vi.waitFor(() =>
      expect(h.sentMessages.some((m) => m.text.includes('Running bg terminal'))).toBe(true),
    )
    expect(archivedIds).not.toContain(reqBusy.sessionId!)

    // 2. Pinned work session stays unarchived.
    const reqPinned = await manager.dispatch({
      botId: bot.id,
      targetHostId: null,
      projectPath: '/Users/dev/app',
      title: 'Pinned check',
      prompt: 'Check',
      source: { kind: 'main', sessionId: mainSessionId },
    })
    pinnedIds.add(reqPinned.sessionId!)
    await manager.onLocalSessionUpdate({
      sessionId: reqPinned.sessionId!,
      status: 'ready',
      permissionCount: 0,
      lastTurnEndedAt: (clock += 1000),
      lastTurnReason: 'end_turn',
    })
    await vi.waitFor(() =>
      expect(h.sentMessages.some((m) => m.text.includes('Pinned check'))).toBe(true),
    )
    expect(archivedIds).not.toContain(reqPinned.sessionId!)

    // 3. Transient `/context` hold does NOT block auto-archive of finished idle work.
    const reqContext = await manager.dispatch({
      botId: bot.id,
      targetHostId: null,
      projectPath: '/Users/dev/app',
      title: 'Context probe check',
      prompt: 'Check',
      source: { kind: 'main', sessionId: mainSessionId },
    })
    holdReasons.set(reqContext.sessionId!, 'context')
    await manager.onLocalSessionUpdate({
      sessionId: reqContext.sessionId!,
      status: 'ready',
      permissionCount: 0,
      lastTurnEndedAt: (clock += 1000),
      lastTurnReason: 'end_turn',
    })
    await vi.waitFor(() => expect(archivedIds).toContain(reqContext.sessionId!))

    // 4. Remote Bot work: auto-archives when remote host allows it; stays unarchived when remote host refuses.
    remoteArchiveAllowed = true
    const reqRemoteOk = await manager.dispatch({
      botId: bot.id,
      targetHostId: 'remote-box',
      projectPath: '/srv/app',
      title: 'Remote ok',
      prompt: 'Inspect remote',
      source: { kind: 'main', sessionId: mainSessionId },
    })
    await manager.onRemoteEvent({
      kind: 'session_update',
      hostId: 'remote-box',
      sessionId: reqRemoteOk.sessionId!,
      status: 'ready',
      permissionCount: 0,
      lastTurnEndedAt: (clock += 1000),
      lastTurnReason: 'end_turn',
    })
    await vi.waitFor(() =>
      expect(remoteArchived).toContainEqual({
        hostId: 'remote-box',
        sessionId: reqRemoteOk.sessionId!,
      }),
    )
    expect(
      (await manager.workOf(bot.id)).find((r) => r.id === reqRemoteOk.id)?.archivedAt,
    ).not.toBeNull()

    remoteArchiveAllowed = false
    const reqRemoteRefused = await manager.dispatch({
      botId: bot.id,
      targetHostId: 'remote-box',
      projectPath: '/srv/app',
      title: 'Remote refused',
      prompt: 'Inspect remote',
      source: { kind: 'main', sessionId: mainSessionId },
    })
    await manager.onRemoteEvent({
      kind: 'session_update',
      hostId: 'remote-box',
      sessionId: reqRemoteRefused.sessionId!,
      status: 'ready',
      permissionCount: 0,
      lastTurnEndedAt: (clock += 1000),
      lastTurnReason: 'end_turn',
    })
    await vi.waitFor(() =>
      expect(h.sentMessages.some((m) => m.text.includes('Remote refused'))).toBe(true),
    )
    expect(
      (await manager.workOf(bot.id)).find((r) => r.id === reqRemoteRefused.id)?.archivedAt,
    ).toBeNull()

    // 5. Direct handoff (`scheduled === false`) auto-archives right after finishRequest without waiting on main report.
    const reqHandoff = await manager.dispatch({
      botId: bot.id,
      targetHostId: null,
      projectPath: '/Users/dev/app',
      title: 'Direct handoff read-only',
      prompt: 'Inspect for caller',
      source: { kind: 'handoff', sessionId: 'caller-session-1' },
    })
    await manager.onLocalSessionUpdate({
      sessionId: reqHandoff.sessionId!,
      status: 'ready',
      permissionCount: 0,
      lastTurnEndedAt: (clock += 1000),
      lastTurnReason: 'end_turn',
    })
    expect(archivedIds).toContain(reqHandoff.sessionId!)
    expect(
      (await manager.workOf(bot.id)).find((r) => r.id === reqHandoff.id)?.archivedAt,
    ).not.toBeNull()

    // 6. Routine runs (`source.kind === 'routine'`) are excluded from bot_work auto-archive.
    const routine = {
      id: 'rt-1',
      name: 'Nightly audit',
      prompt: 'Audit repo',
      projectPath: '/Users/dev/app',
      options: [],
    } as unknown as Parameters<BotManager['recordRoutineRun']>[0]['routine']
    const run = {
      id: 'run-1',
      status: 'succeeded',
      output: 'All green',
      endedAt: (clock += 1000),
    } as unknown as Parameters<BotManager['recordRoutineRun']>[0]['run']
    await manager.recordRoutineRun({
      botId: bot.id,
      routine,
      run,
      sessionId: 'routine-sess-1',
      projectPath: '/Users/dev/app',
      agentId: 'claude-code',
      scope: { level: 'read', web: false },
    })
    await manager.notifyRoutineRunEnded(bot.id, routine, run)
    await manager.onLocalSessionUpdate({
      sessionId: 'routine-sess-1',
      status: 'ready',
      permissionCount: 0,
      lastTurnEndedAt: (clock += 1000),
      lastTurnReason: 'end_turn',
    })
    expect(archivedIds).not.toContain('routine-sess-1')
  })
})

describe('Bot acceptance and execution order', () => {
  let dir: string
  let h: ReturnType<typeof createHarness>
  let manager: BotManager
  let botId: string
  let sessionId: string
  let version: string
  let checkCount: number

  const requirements = {
    constraints: ['Do not merge'],
    done_when: [
      { text: 'One command enrollment', evidence: 'test-enroll' },
      { text: 'Existing pairs still work', evidence: 'test-legacy' },
    ],
  }

  function job(title = 'Enroll') {
    return {
      botId,
      projectPath: '/Users/dev/app',
      title,
      prompt: title,
      targetHostId: null,
      source: { kind: 'main' as const, sessionId },
    }
  }

  async function finish(id: string) {
    await manager.onLocalSessionUpdate({
      sessionId: id,
      status: 'ready',
      permissionCount: 0,
      lastTurnEndedAt: Date.now(),
      lastTurnReason: 'end_turn',
    })
  }

  beforeEach(async () => {
    dir = await mkdtemp(path.join(os.tmpdir(), 'tutti-review-'))
    h = createHarness(dir)
    version = 'A'
    checkCount = 1
    h.bridge.readBotProof = async (query) => ({
      requestId: query.requestId,
      sessionId: query.sessionId,
      hostId: query.hostId,
      project: query.project,
      version,
      evidence: requirements.done_when.slice(0, checkCount).map((c, i) => ({
        id: version + i,
        entryId: 'entry-' + version + i,
        method: 'command' as const,
        outcome: 'passed' as const,
        label: c.evidence,
        version,
        at: Date.now(),
      })),
    })
    manager = h.makeManager()
    const bot = await manager.create({
      name: 'Ops',
      handle: 'ops',
      agentId: 'claude-code',
      roleMarkdown: '# Keep me',
      grants: [
        { kind: 'project', hostId: null, path: '/Users/dev/app', name: 'app', level: 'commands' },
      ],
    })
    botId = bot.id
    sessionId = (await manager.sendMain({ botId, text: 'Plan the rollout.' })).sessionId
  })

  afterEach(async () => {
    await h.disposeAll()
    await rm(dir, { recursive: true, force: true })
  })

  it('reports meaningful work changes only once on return and persists opaque read positions', async () => {
    await manager.update(botId, { coordination: { enabled: true } })
    expect(await manager.show(botId, 'first', sessionId)).toBeUndefined()
    const task = await manager.dispatch({
      ...job('Private assignment'),
      level: 'read',
      acceptance: requirements,
    })
    await manager.show(null, 'first')
    // A heartbeat or a reconnect with no change must not create a visible update.
    task.updatedAt += 1
    expect(await manager.show(botId, 'first', sessionId)).toBeUndefined()
    manager.portClosed('first')
    await finish(task.sessionId!)
    await h.disposeAll()
    const saved = JSON.parse(await readFile(path.join(dir, 'state', 'bots-runtime.json'), 'utf8'))
    const markers = saved.seenWork[botId] as string[]
    expect(markers.length).toBeGreaterThan(0)
    expect(markers.every((key) => /^[0-9a-f]{64}$/.test(key))).toBe(true)
    manager = h.makeManager()
    await manager.load()
    // The queued completion can wake independently of a view, including on restart.
    // Account for exactly that report before checking that viewing causes no extra send.
    await vi.waitFor(() =>
      expect(
        h.sentMessages.filter((m) => m.sessionId === sessionId && m.text.includes(task.id)),
      ).toHaveLength(1),
    )
    const before = h.sentMessages.length
    expect(before).toBe(2)
    expect(await manager.show(botId, 'second', sessionId)).toMatchObject({
      requestIds: [task.id],
      sessionId,
    })
    expect(await manager.show(botId, 'third', sessionId)).toBeUndefined()
    await manager.show(null, 'third')
    await manager.show(null, 'second')
    expect(await manager.show(botId, 'fourth', sessionId)).toBeUndefined()
    expect(h.sentMessages.length).toBe(before)
  })

  it('rejects an attempt to substitute a narrower review or redirect reviewed work during retry', async () => {
    await manager.update(botId, { coordination: { enabled: true } })
    const r = await manager.dispatch({ ...job(), acceptance: requirements })
    await finish(r.sessionId!)
    await expect(
      manager.dispatch({
        ...job('Weaker'),
        retryOf: r.id,
        acceptance: { done_when: requirements.done_when.slice(0, 1) },
      }),
    ).rejects.toThrow()
    await expect(
      manager.dispatch({ ...job('Elsewhere'), retryOf: r.id, workspace: true }),
    ).rejects.toThrow()
    const retried = await manager.dispatch({ ...job('Retry'), retryOf: r.id })
    expect(retried.acceptance?.constraints).toEqual(requirements.constraints)
    expect(retried.acceptance?.criteria).toHaveLength(2)
    expect(h.bridge.createWorkSession).toHaveBeenCalledTimes(2)
  })

  it('pauses only the selected work from a current private owner turn and rechecks after preflight', async () => {
    await manager.update(botId, { coordination: { enabled: true } })
    const left = await manager.dispatch({ ...job('Left'), level: 'read', acceptance: requirements })
    const right = await manager.dispatch({
      ...job('Right'),
      level: 'read',
      acceptance: requirements,
    })
    const text = 'Pause Right. Continue Left.'
    let messageId = 'owner'
    let interrupt = true
    h.bridge.ownerInput = () => (messageId ? { sessionId, messageId, text } : undefined)
    const control = vi.fn<NonNullable<BotSessionBridge['controlBotWork']>>(async ({ action }) => {
      if (interrupt) messageId = 'steer'
      return { action, lastTurnEndedAt: null }
    })
    h.bridge.controlBotWork = control
    const ask = (quote = 'Pause Right.', revision = right.acceptance!.revision) =>
      manager.pauseFromChat(botId, sessionId, right.id, revision, quote)
    await expect(ask('Pause')).rejects.toThrow()
    await expect(ask('Pause Right.', 999)).rejects.toThrow()
    await expect(ask()).rejects.toThrow()
    expect(control.mock.calls.map(([a]) => a.action)).toEqual(['check'])
    expect(right.taskControl).toBeUndefined()
    interrupt = false
    messageId = ''
    await expect(ask()).rejects.toThrow()
    messageId = 'next'
    await expect(ask()).resolves.toMatchObject({ taskControl: 'paused', status: 'paused' })
    await expect(ask()).resolves.toMatchObject({ taskControl: 'paused' })
    expect(left.status).toBe('running')
    expect(
      control.mock.calls.filter(([a]) => a.action === 'stop').map(([a]) => a.sessionId),
    ).toEqual([right.sessionId])
  })

  it('persists a task pause without disturbing other work and resumes only the same session', async () => {
    const control = vi.fn<NonNullable<BotSessionBridge['controlBotWork']>>(async ({ action }) => ({
      action,
      lastTurnEndedAt: 10,
    }))
    h.bridge.controlBotWork = control
    h.bridge.personalCodexChat = (chat) => chat === sessionId
    await manager.update(botId, { coordination: { enabled: true, batchReports: true } })
    const storage = new BotStorage(dir, () => {})
    const task = await manager.dispatch({ ...job(), level: 'read', acceptance: requirements })
    const other = await manager.dispatch({
      ...job('Other'),
      level: 'read',
      acceptance: requirements,
    })
    const { id, updatedAt, sessionId: worker } = task
    const paused = await manager.controlTask({ requestId: id, updatedAt, action: 'pause' })
    expect(paused).toMatchObject({ status: 'paused', taskControl: 'paused', sessionId: worker })
    expect(other.status).toBe('running')
    await expect(
      manager.controlTask({ requestId: id, updatedAt, action: 'resume' }),
    ).rejects.toThrow()
    await expect(manager.retryPending(id)).rejects.toThrow()
    await expect(manager.sendToWorkSession(id, 'Keep going')).rejects.toThrow()
    await finish(worker!)
    expect(task.status).toBe('paused')
    await h.disposeAll()
    manager = h.makeManager()
    const restored = (await manager.list()).requests.find((request) => request.id === id)!
    expect(restored).toMatchObject({ status: 'paused', taskControl: 'paused', sessionId: worker })
    expect(
      (await storage.loadRequestLedger()).reports?.members.find((member) => member.requestId === id)
        ?.phase,
    ).toBe('watching')
    const resumed = await manager.controlTask({
      requestId: id,
      updatedAt: restored.updatedAt,
      action: 'resume',
    })
    expect(resumed).toMatchObject({ status: 'running', sessionId: worker })
    expect(resumed.taskControl).toBeUndefined()
    expect(control.mock.calls.map(([params]) => [params.action, params.sessionId])).toEqual([
      ['check', worker],
      ['stop', worker],
      ['check', worker],
      ['resume', worker],
    ])
    expect(h.bridge.createWorkSession).toHaveBeenCalledTimes(2)
  })

  it('requires a confirmed stop before adoption and never restarts or reports adopted work', async () => {
    let unconfirmed = true
    const control = vi.fn<NonNullable<BotSessionBridge['controlBotWork']>>(async ({ action }) => {
      if (action === 'stop' && unconfirmed) throw new Error('stop receipt lost')
      return { action, lastTurnEndedAt: 10 }
    })
    h.bridge.controlBotWork = control
    await manager.update(botId, { coordination: { enabled: true } })
    const task = await manager.dispatch({ ...job(), acceptance: requirements })
    const takeOver = () =>
      manager.controlTask({
        requestId: task.id,
        updatedAt: task.updatedAt,
        action: 'take_over',
        confirmed: true,
      })
    await expect(takeOver()).rejects.toThrow('stop receipt lost')
    expect(task).toMatchObject({ taskControl: 'stop_unconfirmed', status: 'paused' })
    await expect(takeOver()).rejects.toThrow()
    await expect(
      manager.controlTask({ requestId: task.id, updatedAt: task.updatedAt, action: 'resume' }),
    ).rejects.toThrow()
    expect(control.mock.calls.map(([params]) => params.action)).toEqual(['check', 'stop'])
    unconfirmed = false
    await manager.controlTask({ requestId: task.id, updatedAt: task.updatedAt, action: 'pause' })
    await takeOver()
    expect(task).toMatchObject({ taskControl: 'taken_over', status: 'cancelled' })
    await finish(task.sessionId!)
    expect(task).toMatchObject({ taskControl: 'taken_over', status: 'cancelled' })
    await expect(manager.retryPending(task.id)).rejects.toThrow()
    await expect(manager.dispatch({ ...job(), retryOf: task.id })).rejects.toThrow()
    await expect(manager.sendToWorkSession(task.id, 'Resume')).rejects.toThrow()
    expect(manager.authorizeBotWork(sessionId, task.sessionId!, null, true)).toBe(false)
    expect(h.workReports).toEqual([])
    expect((await manager.cleanupRequests([task.id])).requests).toEqual([])
    expect(control.mock.calls.filter(([params]) => params.action === 'take_over')).toHaveLength(1)
  })

  it('leaves a paired task unchanged if its worker is offline or a grant changes during preflight', async () => {
    await h.disposeAll()
    let online = true
    let revoke = false
    const controls: string[] = []
    manager = h.makeManager({
      remote: async (call) => {
        if (call.kind === 'list_targets')
          return {
            ok: true,
            data: [
              {
                hostId: 'worker-box',
                name: 'Worker Box',
                platform: 'linux',
                online,
                self: false,
                projects: [{ path: '/srv/app', name: 'app' }],
                agents: [{ id: 'claude-code', name: 'Claude Code', ready: true, mcp: true }],
              },
            ],
          }
        if (call.kind === 'dispatch_session')
          return { ok: true, data: { sessionId: 'paired-work', branch: null } }
        if (call.kind === 'control_work_session') {
          controls.push(call.action)
          if (!online) return { ok: false, code: 'offline', message: 'Worker Box is offline.' }
          if (revoke) await manager.update(botId, { grants: [] })
          return { ok: true, data: { action: call.action, lastTurnEndedAt: null } }
        }
        return { ok: false, code: 'failed', message: 'unsupported fixture call' }
      },
    })
    await manager.update(botId, {
      coordination: { enabled: true },
      grants: [
        { kind: 'project', hostId: 'worker-box', path: '/srv/app', name: 'app', level: 'commands' },
      ],
    })
    const task = await manager.dispatch({
      ...job(),
      targetHostId: 'worker-box',
      projectPath: '/srv/app',
      acceptance: requirements,
    })
    expect(task).toMatchObject({ status: 'running', sessionId: 'paired-work' })
    const { id, updatedAt } = task
    const pause = () => manager.controlTask({ requestId: id, updatedAt, action: 'pause' })
    online = false
    await expect(pause()).rejects.toThrow('offline')
    await expect(manager.cancelRequest(id)).rejects.toThrow('offline')
    await expect(manager.cleanupRequests([id])).rejects.toThrow('offline')
    expect(task).toMatchObject({ updatedAt, status: 'running' })
    expect(task.taskControl).toBeUndefined()
    online = true
    revoke = true
    await expect(pause()).rejects.toThrow('authorization changed')
    expect(task.taskControl).toBeUndefined()
    expect(controls).toEqual(['check', 'check', 'check', 'check'])
  })

  it.each([true, false])(
    'loads a delivery missed while the worker was offline and verifies its home restriction (%s)',
    async (held) => {
      await h.disposeAll()
      let ended = false
      let now = Date.now()
      const calls: string[] = []
      manager = h.makeManager({
        now: () => now,
        remote: async (call) => {
          if (call.kind === 'list_targets')
            return {
              ok: true,
              data: [
                {
                  hostId: 'worker-box',
                  name: 'Worker Box',
                  platform: 'linux',
                  online: true,
                  self: false,
                  projects: [{ path: '/srv/app', name: 'app' }],
                  agents: [{ id: 'claude-code', name: 'Claude Code', ready: true, mcp: true }],
                },
              ],
            }
          if (call.kind === 'dispatch_session')
            return { ok: true, data: { sessionId: 'paired-work', branch: 'bot/enroll' } }
          if (call.kind === 'session_state')
            return {
              ok: true,
              data: {
                status: ended ? 'ready' : 'running',
                error: null,
                permissionCount: 0,
                workPending: false,
                lastTurnEndedAt: ended ? now : null,
                ...(ended ? { lastTurnReason: 'end_turn', deliveryAt: now - 1 } : {}),
              },
            }
          if (call.kind === 'work_delivery' && call.op === 'read') {
            calls.push(call.sessionId)
            return {
              ok: true,
              data: { delivery: { summary: 'Delivered while offline', reportedAt: now - 1 } },
            }
          }
          return { ok: false, code: 'failed', message: 'unsupported fixture call' }
        },
      })
      await manager.update(botId, {
        coordination: { enabled: true },
        grants: [
          {
            kind: 'project',
            hostId: 'worker-box',
            path: '/srv/app',
            name: 'app',
            level: 'commands',
          },
        ],
      })
      let item = (await manager.items(botId, { kind: 'create', title: 'Scope deployment' })).item!
      if (held) {
        const text = 'Do not merge.'
        h.bridge.ownerInput = () => ({ sessionId, messageId: 'message', text })
        h.bridge.readBotMessages = async () => [
          { id: 'message', sessionId, at: 1, text, role: 'user' },
        ]
        item = (
          await manager.items(
            botId,
            { kind: 'hold_merge', itemId: item.id, revision: item.revision, text },
            sessionId,
          )
        ).item!
      }
      const task = await manager.dispatch({
        ...job(),
        targetHostId: 'worker-box',
        projectPath: '/srv/app',
        itemId: item.id,
        itemRevision: item.revision,
        acceptance: requirements,
      })
      expect(task.status).toBe('running')
      const ref = { botId, requestId: task.id, sessionId: 'paired-work' }
      await expect(manager.deliveryRestriction(ref, 'worker-box')).resolves.toBe(held)
      await expect(manager.deliveryRestriction(ref, 'another-worker')).rejects.toThrow()
      await expect(
        manager.deliveryRestriction({ ...ref, sessionId: 'other' }, 'worker-box'),
      ).rejects.toThrow()
      await expect(
        manager.deliveryRestriction({ ...ref, botId: 'other' }, 'worker-box'),
      ).rejects.toThrow()
      now += 60_000
      await manager.onRemoteEvent({ kind: 'host_offline', hostId: 'worker-box' })
      ended = true
      now += 60_000
      await manager.onRemoteEvent({
        kind: 'host_online',
        hostId: 'worker-box',
        hostName: 'Worker Box',
      })
      expect(calls).toEqual(['paired-work'])
      expect(!!task.delivery?.itemHold).toBe(held)
      expect(task).toMatchObject({
        status: 'delivered',
        delivery: { summary: 'Delivered while offline' },
      })
      const disk = await new BotStorage(dir, () => {}).loadRequestLedger()
      expect(disk.requests.find((request) => request.id === task.id)?.delivery?.summary).toBe(
        'Delivered while offline',
      )
    },
  )

  it.each([false, true])(
    'allows one concurrent retry of the current reviewed attempt (workspace %s)',
    async (workspace) => {
      await manager.update(botId, { coordination: { enabled: true } })
      const r = await manager.dispatch({
        ...job(),
        workspace: workspace || undefined,
        acceptance: requirements,
      })
      await finish(r.sessionId!)
      const results = await Promise.allSettled(
        [1, 2].map((n) =>
          manager.dispatch({
            ...job('Retry ' + n),
            workspace: workspace || undefined,
            retryOf: r.id,
          }),
        ),
      )
      expect(results.filter((r) => r.status === 'fulfilled')).toHaveLength(1)
      expect(h.bridge.createWorkSession).toHaveBeenCalledTimes(2)
    },
  )

  it('retains scoped owner corrections on retries and refuses an unrelated successful test or a document', async () => {
    await manager.update(botId, { coordination: { enabled: true } })
    const item = (await manager.items(botId, { kind: 'create', title: 'Caller support' })).item!
    const r = await manager.dispatch({ ...job(), itemId: item.id, acceptance: requirements })
    await finish(r.sessionId!)
    const result = () =>
      manager.reviewWork(
        botId,
        {
          kind: 'assess',
          requestId: r.id,
          revision: 1,
          version: 'A',
          findings: [
            {
              criterionId: r.acceptance!.criteria[1]!.id,
              outcome: 'passed',
              evidenceRefs: ['A0'],
              reason: 'OK',
            },
          ],
        },
        sessionId,
      )
    await expect(result()).rejects.toThrow()
    const original = h.bridge.readBotProof!
    h.bridge.readBotProof = async (q) => {
      const proof = await original(q)
      return (
        proof && {
          ...proof,
          evidence: proof.evidence.map((e) => ({
            ...e,
            method: 'document' as const,
            label: 'Document test-legacy lines 1-20',
          })),
        }
      )
    }
    await expect(result()).rejects.toThrow()
    const linked = (await manager.items(botId, { kind: 'detail', itemId: item.id })).item!
    await manager.items(botId, {
      kind: 'decide',
      itemId: item.id,
      revision: linked.revision,
      state: 'constraint',
      requestId: r.id,
      text: 'Preserve Linux support',
    })
    const newer = await manager.dispatch({ ...job('Retry'), retryOf: r.id })
    expect(newer.acceptance?.itemConstraints).toEqual(['Preserve Linux support'])
    expect(vi.mocked(h.bridge.createWorkSession).mock.calls.at(-1)?.[0].prompt).toContain(
      'Preserve Linux support',
    )
  })

  it('drops protected reports when their project grant is revoked during debounce', async () => {
    await manager.update(botId, { coordination: { enabled: true, batchReports: true } })
    const r = await manager.dispatch({ ...job(), level: 'read', acceptance: requirements })
    const other = await manager.dispatch({
      ...job('Other'),
      level: 'read',
      workspace: true,
      acceptance: requirements,
    })
    h.bridge.readLatestReply = async (id) =>
      id === r.sessionId ? 'Private review result' : 'Public completion'
    await finish(r.sessionId!)
    await manager.update(botId, { grants: [] })
    await finish(other.sessionId!)
    await expect(
      manager.reviewWork(botId, { kind: 'inspect', requestId: r.id, revision: 1 }),
    ).rejects.toThrow()
    await vi.waitFor(() =>
      expect(h.sentMessages.map((m) => m.text).join(' ')).toContain('Public completion'),
    )
    expect(h.sentMessages.map((m) => m.text).join(' ')).not.toContain('Private review result')
  })

  it('rejects the previous ready update on a rearmed session', async () => {
    await manager.update(botId, { coordination: { enabled: true } })
    const r = await manager.dispatch({ ...job(), acceptance: requirements })
    const previous = {
      sessionId: r.sessionId!,
      status: 'ready' as const,
      permissionCount: 0,
      lastTurnEndedAt: Date.now(),
      lastTurnReason: 'end_turn' as const,
    }
    await manager.onLocalSessionUpdate(previous)
    await new Promise((resolve) => setTimeout(resolve, 10))
    await manager.reviewWork(botId, { kind: 'supplement', requestId: r.id, revision: 1 })
    await manager.onLocalSessionUpdate(previous)
    expect(r.status).toBe('running')
    await finish(r.sessionId!)
    expect(r.status).toBe('delivered')
  })

  it('keeps a cancellation when a gated session returns after its claim was cancelled', async () => {
    await manager.update(botId, { coordination: { enabled: true } })
    checkCount = 2
    const r = await manager.dispatch({ ...job(), acceptance: requirements })
    const d = await manager.dispatch({
      ...job('Release draft'),
      after: r.id,
      afterRequirement: 'accepted',
    })
    await finish(r.sessionId!)
    const pending = Promise.withResolvers<{ sessionId: string; branch: null }>()
    const create = vi.mocked(h.bridge.createWorkSession)
    create.mockImplementationOnce(() => pending.promise)
    const stop = vi.fn(async () => {})
    h.bridge.stopSession = stop
    await approveBoth(r.id)
    await vi.waitFor(() => expect(create).toHaveBeenCalledTimes(2))
    await manager.cancelRequest(d.id)
    pending.resolve({ sessionId: 'late', branch: null })
    await vi.waitFor(() => expect(stop).toHaveBeenCalledWith('late'))
    expect(d.status).toBe('cancelled')
    await finish('late')
    expect(d.status).toBe('cancelled')
  })

  it('reconciles a lost supplement receipt only with the original completed prompt after restart', async () => {
    await manager.update(botId, { coordination: { enabled: true } })
    const work = await manager.dispatch({ ...job(), acceptance: requirements })
    await finish(work.sessionId!)
    let sent = ''
    const originalSend = h.bridge.sendMessage
    h.bridge.sendMessage = async (id, content, options) => {
      if (id !== work.sessionId) return originalSend(id, content, options)
      sent = content.flatMap((c) => (c.type === 'text' ? [c.text] : [])).join('')
      throw new Error('Lost acknowledgement')
    }
    const supplement = { kind: 'supplement' as const, requestId: work.id, revision: 1 }
    await expect(manager.reviewWork(botId, supplement)).rejects.toThrow()
    expect(sent).toContain('Supply the missing evidence')
    await manager.dispose()
    manager = h.makeManager()
    const lookup = () => manager.reviewWork(botId, { ...supplement, kind: 'recheck' })
    await expect(manager.reviewWork(botId, supplement)).rejects.toThrow()
    await expect(lookup()).rejects.toThrow()
    const read = h.bridge.readBotProof!
    let fingerprint = createHash('sha256').update('wrong prompt').digest('hex')
    h.bridge.readBotProof = async (q) => ({ ...(await read(q))!, followUp: fingerprint })
    await expect(lookup()).rejects.toThrow()
    fingerprint = createHash('sha256').update(sent).digest('hex')
    expect((await lookup()).acceptance).toMatchObject({
      revision: 2,
      state: 'reviewing',
      supplements: 1,
    })
    expect(
      (await manager.workOf(botId)).find((r) => r.id === work.id)?.acceptance?.pendingSend,
    ).toBeUndefined()
    expect(h.bridge.createWorkSession).toHaveBeenCalledTimes(1)
  })

  async function releasedRead(question = false, second = false) {
    await manager.update(botId, {
      coordination: { enabled: true, releaseApproval: true },
      limits: { maxConcurrent: 1 },
    })
    const req = await manager.dispatch({
      ...job('Checked read'),
      level: 'read',
      acceptance: requirements,
    })
    const peer = second ? await manager.dispatch({ ...job('Other'), level: 'read' }) : null
    const requestId = 'read-permission'
    const snapshot: Parameters<BotManager['onWorkPermissionRequested']>[0] = {
      botId,
      workSessionId: req.sessionId!,
      requestId,
      toolEntryId: 'read-step',
      toolTitle: 'Inspect current version',
      toolKind: 'read',
      agentId: req.agentId,
      hostId: null,
      hostName: 'Test Mac',
      projectPath: req.projectPath,
      locations: [],
      requiresUser: !question,
      reason: question ? 'question' : 'risky',
      permission: {
        requestId,
        risk: 'risky',
        options: question ? [] : [{ id: 'allow', kind: 'allow_once', name: 'Allow' }],
        ...(question
          ? {
              questions: [
                {
                  question: 'Color?',
                  secret: false,
                  allowsText: true,
                  header: 'Color',
                  options: [],
                  multiSelect: false,
                },
              ],
            }
          : {}),
      },
    }
    h.bridge.canYieldApproval = (id, pid) => id === req.sessionId && pid === requestId
    h.bridge.pendingWorkPermissions = () => [snapshot]
    h.bridge.workState = () => ({
      status: 'awaiting_permission',
      permissionCount: 1,
      error: null,
      lastTurnEndedAt: null,
      workPending: false,
    })
    h.bridge.isSessionWaiting = () => true
    h.bridge.addBotWorkRequestEntry = async () => 'escalation'
    h.bridge.respondWorkPermission = vi.fn(async () => ({
      optionId: 'allow',
      kind: 'allow_once' as const,
    }))
    await manager.onWorkPermissionRequested(snapshot)
    await manager.escalateWorkRequestFromBot({ botId, workSessionId: req.sessionId!, requestId })
    await vi.waitFor(() => expect(req.status).toBe('approval_timeout'))
    if (peer) await vi.waitFor(() => expect(peer.status).toBe('running'))
    return { req, requestId, peer }
  }

  it('requires the current project grant when answering a released approval', async () => {
    const { requestId } = await releasedRead()
    await manager.update(botId, { grants: [] })
    await expect(
      manager.answerEscalatedWorkRequest(sessionId, requestId, { optionId: 'allow' }),
    ).rejects.toThrow()
    expect(h.bridge.respondWorkPermission).not.toHaveBeenCalled()
  })

  it('queues an answered question until the released read can reacquire its one slot', async () => {
    const { req, requestId, peer } = await releasedRead(true, true)
    const answer = { answers: [{ question: 0, choices: [], text: 'Blue' }] }
    await manager.answerEscalatedWorkRequest(sessionId, requestId, answer)
    expect(h.bridge.respondWorkPermission).not.toHaveBeenCalled()
    expect(req.status).toBe('queued')
    await expect(
      manager.answerWorkPermissionFromUser(req.sessionId!, requestId, answer),
    ).rejects.toThrow()
    await finish(peer!.sessionId!)
    await vi.waitFor(() => expect(h.bridge.respondWorkPermission).toHaveBeenCalledTimes(1))
    expect(req.status).toBe('running')
  })

  it('does not resume a released permission for a replaced revision', async () => {
    const { req, requestId } = await releasedRead()
    await manager.reviewWork(botId, {
      kind: 'revise',
      requestId: req.id,
      revision: 1,
      acceptance: { ...requirements, constraints: ['No writes'] },
    })
    await expect(
      manager.answerEscalatedWorkRequest(sessionId, requestId, { optionId: 'allow' }),
    ).rejects.toThrow()
    expect(h.bridge.respondWorkPermission).not.toHaveBeenCalled()
  })

  it('keeps old results invalid when the owner retries a cancelled delivery through the card', async () => {
    await manager.update(botId, { coordination: { enabled: true } })
    checkCount = 2
    const r = await manager.dispatch({ ...job(), acceptance: requirements })
    await finish(r.sessionId!)
    await approveBoth(r.id)
    await manager.cancelRequest(r.id)
    await manager.update(botId, { coordination: { enabled: false } })
    await expect(manager.retryPending(r.id)).rejects.toThrow()
    await manager.update(botId, { coordination: { enabled: true } })
    const next = await manager.retryPending(r.id)
    expect(next.id).not.toBe(r.id)
    expect(next.attempt).toBe(2)
    expect(next.acceptance).toMatchObject({ revision: 2, state: 'pending' })
    expect(next.acceptance?.proof).toBeUndefined()
    await expect(manager.retryPending(r.id)).rejects.toThrow()
    expect(h.bridge.createWorkSession).toHaveBeenCalledTimes(2)
  })

  it('does not let a cancelled unknown receipt occupy the only slot forever', async () => {
    await manager.update(botId, { coordination: { enabled: true }, limits: { maxConcurrent: 1 } })
    checkCount = 2
    const r = await manager.dispatch({ ...job(), level: 'read', acceptance: requirements })
    const d = await manager.dispatch({
      ...job('Draft'),
      level: 'read',
      after: r.id,
      afterRequirement: 'accepted',
    })
    await finish(r.sessionId!)
    vi.mocked(h.bridge.createWorkSession).mockRejectedValueOnce(new Error('Lost reply'))
    await approveBoth(r.id)
    await vi.waitFor(() => expect(d.gate?.phase).toBe('unknown'))
    await manager.cancelRequest(d.id)
    const independent = await manager.dispatch({ ...job('Another check'), level: 'read' })
    expect(independent.status).toBe('running')
    expect(d.status).toBe('cancelled')
    await expect(manager.retryPending(d.id)).rejects.toThrow()
    expect(h.bridge.createWorkSession).toHaveBeenCalledTimes(3)
  })

  it('rejects a prior success after the latest check of the same target fails', async () => {
    await manager.update(botId, { coordination: { enabled: true } })
    const read = h.bridge.readBotProof!
    h.bridge.readBotProof = async (q) => {
      const proof = await read(q)
      if (proof)
        proof.evidence.push({
          ...proof.evidence[0]!,
          id: 'latest',
          entryId: 'later',
          outcome: 'failed',
        })
      return proof
    }
    const r = await manager.dispatch({
      ...job(),
      acceptance: { done_when: requirements.done_when.slice(0, 1) },
    })
    await finish(r.sessionId!)
    await expect(approveBoth(r.id)).rejects.toThrow()
    expect(r.acceptance?.state).not.toBe('passed')
  })

  it('only uses a supported Bot model for an owner-requested read-only review', async () => {
    checkCount = 2
    const r = await manager.dispatch({ ...job(), level: 'read', acceptance: requirements })
    await finish(r.sessionId!)
    const review = { kind: 'review' as const, requestId: r.id, revision: 1 }
    await expect(manager.reviewWork(botId, review)).rejects.toThrow(/read-only/)
    await manager.update(botId, { agentId: 'codex', model: 'review-model' })
    expect((await manager.get(botId)).coordinationVersion).toBe(2)
    await expect(manager.reviewWork(botId, review, sessionId)).rejects.toThrow(/owner/)
    expect(h.bridge.createWorkSession).toHaveBeenCalledTimes(1)
    await manager.reviewWork(botId, review)
    expect(h.bridge.createWorkSession).toHaveBeenLastCalledWith(
      expect.objectContaining({
        agentId: 'codex',
        model: 'review-model',
        level: 'read',
        mode: 'read-only',
      }),
    )
    expect((await manager.get(botId)).coordination?.reviewer).toBeUndefined()
    expect(h.bridge.createWorkSession).toHaveBeenCalledTimes(2)
  })

  it('records the independent review before the worker can start', async () => {
    await manager.update(botId, {
      coordination: { enabled: true, independentReview: true, reviewer: { agentId: 'codex' } },
    })
    checkCount = 2
    const r = await manager.dispatch({ ...job(), level: 'read', acceptance: requirements })
    await finish(r.sessionId!)
    let recorded = false
    vi.mocked(h.bridge.createWorkSession).mockImplementationOnce(async (p) => {
      const data = JSON.parse(await readFile(path.join(dir, 'state', 'bots-requests.json'), 'utf8'))
      recorded = data.requests.some(
        (row: { id: string; acceptance?: { reviewerId: string } }) =>
          row.id === r.id && row.acceptance?.reviewerId === p.bot.requestId,
      )
      return { sessionId: 'reviewer', branch: null }
    })
    await manager.reviewWork(botId, { kind: 'review', requestId: r.id, revision: 1 })
    expect(recorded).toBe(true)
  })

  it('keeps legacy after and rejects acceptance with task coordination off', async () => {
    await manager.update(botId, { coordination: { enabled: false } })
    await expect(manager.dispatch({ ...job(), acceptance: requirements })).rejects.toThrow()
    const first = await manager.dispatch(job())
    const second = await manager.dispatch({ ...job('Draft'), after: first.id })
    await finish(first.sessionId!)
    await vi.waitFor(() => expect(second.status).toBe('running'))
    expect(first.acceptance).toBeUndefined()
  })

  it('keeps a held draft out of old queues and admits it only on a complete revision', async () => {
    await manager.update(botId, { coordination: { enabled: true } })
    const first = await manager.dispatch({ ...job(), acceptance: requirements })
    const draft = await manager.dispatch({
      ...job('Draft'),
      after: first.id,
      afterRequirement: 'accepted',
    })
    await finish(first.sessionId!)
    const inspect = () =>
      manager.reviewWork(botId, { kind: 'inspect', requestId: first.id, revision: 1 })
    const assess = async (count: number) => {
      const { acceptance: a } = await inspect()
      return manager.reviewWork(
        botId,
        {
          kind: 'assess',
          requestId: first.id,
          revision: a!.revision,
          version: a!.proof!.version,
          findings: a!.criteria.slice(0, count).map((c, i) => ({
            criterionId: c.id,
            outcome: 'passed',
            evidenceRefs: [a!.proof!.evidence[i]!.id],
            reason: 'Executed ' + c.evidence,
          })),
        },
        sessionId,
      )
    }
    const partial = await assess(1)
    expect(partial.acceptance!.criteria.map((c) => c.outcome)).toEqual(['passed', 'unverified'])
    expect(draft.sessionId).toBeNull()
    const disk = JSON.parse(await readFile(path.join(dir, 'state', 'bots-requests.json'), 'utf8'))
    expect(disk.requests.map((r: { id: string }) => r.id)).not.toContain(draft.id)
    expect(h.bridge.createWorkSession).toHaveBeenCalledTimes(1)
    await h.disposeAll()
    manager = h.makeManager()
    await manager.load()
    expect((await inspect()).acceptance?.state).not.toBe('passed')
    version = 'C'
    checkCount = 2
    await manager.reviewWork(botId, { kind: 'recheck', requestId: first.id, revision: 1 })
    await expect(
      manager.reviewWork(
        botId,
        { kind: 'assess', requestId: first.id, revision: 1, version: 'A', findings: [] },
        sessionId,
      ),
    ).rejects.toThrow()
    expect((await assess(2)).acceptance?.state).toBe('passed')
    await vi.waitFor(() => expect(h.bridge.createWorkSession).toHaveBeenCalledTimes(2))
    expect((await manager.workOf(botId)).find((r) => r.id === draft.id)?.status).toBe('running')
    await assess(2)
    expect(h.bridge.createWorkSession).toHaveBeenCalledTimes(2)
  })

  describe('durable Codex reports', () => {
    const runtime = () => path.join(dir, 'state', 'bots-runtime.json')
    const ledger = () => path.join(dir, 'state', 'bots-requests.json')

    beforeEach(async () => {
      h.bridge.parkBotTurn = async (_, prepared) => {
        await prepared
      }
      h.bridge.personalCodexChat = (id, owner) => id === sessionId && owner === botId
      h.bridge.queueBotReport = async (id, key) => {
        if (!(await manager.claimBotReport(id, key))) return
        const report = manager.botReport(id, key, true)
        if (!report) return
        await h.bridge.sendMessage(id, [{ type: 'text', text: report.text }], {
          kettu: true,
          from: report.from,
        })
        manager.botReportSent(id, key)
      }
      await manager.update(botId, {
        agentId: 'codex',
        coordination: { enabled: true, batchReports: true },
        limits: { maxConcurrent: 3 },
      })
    })

    async function restart() {
      const state = await Promise.all([readFile(runtime()), readFile(ledger())])
      await h.disposeAll()
      await writeFile(runtime(), state[0])
      await writeFile(ledger(), state[1])
      manager = h.makeManager()
      await manager.load()
    }

    async function heldBatch(first?: string, second?: string) {
      const source = (messageId?: string) => ({ kind: 'main' as const, sessionId, messageId })
      const admitted = Promise.withResolvers<string>()
      h.bridge.queueBotReport = async (_, id) => admitted.resolve(id)
      const a = await manager.dispatch({
        ...job('Checked'),
        source: source(first),
        level: 'read',
        acceptance: requirements,
      })
      const b = await manager.dispatch({ ...job('Plain'), source: source(second), level: 'read' })
      await manager.waitForBotWork(sessionId)
      await finish(b.sessionId!)
      await finish(a.sessionId!)
      const id = await admitted.promise
      expect(manager.botReport(sessionId, id)?.text).toContain(a.id)
      expect(manager.botReport(sessionId, id)?.text).toContain(b.id)
      return { a, b, id }
    }

    async function reloadQueued() {
      await h.disposeAll()
      manager = h.makeManager()
      await manager.load()
    }

    function delayedReports() {
      let messageId = 'e:1'
      h.bridge.ownerInput = () => ({ sessionId, messageId, text: 'Check both projects.' })
      const keys = new Set<string>()
      h.bridge.queueBotReport = async (_, id) => {
        keys.add(id)
      }
      const deliver = async (title: string) => {
        const r = await manager.dispatch({
          ...job(title),
          actionId: title,
          level: 'read',
          acceptance: requirements,
        })
        await finish(r.sessionId!)
        await vi.waitFor(() =>
          expect(
            [...keys].some((id) => manager.botReport(sessionId, id)?.requestIds?.includes(r.id)),
          ).toBe(true),
        )
        return r.id
      }
      return {
        keys,
        deliver,
        steer: () => {
          messageId = 'e:2'
        },
      }
    }

    it('persists one unclaimed batch for staggered reports from the active owner input', async () => {
      const { keys, deliver } = delayedReports()
      const a = await deliver('first')
      const [id] = keys
      const b = await deliver('second')
      expect([...keys]).toEqual([id])
      const report = manager.botReport(sessionId, id)!
      expect(report.opening).toBe('e:1')
      expect(new Set(report.requestIds)).toEqual(new Set([a, b]))
      await reloadQueued()
      expect(manager.botReport(sessionId, id)).toEqual(report)
      expect(await manager.claimBotReport(sessionId, id)).toBe(true)
      expect(manager.botReport(sessionId, id, true)).toEqual(report)
      expect(await manager.claimBotReport(sessionId, id)).toBe(false)
      manager.botReportSent(sessionId, id)
      expect(manager.botReport(sessionId, id)).toBeNull()
    })

    it('caps staggered reports from the same opening without losing a completion', async () => {
      const { keys, deliver } = delayedReports()
      const ids: string[] = []
      for (let i = 0; i < 8; i++) ids.push(await deliver('part-' + i))
      const groups = [...keys].map((id) => manager.botReport(sessionId, id)!.requestIds!)
      expect(groups.map((ids) => ids.length)).toEqual([6, 2])
      expect(groups.flat().sort()).toEqual(ids.sort())
    })

    it.each(['steer', 'claim', 'restart'])(
      'does not append a later completion after %s',
      async (change) => {
        const { keys, deliver, steer } = delayedReports()
        const a = await deliver('first')
        const [id] = keys
        if (change === 'steer') steer()
        if (change === 'claim') expect(await manager.claimBotReport(sessionId, id)).toBe(true)
        if (change === 'restart') await reloadQueued()
        const b = await deliver('second')
        expect(keys.size).toBe(2)
        expect(manager.botReport(sessionId, id, change === 'claim')?.requestIds).toEqual([a])
        expect(manager.botReport(sessionId, [...keys][1])?.requestIds).toEqual([b])
      },
    )

    it('never expands a frozen work wait with a later report from the same input', async () => {
      const { a, b, id } = await heldBatch('e:1', 'e:1')
      const { keys, deliver } = delayedReports()
      const c = await deliver('third')
      expect(keys.has(id)).toBe(false)
      expect(new Set(manager.botReport(sessionId, id)?.requestIds)).toEqual(new Set([a.id, b.id]))
      expect(manager.botReport(sessionId, [...keys][0])?.requestIds).toEqual([c])
    })

    it('uses the ordinary channel for a later completion with batching disabled', async () => {
      const { keys, deliver } = delayedReports()
      const a = await deliver('first')
      const [key] = keys
      await manager.update(botId, { coordination: { enabled: true, batchReports: false } })
      const b = await manager.dispatch({
        ...job('second'),
        actionId: 'second',
        level: 'read',
        acceptance: requirements,
      })
      await finish(b.sessionId!)
      await vi.waitFor(() =>
        expect(h.sentMessages.some((m) => m.sessionId === sessionId && m.text.includes(b.id))).toBe(
          true,
        ),
      )
      expect([...keys]).toEqual([key])
      expect(manager.botReport(sessionId, key)?.requestIds).toEqual([a])
    })

    it.each([
      ['e:1', 'e:1', 'e:1'],
      ['e:1', 'e:2', undefined],
      ['e:1', undefined, undefined],
      [undefined, undefined, undefined],
    ])(
      'binds a report to the common opening of %s and %s only',
      async (first, second, expected) => {
        const { a, b, id } = await heldBatch(first, second)
        const report = manager.botReport(sessionId, id)
        expect(report?.opening).toBe(expected)
        expect(new Set(report?.requestIds)).toEqual(new Set([a.id, b.id]))
        expect(manager.botReport('other', id)).toBeNull()
        expect(await manager.claimBotReport(sessionId, id)).toBe(true)
        expect(manager.botReport(sessionId, id, true)?.opening).toBe(expected)
      },
    )

    it('bounds a batch without losing the final check or replacing the paged reply on restart', async () => {
      const reply =
        'BEGIN-LOG\n' +
        '试🎯'.repeat(1800) +
        '\nMIDDLE-HIDDEN\n' +
        'x'.repeat(16000) +
        '\nEND-FAILED'
      h.bridge.readLatestReply = async () => reply
      const { a, b, id } = await heldBatch()
      const report = manager.botReport(sessionId, id)!
      for (const job of [a, b]) {
        expect(report.text).toContain(job.sessionId)
        expect(report.text).toContain(job.id)
      }
      expect(report.text).toContain('One command enrollment')
      expect(report.text).toContain('Existing pairs still work')
      expect(report.text).toContain('Do not merge')
      expect(report.text).toContain('BEGIN-LOG')
      expect(report.text).toContain('END-FAILED')
      expect(report.text).toContain('read_bot_work')
      expect(report.text).not.toMatch(/MIDDLE-HIDDEN|�|\\ud[89a-f][0-9a-f]{2}/i)
      expect(report.text.length).toBeLessThan(14000)
      h.bridge.readLatestReply = async () => 'A newer turn'
      await restart()
      const work = (await manager.workOf(botId)).find((r) => r.id === a.id)
      expect(work?.summary).toBe(reply)
    })

    it('keeps the ordinary peer in a single mixed report even without an explicit wait', async () => {
      await h.disposeAll()
      manager = h.makeManager({ reportDebounceMs: 200 })
      await manager.load()
      const a = await manager.dispatch({
        ...job('Review'),
        level: 'read',
        acceptance: requirements,
      })
      const b = await manager.dispatch({ ...job('Plain'), level: 'read' })
      const before = h.sentMessages.length
      await Promise.all([finish(a.sessionId!), finish(b.sessionId!)])
      await vi.waitFor(() => expect(h.sentMessages).toHaveLength(before + 1))
      const report = h.sentMessages.at(-1)!.text
      expect(report).toContain(a.id)
      expect(report).toContain(b.id)
      await restart()
      expect(h.sentMessages).toHaveLength(before + 1)
    })

    it.each(['reply', 'proof'] as const)(
      'releases the surviving report if its sibling is cancelled during %s collection',
      async (phase) => {
        const a = await manager.dispatch({ ...job('A'), level: 'read', acceptance: requirements })
        const b = await manager.dispatch({ ...job('B'), level: 'read' })
        const entered = Promise.withResolvers<void>()
        const release = Promise.withResolvers<void>()
        const hold = () => {
          entered.resolve()
          return release.promise
        }
        if (phase === 'proof') {
          const read = h.bridge.readBotProof!
          h.bridge.readBotProof = async (query) => {
            await hold()
            return read(query)
          }
        } else {
          h.bridge.readLatestReply = async (id) => {
            if (id !== a.sessionId) return 'Finished'
            await hold()
            return 'Cancelled'
          }
        }
        await manager.waitForBotWork(sessionId)
        const before = h.sentMessages.length
        await finish(b.sessionId!)
        const finishing = finish(a.sessionId!)
        await entered.promise
        try {
          await manager.cancelRequest(a.id)
        } finally {
          release.resolve()
        }
        await finishing
        await vi.waitFor(() => expect(h.sentMessages).toHaveLength(before + 1))
        expect(h.sentMessages.at(-1)!.text).toContain(b.id)
        expect(h.sentMessages.at(-1)!.text).not.toContain(a.id)
        expect(manager.isWaitingForBotWork(sessionId)).toBe(false)
      },
    )

    it('removes a stopped worker even when its batch has started writing the claim', async () => {
      const { a, b, id } = await heldBatch()
      const claim = manager.claimBotReport(sessionId, id)
      const stop = { callerSessionId: sessionId, targetHostId: null, cascade: false }
      const stopId = manager.beginSessionStop({ ...stop, sessionId: a.sessionId! })
      await manager.finishSessionStop({ ...stop, stopId, sessionIds: [a.sessionId!] })
      expect(await claim).toBe(true)
      const report = manager.botReport(sessionId, id, true)
      expect(report?.text).toContain(b.id)
      expect(report?.text).not.toContain(a.id)
    })

    it('honors a worker stop between a durable claim and provider dispatch', async () => {
      const { a, b, id } = await heldBatch()
      expect(await manager.claimBotReport(sessionId, id)).toBe(true)
      const stop = { callerSessionId: sessionId, targetHostId: null, cascade: false }
      const stopId = manager.beginSessionStop({ ...stop, sessionId: a.sessionId! })
      await manager.finishSessionStop({ ...stop, stopId, sessionIds: [a.sessionId!] })
      const report = manager.botReport(sessionId, id, true)
      expect(report?.text).toContain(b.id)
      expect(report?.text).not.toContain(a.id)
    })

    async function rejectLedgerWrite(action: () => Promise<unknown>) {
      const blocker = ledger() + '.tmp'
      await mkdir(blocker)
      try {
        await expect(action()).rejects.toThrow()
      } finally {
        await rm(blocker, { recursive: true, force: true })
      }
    }

    it.each(['stop', 'revoke'] as const)(
      'persists a retried %s after a failed report invalidation',
      async (operation) => {
        const { id } = await heldBatch()
        const cancel = () =>
          operation === 'stop'
            ? manager.stopWaitingForBotWork(sessionId)
            : manager.update(botId, { grants: [] })
        await rejectLedgerWrite(cancel)
        await cancel()
        if (operation === 'revoke') {
          await manager.update(botId, {
            grants: [
              {
                kind: 'project',
                hostId: null,
                path: '/Users/dev/app',
                name: 'app',
                level: 'commands',
              },
            ],
          })
        }
        await restart()
        expect(manager.botReport(sessionId, id)).toBeNull()
      },
    )

    it('keeps the complete pending result when rework cannot be saved', async () => {
      const { a, b, id } = await heldBatch()
      await rejectLedgerWrite(() => manager.rearmForRework(null, a.sessionId!))
      expect((await manager.workOf(botId)).find((r) => r.id === a.id)?.status).toBe('delivered')
      const report = manager.botReport(sessionId, id)
      expect(report?.text).toContain(a.id)
      expect(report?.text).toContain(b.id)
    })

    it.each(['stop', 'rework'])(
      'resumes a single parked report when %s fails during collection',
      async (cause) => {
        const a = await manager.dispatch({ ...job('A'), level: 'read', acceptance: requirements })
        const b = await manager.dispatch({ ...job('B'), level: 'read' })
        await manager.waitForBotWork(sessionId)
        await finish(b.sessionId!)
        const entered = Promise.withResolvers<void>()
        const reply = Promise.withResolvers<string>()
        h.bridge.readLatestReply = async () => {
          entered.resolve()
          return reply.promise
        }
        const finishing = finish(a.sessionId!)
        await entered.promise
        const stop =
          cause === 'stop' &&
          manager.beginSessionStop({
            callerSessionId: sessionId,
            targetHostId: null,
            sessionId: a.sessionId!,
            cascade: false,
          })
        const rework = !stop && (await manager.rearmForRework(null, a.sessionId!))
        reply.resolve('Finished')
        await finishing
        if (stop) manager.cancelSessionStop(stop)
        else if (rework) await rework.rollback()
        await vi.waitFor(() => expect(h.sentMessages.at(-1)?.text).toContain(b.id))
        expect(h.sentMessages.at(-1)?.text).toContain(a.id)
        expect(manager.isWaitingForBotWork(sessionId)).toBe(false)
      },
    )

    it('refunds a live unissued claim once and never refunds a submitted one', async () => {
      await manager.update(botId, { limits: { maxUnattendedRounds: 1 } })
      const { a, b, id } = await heldBatch()
      expect(await manager.claimBotReport(sessionId, id)).toBe(true)
      await manager.cancelRequest(a.id)
      manager.finishBotReportClaim(sessionId, id, false)
      manager.finishBotReportClaim(sessionId, id, false)
      expect(manager.botReport(sessionId, id)?.text).toContain(b.id)
      expect(manager.botReport(sessionId, id)?.text).not.toContain(a.id)
      expect(await manager.claimBotReport(sessionId, id)).toBe(true)
      manager.finishBotReportClaim(sessionId, id, true)
      manager.finishBotReportClaim(sessionId, id, false)
      await restart()
      expect(manager.botReport(sessionId, id)).toBeNull()
      expect(JSON.parse(await readFile(ledger(), 'utf8')).reports.rounds[botId]).toBe(1)
    })

    it('reattaches the same ID on a transient claim failure without spending an extra round', async () => {
      const { id } = await heldBatch()
      const admissions: string[] = []
      h.bridge.queueBotReport = async (_, key) => {
        admissions.push(key)
      }
      await rejectLedgerWrite(() => manager.claimBotReport(sessionId, id))
      await vi.waitFor(() => expect(admissions).toEqual([id]), { timeout: 3_000 })
      expect(await manager.claimBotReport(sessionId, id)).toBe(true)
      expect(JSON.parse(await readFile(ledger(), 'utf8')).reports.rounds[botId]).toBe(1)
    })

    it('restores a summary on rollback but never carries it to a failed rework attempt', async () => {
      h.bridge.readLatestReply = async () => 'Former result'
      const a = await manager.dispatch({ ...job('A'), level: 'read', acceptance: requirements })
      await finish(a.sessionId!)
      await vi.waitFor(() => expect(h.sentMessages.at(-1)?.text).toContain('Former result'))
      const rearm = await manager.rearmForRework(null, a.sessionId!)
      await rearm!.rollback()
      expect((await manager.workOf(botId)).find((r) => r.id === a.id)?.summary).toBe(
        'Former result',
      )
      await manager.rearmForRework(null, a.sessionId!)
      await manager.onLocalSessionUpdate({
        sessionId: a.sessionId!,
        status: 'failed',
        permissionCount: 0,
        error: 'Latest failure',
        lastTurnEndedAt: Date.now() + 1,
        lastTurnReason: 'failed',
      })
      await vi.waitFor(() => expect(h.sentMessages.at(-1)?.text).toContain('Latest failure'))
      expect(h.sentMessages.at(-1)?.text).not.toContain('Former result')
    })

    it('restores only a confirmed park and never interrupts a replacement turn', async () => {
      const a = await manager.dispatch({ ...job(), acceptance: requirements })
      let interrupts = 0
      let tentative = ''
      h.bridge.parkBotTurn = async (_, prepared) => {
        await prepared
        tentative = await readFile(ledger(), 'utf8')
        interrupts++
      }
      await manager.waitForBotWork(sessionId)
      const confirmed = await readFile(ledger(), 'utf8')
      const pending = JSON.parse(tentative).reports.waits[0]
      expect(pending.phase).toBe('parking')
      expect(JSON.parse(confirmed).reports.waits[0]).toMatchObject({
        id: pending.id,
        phase: 'waiting',
      })
      h.bridge.workState = () => ({
        status: 'running',
        permissionCount: 0,
        error: null,
        workPending: true,
        lastTurnEndedAt: null,
      })
      await writeFile(ledger(), tentative)
      await restart()
      expect(manager.isWaitingForBotWork(sessionId)).toBe(false)
      await writeFile(ledger(), confirmed)
      await restart()
      expect(manager.isWaitingForBotWork(sessionId)).toBe(true)
      expect(interrupts).toBe(1)
      await finish(a.sessionId!)
    })

    it('does not interrupt if parking cannot be written', async () => {
      await manager.dispatch({ ...job(), acceptance: requirements })
      const blocker = ledger() + '.tmp'
      await mkdir(blocker)
      let interrupted = false
      h.bridge.parkBotTurn = async (_, prepared) => {
        await prepared
        interrupted = true
      }
      await expect(manager.waitForBotWork(sessionId)).rejects.toThrow()
      expect(interrupted).toBe(false)
      expect(manager.isWaitingForBotWork(sessionId)).toBe(false)
      await rm(blocker, { recursive: true, force: true })
    })

    it('recovers a terminal peer interrupted during proof collection', async () => {
      const a = await manager.dispatch({ ...job('A'), level: 'read', acceptance: requirements })
      const b = await manager.dispatch({ ...job('B'), level: 'read' })
      await manager.waitForBotWork(sessionId)
      const count = h.sentMessages.length
      const collecting = Promise.withResolvers<void>()
      const release = Promise.withResolvers<void>()
      const proof = h.bridge.readBotProof!
      h.bridge.readBotProof = async (q) => {
        collecting.resolve()
        await release.promise
        return proof(q)
      }
      const first = finish(a.sessionId!)
      await collecting.promise
      await finish(b.sessionId!)
      const interrupted = await readFile(ledger())
      await new Promise((resolve) => setTimeout(resolve, 30))
      expect(h.sentMessages).toHaveLength(count)
      release.resolve()
      await first
      await h.disposeAll()
      await writeFile(ledger(), interrupted)
      manager = h.makeManager()
      await manager.load()
      await vi.waitFor(() => expect(h.sentMessages).toHaveLength(count + 1))
      expect(h.sentMessages.at(-1)?.text).toContain(a.id)
      expect(h.sentMessages.at(-1)?.text).toContain(b.id)
      expect(
        (await manager.workOf(botId)).find((r) => r.id === a.id)?.acceptance?.proof?.version,
      ).toBe('A')
    })

    it('deduplicates lost admission acknowledgments and never reissues an uncertain claim', async () => {
      await manager.update(botId, { limits: { maxUnattendedRounds: 1 } })
      const { id } = await heldBatch()
      const admissions: string[] = []
      h.bridge.queueBotReport = async (_, key) => {
        admissions.push(key)
        throw new Error('Lost admission acknowledgment')
      }
      await restart()
      await vi.waitFor(() => expect(admissions).toEqual([id]))
      const results = await Promise.all([
        manager.claimBotReport(sessionId, id),
        manager.claimBotReport(sessionId, id),
      ])
      expect(results.filter(Boolean)).toHaveLength(1)
      expect(manager.botReport(sessionId, id, true)).not.toBeNull()
      await restart()
      await restart()
      expect(await manager.claimBotReport(sessionId, id)).toBe(false)
      await new Promise((resolve) => setTimeout(resolve, 40))
      expect(admissions).toEqual([id])
      const state = JSON.parse(await readFile(ledger(), 'utf8'))
      expect(state.reports.rounds[botId]).toBe(1)
      expect(state.reports.members.every((m: { phase: string }) => m.phase === 'uncertain')).toBe(
        true,
      )
    })

    it('reconciles an interrupted report against its stored turn and leaves its card available', async () => {
      const { id, a, b } = await heldBatch()
      expect(await manager.claimBotReport(sessionId, id)).toBe(true)
      const check = vi.fn(async () => ({ delivered: true, reviewed: false }))
      h.bridge.botReportReceipt = check
      const originalCards = h.dispatchCards.length
      const sent = h.sentMessages.length
      await restart()
      await vi.waitFor(() => expect(check).toHaveBeenCalledExactlyOnceWith(sessionId, id))
      await vi.waitFor(() => {
        expect(h.dispatchCards.slice(originalCards)).toEqual(
          expect.arrayContaining([
            expect.objectContaining({ requestId: a.id, status: 'delivered' }),
            expect.objectContaining({ requestId: b.id, status: 'delivered' }),
          ]),
        )
      })
      const pending = JSON.parse(await readFile(ledger(), 'utf8')).reports.members
      expect(pending).toHaveLength(2)
      for (const m of pending) {
        expect(m.deliveredAt).toEqual(expect.any(Number))
        expect(m.reviewedAt).toBeUndefined()
        expect(m.ownerSeenAt).toBeUndefined()
      }
      expect(await manager.claimBotReport(sessionId, id)).toBe(false)
      expect(h.sentMessages).toHaveLength(sent)
    })

    it('drops a stored receipt that returns after the project grant is revoked', async () => {
      const { id, a } = await heldBatch()
      expect(await manager.claimBotReport(sessionId, id)).toBe(true)
      const reading = Promise.withResolvers<void>()
      const receipt = Promise.withResolvers<{ delivered: boolean; reviewed: boolean }>()
      h.bridge.botReportReceipt = () => {
        reading.resolve()
        return receipt.promise
      }
      await restart()
      await reading.promise
      await manager.update(botId, { grants: [] })
      receipt.resolve({ delivered: true, reviewed: true })
      await receipt.promise
      await restart()
      const state = JSON.parse(await readFile(ledger(), 'utf8'))
      const saved = state.reports.members.find((m: { requestId: string }) => m.requestId === a.id)
      expect(saved.phase).toBe('suppressed')
      expect(saved.deliveredAt).toBeUndefined()
      expect(saved.reviewedAt).toBeUndefined()
      expect(await manager.claimBotReport(sessionId, id)).toBe(false)
    })

    it('reconciles an explicit view against the exact stored opening even when the provider never replied', async () => {
      const { id, a, b } = await heldBatch()
      expect(await manager.claimBotReport(sessionId, id)).toBe(true)
      const read = vi.fn(async () => ({ delivered: false, reviewed: false, requestIds: [a.id] }))
      h.bridge.botReportReceipt = read
      await manager.onSessionSeen(sessionId)
      expect(read.mock.calls).toEqual([[sessionId, id]])
      await vi.waitFor(async () => {
        const state = JSON.parse(await readFile(ledger(), 'utf8'))
        const marks = state.reports.members.filter(
          (m: { ownerSeenAt?: number }) => m.ownerSeenAt !== undefined,
        )
        expect(marks.map((m: { requestId: string }) => m.requestId)).toEqual([a.id])
        expect(marks[0].reviewedAt).toBeUndefined()
        expect(marks[0].deliveredAt).toBeUndefined()
        expect(b.id).not.toEqual(a.id)
      })
    })

    it('reserves the full current input when no optional context will fit', async () => {
      const turn = { sessionId, messageId: 'owner-now', text: 'Please keep the original file.' }
      expect(await manager.mainTurnContext(botId, turn, 0)).toBeNull()
      expect(await manager.mainTurnContext(botId, turn, 1)).toBeNull()
      h.bridge.botContextBudget = () => ({ remainingTokens: estimatedTokens(turn.text) })
      expect(await manager.mainTurnContext(botId, turn)).toBeNull()
    })

    it('bounds optional owner references before dropping the owner message identity', async () => {
      const turn = {
        sessionId,
        messageId: 'owner-now',
        text: 'Please keep the original file.',
        references: ['Report.xlsx', '附件'.repeat(4096), 'Chart.md'],
      }
      const packed = await manager.mainTurnContext(botId, turn, 192)
      expect(packed).toContain('owner-now')
      expect(packed).toContain('Report.xlsx')
      expect(estimatedTokens(packed!)).toBeLessThanOrEqual(192)
      expect(packed).not.toContain('附件')
      expect(
        await manager.mainTurnContext(botId, { ...turn, references: ['Report.xlsx'] }, 512),
      ).toContain('Report.xlsx')
    })

    it('keeps visibility, delivery and review separate for the exact report members', async () => {
      const { id, a, b } = await heldBatch()
      expect(await manager.claimBotReport(sessionId, id)).toBe(true)
      manager.botReportSeen('other', [id], [b.id])
      manager.botReportSeen(sessionId, [id], [a.id])
      manager.botReportDelivered(sessionId, id, [b.id])
      const watermark = async (requestId: string) => {
        const state = JSON.parse(await readFile(ledger(), 'utf8'))
        return state.reports.members.find((m: { requestId: string }) => m.requestId === requestId)
      }
      await vi.waitFor(async () => {
        const seen = await watermark(a.id)
        expect(seen.ownerSeenAt).toEqual(expect.any(Number))
        expect(seen.deliveredAt).toBeUndefined()
        expect(seen.reviewedAt).toBeUndefined()
        const delivered = await watermark(b.id)
        expect(delivered.deliveredAt).toEqual(expect.any(Number))
        expect(delivered.ownerSeenAt).toBeUndefined()
        expect(delivered.reviewedAt).toBeUndefined()
      })
      h.bridge.botReportReceipt = vi.fn(async () => ({
        delivered: true,
        reviewed: true,
        requestIds: [b.id],
      }))
      const sent = h.sentMessages.length
      await restart()
      await vi.waitFor(async () => {
        expect((await watermark(b.id)).reviewedAt).toEqual(expect.any(Number))
      })
      expect((await watermark(a.id)).reviewedAt).toBeUndefined()
      expect((await watermark(b.id)).ownerSeenAt).toBeUndefined()
      const pending = await manager.mainTurnContext(botId, {
        sessionId,
        messageId: 'next-owner-message',
        text: 'What is still waiting?',
      })
      expect(pending?.split('Unreviewed background results')[1]).toContain(a.id)
      expect(pending?.split('Unreviewed background results')[1]).not.toContain(b.id)
      h.bridge.botContextBudget = () => ({ remainingTokens: 100 })
      expect(
        await manager.mainTurnContext(botId, {
          sessionId,
          messageId: 'another-owner-message',
          text: 'Keep the Ubuntu instruction in this turn.',
        }),
      ).not.toContain('Unreviewed background results')
      expect(h.sentMessages).toHaveLength(sent)
    })

    it('keeps a restarted report dormant with batching disabled', async () => {
      const { id, a } = await heldBatch()
      expect(await manager.claimBotReport(sessionId, id)).toBe(true)
      const check = vi.fn(async () => ({ delivered: true, reviewed: true }))
      h.bridge.botReportReceipt = check
      await manager.update(botId, { coordination: { enabled: true, batchReports: false } })
      const sent = h.sentMessages.length
      await restart()
      expect(check).not.toHaveBeenCalled()
      expect(
        await manager.mainTurnContext(botId, {
          sessionId,
          messageId: 'next-owner-message',
          text: 'What is still waiting?',
        }),
      ).not.toContain('Unreviewed background results')
      expect((await manager.workOf(botId)).find((r) => r.id === a.id)?.status).toBe('delivered')
      expect(await manager.claimBotReport(sessionId, id)).toBe(false)
      expect(h.sentMessages).toHaveLength(sent)
    })

    it('splits a large completion batch and gives failed work the first available slots', async () => {
      await h.disposeAll()
      manager = h.makeManager({ reportDebounceMs: 60_000 })
      await manager.load()
      const completed = []
      for (let i = 0; i < 8; i++) {
        const request = await manager.dispatch({ ...job(`Job ${i}`), acceptance: requirements })
        completed.push(request)
        await finish(request.sessionId!)
      }
      const failed = await manager.dispatch({ ...job('Failed'), acceptance: requirements })
      await manager.onLocalSessionUpdate({
        sessionId: failed.sessionId!,
        status: 'failed',
        permissionCount: 0,
        lastTurnEndedAt: Date.now(),
        lastTurnReason: 'failed',
        error: 'fixture failure',
      })
      const sent = h.sentMessages.length
      await restart()
      await vi.waitFor(() => expect(h.sentMessages).toHaveLength(sent + 2))
      const [first, second] = h.sentMessages.slice(sent)
      expect(first!.text).toContain(failed.id)
      expect(second!.text).not.toContain(failed.id)
      for (const { id } of completed) {
        expect(Number(first!.text.includes(id)) + Number(second!.text.includes(id))).toBe(1)
      }
    })

    it('persists Stop after transfer even if the waiting turn already ended', async () => {
      const { id } = await heldBatch()
      expect(manager.isWaitingForBotWork(sessionId)).toBe(false)
      await manager.stopWaitingForBotWork(sessionId)
      manager.onMainUserMessage(sessionId)
      await restart()
      expect(manager.botReport(sessionId, id)).toBeNull()
      expect(await manager.claimBotReport(sessionId, id)).toBe(false)
    })

    it('does not resurrect a queued report after revoke, regrant and restart', async () => {
      const { id } = await heldBatch()
      await manager.update(botId, { grants: [] })
      await manager.update(botId, {
        grants: [
          { kind: 'project', hostId: null, path: '/Users/dev/app', name: 'app', level: 'commands' },
        ],
      })
      await restart()
      expect(manager.botReport(sessionId, id)).toBeNull()
    })

    it.each(['owner', 'cancel', 'rework'] as const)(
      'rebuilds a mixed batch after a member changes through %s',
      async (cause) => {
        const { a, b, id } = await heldBatch()
        if (cause === 'owner') {
          h.bridge.botRefOf = (worker) => ({
            botId: worker === b.sessionId ? botId : 'foreign',
            role: 'work',
            requestId: worker === b.sessionId ? b.id : a.id,
          })
        } else if (cause === 'cancel') {
          await manager.cancelRequest(a.id)
        } else {
          await manager.rearmForRework(null, a.sessionId!)
          await manager.onLocalSessionUpdate({
            sessionId: a.sessionId!,
            status: 'failed',
            error: 'late failure',
            permissionCount: 0,
            lastTurnEndedAt: 1,
          })
          expect((await manager.workOf(botId)).find((r) => r.id === a.id)?.status).toBe('running')
        }
        expect(await manager.claimBotReport(sessionId, id)).toBe(true)
        const report = manager.botReport(sessionId, id, true)
        expect(report?.text).toContain(b.id)
        expect(report?.text).not.toContain(a.id)
        expect(report?.from.title).toBe('Plain')
      },
    )

    it('does not charge or replace a batch when its claim fails to persist', async () => {
      const { id } = await heldBatch()
      const blocker = ledger() + '.tmp'
      await mkdir(blocker)
      await expect(manager.claimBotReport(sessionId, id)).rejects.toThrow()
      await rm(blocker, { recursive: true, force: true })
      expect(manager.botReport(sessionId, id)).toBeTruthy()
      await restart()
      expect(await manager.claimBotReport(sessionId, id)).toBe(true)
      expect(JSON.parse(await readFile(ledger(), 'utf8')).reports.rounds[botId]).toBe(1)
    })

    it('honors a charged round after restart until a real user message resets it', async () => {
      await manager.update(botId, { limits: { maxUnattendedRounds: 1 } })
      const send = h.bridge.queueBotReport!
      const { id } = await heldBatch()
      await send(sessionId, id)
      h.bridge.queueBotReport = send
      await restart()
      const count = h.sentMessages.length
      const b = await manager.dispatch({ ...job('B'), acceptance: requirements })
      await finish(b.sessionId!)
      await vi.waitFor(() => expect(h.notices.length).toBeGreaterThan(0))
      expect(h.sentMessages).toHaveLength(count)
      manager.onMainUserMessage(sessionId)
      const c = await manager.dispatch({ ...job('C'), acceptance: requirements })
      await finish(c.sessionId!)
      await vi.waitFor(() => expect(h.sentMessages).toHaveLength(count + 1))
      expect(h.sentMessages.at(-1)?.text).toContain(c.id)
      expect(h.sentMessages.at(-1)?.text).not.toContain(b.id)
    })

    it('restores an unsent attempt on rework rollback and blocks untimed stale failures', async () => {
      const { a, id } = await heldBatch()
      const rearm = await manager.rearmForRework(null, a.sessionId!)
      await manager.onLocalSessionUpdate({
        sessionId: a.sessionId!,
        status: 'failed',
        permissionCount: 0,
        error: 'late',
      })
      expect(manager.botReport(sessionId, id)?.text).not.toContain(a.id)
      await rearm!.rollback()
      await restart()
      expect(manager.botReport(sessionId, id)?.text).toContain(a.id)
    })

    it('keeps a plain peer pinned across the 500-request history limit', async () => {
      const { b, id } = await heldBatch()
      await h.disposeAll()
      const state = JSON.parse(await readFile(ledger(), 'utf8'))
      const original = state.requests.find((r: { id: string }) => r.id === b.id)
      state.requests.push(
        ...Array.from({ length: 505 }, (_, i) => ({
          ...original,
          id: 'later-' + i,
          sessionId: 'other-' + i,
          updatedAt: original.updatedAt + i + 1,
        })),
      )
      await writeFile(ledger(), JSON.stringify(state))
      manager = h.makeManager()
      await manager.load()
      const another = await manager.dispatch({ ...job('New'), acceptance: requirements })
      await manager.cancelRequest(another.id)
      await restart()
      expect(manager.botReport(sessionId, id)?.text).toContain(b.id)
    })

    it('keeps legacy after and non-Codex reports outside the durable queue', async () => {
      const accepted: string[] = []
      h.bridge.queueBotReport = async (_, id) => {
        accepted.push(id)
      }
      const a = await manager.dispatch(job('A'))
      const b = await manager.dispatch({ ...job('B'), after: a.id })
      await finish(a.sessionId!)
      await vi.waitFor(() => expect(b.sessionId).toBeTruthy())
      await finish(b.sessionId!)
      h.bridge.personalCodexChat = () => false
      const park = (h.bridge.parkBotTurn = vi.fn(async () => {}))
      const c = await manager.dispatch({ ...job('C'), acceptance: requirements })
      await expect(manager.waitForBotWork(sessionId)).rejects.toThrow('This chat cannot wait')
      expect(park).not.toHaveBeenCalled()
      await finish(c.sessionId!)
      await vi.waitFor(() =>
        expect(h.sentMessages.some((row) => row.text.includes(c.id))).toBe(true),
      )
      expect(accepted).toEqual([])
      expect(JSON.parse(await readFile(ledger(), 'utf8')).reports).toBeUndefined()
    })

    it('does not restore an obsolete batch on rollback after Stop or a peer claim', async () => {
      const { a, id } = await heldBatch()
      const rearm = await manager.rearmForRework(null, a.sessionId!)
      expect(await manager.claimBotReport(sessionId, id)).toBe(true)
      manager.botReportSent(sessionId, id)
      await rearm!.rollback()
      expect(await manager.claimBotReport(sessionId, id)).toBe(false)
      const next = await heldBatch()
      const interrupted = await manager.rearmForRework(null, next.a.sessionId!)
      await manager.stopWaitingForBotWork(sessionId)
      await interrupted!.rollback()
      expect(await manager.claimBotReport(sessionId, next.id)).toBe(false)
    })

    it('does not replay a delivered report when the runtime write lags', async () => {
      const a = await manager.dispatch({ ...job(), acceptance: requirements })
      await manager.waitForBotWork(sessionId)
      const stale = await readFile(runtime())
      const count = h.sentMessages.length
      await finish(a.sessionId!)
      await vi.waitFor(() => expect(h.sentMessages).toHaveLength(count + 1))
      await writeFile(runtime(), stale)
      await restart()
      await new Promise((resolve) => setTimeout(resolve, 80))
      expect(h.sentMessages).toHaveLength(count + 1)
    })

    it('recovers a report if admission failed before the host crashed', async () => {
      const a = await manager.dispatch({ ...job(), acceptance: requirements })
      await manager.waitForBotWork(sessionId)
      const send = h.bridge.queueBotReport!
      let refused = false
      h.bridge.queueBotReport = async () => {
        refused = true
        throw new Error('Chat queue unavailable')
      }
      const count = h.sentMessages.length
      await finish(a.sessionId!)
      await vi.waitFor(() => expect(refused).toBe(true))
      h.bridge.queueBotReport = send
      await restart()
      await vi.waitFor(() => expect(h.sentMessages).toHaveLength(count + 1))
      expect(h.sentMessages.at(-1)?.text).toContain(a.id)
    })

    it('keeps a stopped attempt silent after the next user message', async () => {
      const a = await manager.dispatch({ ...job(), acceptance: requirements })
      await manager.waitForBotWork(sessionId)
      await manager.stopWaitingForBotWork(sessionId)
      manager.onMainUserMessage(sessionId)
      const count = h.sentMessages.length
      await finish(a.sessionId!)
      await new Promise((resolve) => setTimeout(resolve, 80))
      expect(h.sentMessages).toHaveLength(count)
    })
  })

  it('parks only for authorized live work and persists one batch across a restart', async () => {
    const park = (h.bridge.parkBotTurn = vi.fn(async () => {}))
    await manager.update(botId, { coordination: { enabled: true, batchReports: true } })
    await expect(manager.waitForBotWork(sessionId)).rejects.toThrow()
    const a = await manager.dispatch({ ...job('A'), acceptance: requirements })
    const b = await manager.dispatch({ ...job('B'), acceptance: requirements })
    await manager.dispatch({ ...job('Draft'), after: a.id, afterRequirement: 'accepted' })
    await expect(manager.waitForBotWork('other')).rejects.toThrow()
    expect(park).not.toHaveBeenCalled()
    await manager.waitForBotWork(sessionId)
    await expect(manager.waitForBotWork(sessionId)).rejects.toThrow()
    expect(park).toHaveBeenCalledExactlyOnceWith(sessionId)
    const count = h.sentMessages.length
    await finish(a.sessionId!)
    await h.disposeAll()
    // Simulate a crash after the ledger write but before the pending report was saved.
    const file = path.join(dir, 'state', 'bots-runtime.json')
    const runtime = JSON.parse(await readFile(file, 'utf8'))
    await writeFile(file, JSON.stringify({ ...runtime, pendingReports: {} }))
    h.bridge.workState = () => ({
      status: 'running',
      permissionCount: 0,
      workPending: true,
      lastTurnEndedAt: null,
      error: null,
    })
    manager = h.makeManager()
    await manager.load()
    expect(manager.isWaitingForBotWork(sessionId)).toBe(true)
    await new Promise((resolve) => setTimeout(resolve, 35))
    expect(h.sentMessages).toHaveLength(count)
    const worker = (await manager.workOf(botId)).find((r) => r.id === b.id)!.sessionId!
    expect(worker).toBeTruthy()
    await finish(worker)
    await vi.waitFor(() => expect(h.sentMessages).toHaveLength(count + 1))
    expect(manager.isWaitingForBotWork(sessionId)).toBe(false)
    expect(h.sentMessages.at(-1)?.text).toContain(a.id)
    expect(h.sentMessages.at(-1)?.text).toContain(b.id)
    await finish(worker)
    await h.disposeAll()
    manager = h.makeManager()
    await manager.load()
    expect(manager.isWaitingForBotWork(sessionId)).toBe(false)
    await new Promise((resolve) => setTimeout(resolve, 35))
    expect(h.sentMessages).toHaveLength(count + 1)
  })

  it('does not park for a disabled policy, revoked access or a failed interruption', async () => {
    const park = (h.bridge.parkBotTurn = vi.fn(async () => {
      throw new Error('unsupported')
    }))
    await manager.update(botId, { coordination: { enabled: true, batchReports: false } })
    await manager.dispatch({ ...job(), acceptance: requirements })
    await expect(manager.waitForBotWork(sessionId)).rejects.toThrow()
    expect(park).not.toHaveBeenCalled()
    await manager.update(botId, { coordination: { enabled: true, batchReports: true } })
    await expect(manager.waitForBotWork(sessionId)).rejects.toThrow('unsupported')
    expect(manager.isWaitingForBotWork(sessionId)).toBe(false)
    await manager.update(botId, { grants: [] })
    await expect(manager.waitForBotWork(sessionId)).rejects.toThrow()
    expect(park).toHaveBeenCalledOnce()
  })

  it('keeps a manual stop across restart without suppressing a subsequent user turn', async () => {
    h.bridge.parkBotTurn = async () => {}
    await manager.update(botId, { coordination: { enabled: true, batchReports: true } })
    const a = await manager.dispatch({ ...job(), acceptance: requirements })
    await manager.waitForBotWork(sessionId)
    manager.stopWaitingForBotWork(sessionId)
    expect(manager.isWaitingForBotWork(sessionId)).toBe(false)
    const count = h.sentMessages.length
    await h.disposeAll()
    h.bridge.workState = () => ({
      status: 'running',
      permissionCount: 0,
      workPending: true,
      lastTurnEndedAt: null,
      error: null,
    })
    manager = h.makeManager()
    await manager.load()
    await finish(a.sessionId!)
    await new Promise((resolve) => setTimeout(resolve, 35))
    expect(h.sentMessages).toHaveLength(count)
    manager.onMainUserMessage(sessionId)
    const b = await manager.dispatch({ ...job('B'), acceptance: requirements })
    await manager.waitForBotWork(sessionId)
    manager.onMainUserMessage(sessionId)
    expect(manager.isWaitingForBotWork(sessionId)).toBe(false)
    await finish(b.sessionId!)
    await vi.waitFor(() => expect(h.sentMessages).toHaveLength(count + 1))
  })

  it('keeps a manual stop until overlapping replies have both settled across restart', async () => {
    h.bridge.parkBotTurn = async () => {}
    await manager.update(botId, {
      coordination: { enabled: true, batchReports: true },
      limits: { maxConcurrent: 2 },
    })
    const a = await manager.dispatch({ ...job('A'), level: 'read', acceptance: requirements })
    const b = await manager.dispatch({ ...job('B'), level: 'read', acceptance: requirements })
    await manager.waitForBotWork(sessionId)
    manager.stopWaitingForBotWork(sessionId)
    const count = h.sentMessages.length
    const reading = Promise.withResolvers<void>()
    const reply = Promise.withResolvers<string>()
    h.bridge.readLatestReply = async (id) => {
      if (id !== a.sessionId) return 'B finished'
      reading.resolve()
      return reply.promise
    }
    const first = finish(a.sessionId!)
    await reading.promise
    await finish(b.sessionId!)
    reply.resolve('A finished')
    await first
    await h.disposeAll()
    manager = h.makeManager()
    await manager.load()
    await new Promise((resolve) => setTimeout(resolve, 35))
    expect(h.sentMessages).toHaveLength(count)
  })

  it('honors Stop while a restored batch is delivering to another chat', async () => {
    h.bridge.parkBotTurn = async () => {}
    await manager.update(botId, {
      coordination: { enabled: true, batchReports: true },
      limits: { maxConcurrent: 2 },
    })
    const sibling = await manager.openSiblingChat({
      callerSessionId: sessionId,
      title: 'Check',
      brief: 'Verify the rollout',
      startTurn: false,
    })
    await h.disposeAll()
    manager = h.makeManager({ reportDebounceMs: 60_000 })
    await manager.load()
    for (const id of [sessionId, sibling.sessionId]) {
      const r = await manager.dispatch({
        ...job(),
        source: { kind: 'main', sessionId: id },
        level: 'read',
        acceptance: requirements,
      })
      await manager.waitForBotWork(id)
      await finish(r.sessionId!)
    }
    await h.disposeAll()
    const send = h.bridge.sendMessage
    h.bridge.sendMessage = async (id, content, options) => {
      if (id === sibling.sessionId) manager.stopWaitingForBotWork(sessionId)
      await send(id, content, options)
    }
    const count = h.sentMessages.length
    manager = h.makeManager()
    await manager.load()
    await vi.waitFor(() => expect(h.sentMessages.length).toBeGreaterThan(count))
    expect(h.sentMessages.slice(count).map((m) => m.sessionId)).toEqual([sibling.sessionId])
  })

  it.each([false, true])(
    'routes a worker question once during a wait (stopped %s)',
    async (stopped) => {
      h.bridge.parkBotTurn = async () => {}
      h.bridge.addBotWorkRequestEntry = vi.fn(async () => 'entry')
      await manager.update(botId, { coordination: { enabled: true, batchReports: true } })
      const a = await manager.dispatch({ ...job(), acceptance: requirements })
      await manager.waitForBotWork(sessionId)
      if (stopped) manager.stopWaitingForBotWork(sessionId)
      const snapshot: Parameters<BotManager['onWorkPermissionRequested']>[0] = {
        botId,
        workSessionId: a.sessionId!,
        requestId: 'question',
        toolEntryId: 'check',
        toolTitle: 'Check version',
        toolKind: 'read',
        agentId: a.agentId,
        hostId: null,
        hostName: 'Local',
        projectPath: a.projectPath,
        locations: [],
        requiresUser: false,
        reason: 'question',
        permission: {
          requestId: 'question',
          options: [],
          risk: 'risky',
          questions: [
            {
              header: 'Version',
              question: 'Which tag?',
              secret: false,
              allowsText: true,
              multiSelect: false,
              options: [],
            },
          ],
        },
      }
      await manager.onWorkPermissionRequested(snapshot)
      await manager.onWorkPermissionRequested(snapshot)
      expect(manager.isWaitingForBotWork(sessionId)).toBe(false)
      expect(h.workReports).toHaveLength(stopped ? 0 : 1)
      expect(h.bridge.addBotWorkRequestEntry).toHaveBeenCalledTimes(stopped ? 1 : 0)
      await expect(manager.waitForBotWork(sessionId)).rejects.toThrow()
      if (stopped) {
        const count = h.sentMessages.length
        await finish(a.sessionId!)
        await new Promise((resolve) => setTimeout(resolve, 35))
        expect(h.sentMessages).toHaveLength(count)
      }
    },
  )

  it('holds a terminal report until the second proof is durable and the interruption acknowledged', async () => {
    const acknowledged = Promise.withResolvers<void>()
    h.bridge.parkBotTurn = () => acknowledged.promise
    await manager.update(botId, {
      coordination: { enabled: true, batchReports: true },
      limits: { maxConcurrent: 3 },
    })
    const a = await manager.dispatch({ ...job('Checked'), level: 'read', acceptance: requirements })
    const b = await manager.dispatch({ ...job('Plain'), level: 'read' })
    const count = h.sentMessages.length
    const parked = manager.waitForBotWork(sessionId)
    const proof = Promise.withResolvers<void>()
    const read = h.bridge.readBotProof!
    h.bridge.readBotProof = async (query) => {
      await proof.promise
      return read(query)
    }
    const finalizing = finish(a.sessionId!)
    await finish(b.sessionId!)
    await new Promise((resolve) => setTimeout(resolve, 35))
    expect(h.sentMessages).toHaveLength(count)
    acknowledged.resolve()
    await parked
    await new Promise((resolve) => setTimeout(resolve, 35))
    expect(h.sentMessages).toHaveLength(count)
    proof.resolve()
    await finalizing
    await vi.waitFor(() => expect(h.sentMessages).toHaveLength(count + 1))
    expect(h.sentMessages.at(-1)?.text).toContain(a.id)
    expect(h.sentMessages.at(-1)?.text).toContain(b.id)
    expect(manager.isWaitingForBotWork(sessionId)).toBe(false)
  })

  it.each(['cancel', 'disable', 'pause'])(
    'releases a parked batch on %s without a timer wake',
    async (action) => {
      h.bridge.parkBotTurn = async () => {}
      await manager.update(botId, { coordination: { enabled: true, batchReports: true } })
      const r = await manager.dispatch({ ...job(), acceptance: requirements })
      const count = h.sentMessages.length
      await manager.waitForBotWork(sessionId)
      if (action === 'cancel') await manager.cancelRequest(r.id)
      if (action === 'disable') await manager.update(botId, { coordination: { enabled: false } })
      if (action === 'pause') await manager.setPaused(botId, true)
      expect(manager.isWaitingForBotWork(sessionId)).toBe(false)
      expect(h.sentMessages).toHaveLength(count)
      await finish(r.sessionId!)
      if (action === 'disable') {
        await vi.waitFor(() => expect(h.sentMessages).toHaveLength(count + 1))
        expect(h.sentMessages.at(-1)?.text).not.toContain('review_bot_work')
      } else {
        await new Promise((resolve) => setTimeout(resolve, 35))
        expect(h.sentMessages).toHaveLength(count)
      }
    },
  )

  it('claims a just-finished pending batch once and refuses a replay after delivery', async () => {
    const hold = Promise.withResolvers<void>()
    h.bridge.parkBotTurn = () => hold.promise
    await manager.update(botId, { coordination: { enabled: true, batchReports: true } })
    const a = await manager.dispatch({ ...job(), acceptance: requirements })
    const count = h.sentMessages.length
    await finish(a.sessionId!)
    await Promise.all([
      manager.waitForBotWork(sessionId),
      new Promise<void>((resolve) => setTimeout(resolve, 35)).then(() => {
        hold.resolve()
        expect(h.sentMessages).toHaveLength(count)
      }),
    ])
    await vi.waitFor(() => expect(h.sentMessages).toHaveLength(count + 1))
    await expect(manager.waitForBotWork(sessionId)).rejects.toThrow()
  })

  it('includes failures in one wake and respects the unattended round limit', async () => {
    h.bridge.parkBotTurn = async () => {}
    await manager.update(botId, {
      coordination: { enabled: true, batchReports: true },
      limits: { maxUnattendedRounds: 1, maxConcurrent: 3 },
    })
    const a = await manager.dispatch({ ...job('A'), level: 'read', acceptance: requirements })
    const b = await manager.dispatch({ ...job('B'), level: 'read', acceptance: requirements })
    const count = h.sentMessages.length
    await manager.waitForBotWork(sessionId)
    await manager.onLocalSessionUpdate({
      sessionId: a.sessionId!,
      status: 'failed',
      permissionCount: 0,
      error: 'Check failed',
    })
    await new Promise((resolve) => setTimeout(resolve, 35))
    expect(h.sentMessages).toHaveLength(count)
    await finish(b.sessionId!)
    await vi.waitFor(() => expect(h.sentMessages).toHaveLength(count + 1))
    expect(h.sentMessages.at(-1)?.text).toContain('Check failed')
    expect(h.sentMessages.at(-1)?.text).toContain(b.id)
    const c = await manager.dispatch({ ...job('C'), level: 'read', acceptance: requirements })
    await manager.waitForBotWork(sessionId)
    await finish(c.sessionId!)
    await vi.waitFor(() => expect(manager.isWaitingForBotWork(sessionId)).toBe(false))
    expect(h.sentMessages).toHaveLength(count + 1)
    expect(h.notices).toHaveLength(1)
  })

  it('batches independent delivery reports without waiting for the dependent draft', async () => {
    await manager.update(botId, { coordination: { enabled: true, batchReports: true } })
    const a = await manager.dispatch({ ...job('A'), acceptance: requirements })
    const b = await manager.dispatch({ ...job('B'), acceptance: requirements })
    const draft = await manager.dispatch({
      ...job('Draft'),
      after: a.id,
      afterRequirement: 'accepted',
    })
    const count = h.sentMessages.length
    await finish(a.sessionId!)
    await new Promise((resolve) => setTimeout(resolve, 35))
    expect(h.sentMessages).toHaveLength(count)
    await finish(b.sessionId!)
    await vi.waitFor(() => expect(h.sentMessages).toHaveLength(count + 1))
    expect(h.sentMessages.at(-1)?.text).toContain(a.id)
    expect(h.sentMessages.at(-1)?.text).toContain(b.id)
    expect(draft.sessionId).toBeNull()
  })

  it('honors the stored maximum wait for a partial batch without waking for an empty one', async () => {
    const policy = { enabled: true, batchReports: true, batchMinutes: 15 }
    await expect(
      manager.update(botId, { coordination: { ...policy, batchMinutes: -1 } }),
    ).rejects.toThrow()
    await manager.update(botId, { coordination: policy })
    await h.disposeAll()
    let now = Date.now()
    manager = h.makeManager({ now: () => now, reportDebounceMs: 20 })
    await manager.load()
    const a = await manager.dispatch({ ...job('A'), acceptance: requirements })
    const b = await manager.dispatch({ ...job('B'), acceptance: requirements })
    const count = h.sentMessages.length
    await finish(a.sessionId!)
    now += 15 * 60_000 - 150
    await new Promise((resolve) => setTimeout(resolve, 60))
    expect(h.sentMessages).toHaveLength(count)
    now += 150
    await vi.waitFor(() => expect(h.sentMessages).toHaveLength(count + 1))
    expect(h.sentMessages.at(-1)?.text).toContain(a.id)
    expect(h.sentMessages.at(-1)?.text).not.toContain(b.id)
    await finish(b.sessionId!)
    await vi.waitFor(() => expect(h.sentMessages).toHaveLength(count + 2))
    expect(h.sentMessages.at(-1)?.text).toContain(b.id)
    expect(h.sentMessages.at(-1)?.text).not.toContain(a.id)
  })

  async function specialistFixture(overrides: Partial<BotManagerDeps> = {}) {
    await h.disposeAll()
    let opening = 'ask-1'
    const original = 'Please give compatibility review to a permanent specialist.'
    h.bridge.ownerInput = (id) =>
      id === sessionId && opening ? { sessionId, messageId: opening, text: original } : undefined
    const deps: Partial<BotManagerDeps> = {
      agentOptions: (agentId) => ({
        agentId,
        config: [
          {
            id: 'model',
            name: 'Model',
            category: 'model',
            type: 'select',
            value: 'model-a',
            choices: [{ name: 'Model A', value: 'model-a' }],
          },
        ],
        levels: {},
        remembered: {},
        observedAt: Date.now(),
      }),
      ...overrides,
    }
    manager = h.makeManager(deps)
    await manager.load()
    await manager.update(botId, { coordination: { enabled: true }, chatLevel: 'commands' })
    const item = (await manager.items(botId, { kind: 'create', title: 'Review compatibility' }))
      .item!
    const policy = {
      categories: ['Compatibility'],
      projects: [{ hostId: null, projectPath: '/Users/dev/app' }],
      agentId: 'codex',
      model: 'model-a',
      tools: 'none',
      maxRoles: 2,
      maxConcurrent: 1,
      maxDaily: 2,
      timeLimitMinutes: 15,
    } as const
    const assignment = {
      category: 'Compatibility',
      responsibility: 'Review compatibility',
      ownerQuote: original,
      task: 'Compare the provided results.',
      expected: 'List any incompatibilities.',
      project: null,
      itemId: item.id,
      itemRevision: item.revision,
    }
    const grant = async () =>
      manager.delegation({
        action: 'save',
        botId,
        revision: (await manager.get(botId)).delegation!.revision,
        policy: { ...policy, projects: [...policy.projects], categories: [...policy.categories] },
      })
    return {
      grant,
      assignment,
      next: (id: string) => {
        opening = id
      },
      restart: async () => {
        await h.disposeAll()
        manager = h.makeManager(deps)
        await manager.load()
      },
    }
  }

  it('keeps a specialist delivery that settles before dispatch returns across restart', async () => {
    const { assignment, restart } = await specialistFixture()
    const dispatch = manager.dispatch.bind(manager)
    vi.spyOn(manager, 'dispatch').mockImplementationOnce(async (params) => {
      const started = await dispatch(params)
      await finish(started.sessionId!)
      const delivered = (await manager.list()).requests.find((r) => r.id === started.id)!
      expect(delivered.status).toBe('delivered')
      return delivered
    })
    const receipt = await manager.assignSpecialist(botId, sessionId, assignment)
    expect(receipt).toMatchObject({ kind: 'assigned', status: 'completed' })
    if (receipt.kind !== 'assigned') throw Error('Expected a completed assignment')
    await restart()
    expect(await manager.assignSpecialist(botId, sessionId, assignment)).toMatchObject({
      kind: 'assigned',
      handoffId: receipt.handoffId,
      status: 'completed',
    })
    expect((await manager.list()).requests.filter((r) => r.botId === receipt.botId)).toHaveLength(1)
  })

  it('automatically assigns a private specialist and remembers an explicit revocation', async () => {
    const { assignment, next, restart } = await specialistFixture()
    const view = (await manager.get(botId)).delegation!
    expect(view.automatic).toBe(true)
    const first = await manager.assignSpecialist(botId, sessionId, assignment)
    if (first.kind !== 'assigned') throw Error('Expected a default assignment')
    const specialist = await manager.get(first.botId)
    expect(specialist).toMatchObject({
      agentId: 'claude-code',
      model: 'model-a',
      grants: [],
      chatLevel: 'read',
    })
    expect(specialist.coordination?.enabled).not.toBe(true)
    const request = (await manager.list()).requests.find((r) => r.botId === first.botId)!
    expect(request).toMatchObject({ workspace: true, level: 'commands' })
    await finish(request.sessionId!)
    const current = (await manager.get(botId)).delegation!
    await manager.delegation({ action: 'clear', botId, revision: current.revision })
    await restart()
    const stopped = (await manager.get(botId)).delegation!
    expect(stopped.automatic).toBe(false)
    next('ask-2')
    expect(await manager.assignSpecialist(botId, sessionId, assignment)).toMatchObject({
      kind: 'approval',
    })
    await manager.delegation({ action: 'automatic', botId, revision: stopped.revision })
    await restart()
    expect((await manager.get(botId)).delegation?.automatic).toBe(true)
    expect(await manager.assignSpecialist(botId, sessionId, assignment)).toMatchObject({
      kind: 'assigned',
      botId: first.botId,
    })
  })

  it.each([
    'claude-code~second',
    'codex',
    'deepseek',
    'pi',
    'cline',
    'opencode',
    'gemini',
  ] as const)(
    'binds automatic work to the owner account and permission ceiling on %s',
    async (agentId) => {
      const { assignment, restart } = await specialistFixture()
      await manager.update(botId, { agentId, model: 'model-a' })
      const pair = { agentId, model: 'model-a' }
      expect((await manager.get(botId)).delegation?.automaticModel).toEqual(pair)
      const job = await manager.assignSpecialist(botId, sessionId, assignment)
      if (job.kind !== 'assigned') throw Error('Expected an automatic assignment')
      expect(await manager.get(job.botId)).toMatchObject({
        ...pair,
        grants: [],
        chatLevel: 'read',
        specialistOf: botId,
      })
      expect(h.bridge.createWorkSession).toHaveBeenCalledWith(
        expect.objectContaining({
          ...pair,
          level: 'commands',
          registerProject: false,
          bot: expect.objectContaining({
            role: 'work',
            sourceKind: 'handoff',
            coordinated: true,
            boundModel: true,
          }),
        }),
      )
      await restart()
      expect(await manager.assignSpecialist(botId, sessionId, assignment)).toMatchObject({
        kind: 'assigned',
        handoffId: job.handoffId,
        botId: job.botId,
      })
      expect(h.bridge.createWorkSession).toHaveBeenCalledTimes(1)
    },
  )

  it('keeps a specialist without a model selector on its native default and rejects arbitrary models', async () => {
    const { assignment } = await specialistFixture({
      agentOptions: (agentId) => ({
        agentId,
        config: [],
        remembered: {},
        levels: {},
        observedAt: 1,
      }),
    })
    await manager.update(botId, { agentId: 'gemini', model: null })
    expect((await manager.get(botId)).delegation?.automaticModel).toEqual({
      agentId: 'gemini',
      model: null,
    })
    await expect(
      manager.assignSpecialist(botId, sessionId, {
        ...assignment,
        agentId: 'gemini',
        model: 'not-a-model',
      }),
    ).rejects.toThrow()
    expect(h.bridge.createWorkSession).not.toHaveBeenCalled()
    const job = await manager.assignSpecialist(botId, sessionId, assignment)
    if (job.kind !== 'assigned') throw Error('Expected an automatic assignment')
    expect(await manager.get(job.botId)).toMatchObject({ agentId: 'gemini', model: null })
    expect(h.bridge.createWorkSession).toHaveBeenCalledWith(
      expect.objectContaining({ agentId: 'gemini', model: null, level: 'commands' }),
    )
  })

  it('does not switch a new specialist to a native account after a provider is unbound', async () => {
    const { assignment } = await specialistFixture({
      agentOptions: () => null,
      providerConfig: () => ({
        bindings: [],
        defaultSelection: { kind: 'provider', providerId: 'removed', model: 'vendor/review' },
      }),
    })
    await expect(manager.assignSpecialist(botId, sessionId, assignment)).rejects.toThrow(
      /no longer available/,
    )
    expect(h.bridge.createWorkSession).not.toHaveBeenCalled()
  })

  it('keeps a native main chat on its account after the host default changes to an API', async () => {
    const providerId = 'new-default'
    const model = 'vendor/review'
    const { assignment } = await specialistFixture({
      ownerSelection: () => ({ kind: 'official' }),
      providerConfig: () => ({
        bindings: [{ providerId }],
        defaultSelection: { kind: 'provider', providerId, model },
      }),
      provider: () => ({
        endpoints: { anthropic: 'https://model.example.test' },
        models: [{ id: model, enabled: true, source: 'custom', contextWindow: null, price: null }],
      }),
    })
    await manager.assignSpecialist(botId, sessionId, assignment)
    expect(h.bridge.createWorkSession).toHaveBeenCalledWith(
      expect.objectContaining({ agentId: 'claude-code', model: 'model-a' }),
    )
  })

  it('uses the model API selected by the main chat when the host has no default', async () => {
    const providerId = 'secondary'
    const model = 'vendor/review'
    const value = encodeProviderModelChoice(providerId, model)
    const { assignment } = await specialistFixture({
      ownerSelection: (id, agent) =>
        id === sessionId && agent === 'claude-code'
          ? { kind: 'provider', providerId, model }
          : undefined,
      providerConfig: () => ({ bindings: [{ providerId, mainModel: model }] }),
      provider: () => ({
        endpoints: { anthropic: 'https://model.example.test' },
        models: [{ id: model, enabled: true, source: 'custom', contextWindow: null, price: null }],
      }),
    })
    expect((await manager.get(botId)).delegation?.automaticModel).toEqual({
      agentId: 'claude-code',
      model: value,
    })
    await manager.assignSpecialist(botId, sessionId, assignment)
    expect(h.bridge.createWorkSession).toHaveBeenCalledWith(
      expect.objectContaining({ agentId: 'claude-code', model: value }),
    )
  })

  it('pins the specialist to the owner model API and refuses a removed model or binding', async () => {
    const providerId = 'reports/api'
    const model = 'vendor/review'
    const value = encodeProviderModelChoice(providerId, model)
    let bound = true
    let enabled = true
    const { assignment, next, restart } = await specialistFixture({
      providerConfig: (id) => ({
        bindings: id === 'claude-code' && bound ? [{ providerId }] : [],
        defaultSelection: { kind: 'provider', providerId, model },
      }),
      provider: (id) =>
        id === providerId
          ? {
              endpoints: { anthropic: 'https://model.example.test' },
              models: [{ id: model, enabled, source: 'custom', contextWindow: null, price: null }],
            }
          : null,
    })
    expect((await manager.get(botId)).delegation?.automaticModel).toEqual({
      agentId: 'claude-code',
      model: value,
    })
    const job = await manager.assignSpecialist(botId, sessionId, assignment)
    if (job.kind !== 'assigned') throw Error('Expected the configured provider')
    expect(h.bridge.createWorkSession).toHaveBeenCalledWith(
      expect.objectContaining({ agentId: 'claude-code', model: value }),
    )
    const request = (await manager.list()).requests.find((r) => r.botId === job.botId)!
    await finish(request.sessionId!)
    await restart()
    next('ask-2')
    enabled = false
    expect((await manager.get(botId)).delegation?.automaticModel).toBeUndefined()
    await expect(manager.assignSpecialist(botId, sessionId, assignment)).rejects.toThrow()
    enabled = true
    bound = false
    await expect(manager.assignSpecialist(botId, sessionId, assignment)).rejects.toThrow()
    expect(h.bridge.createWorkSession).toHaveBeenCalledTimes(1)
  })

  it('follows the current Bot for new automatic work on a reused role without granting the shell access', async () => {
    const { assignment, next, restart } = await specialistFixture()
    const job = await manager.assignSpecialist(botId, sessionId, assignment)
    if (job.kind !== 'assigned') throw Error('Expected automatic work')
    const work = (await manager.list()).requests.find((r) => r.botId === job.botId)!
    expect(work.level).toBe('commands')
    await finish(work.sessionId!)
    await restart()
    next('another-owner-turn')
    await manager.update(botId, {
      agentId: 'codex',
      model: 'model-a',
      effort: 'high',
      chatLevel: 'write',
    })
    const again = await manager.assignSpecialist(botId, sessionId, assignment)
    expect(again).toMatchObject({ kind: 'assigned', botId: job.botId })
    const started = vi.mocked(h.bridge.createWorkSession).mock.calls.at(-1)![0]
    expect(started).toMatchObject({
      agentId: 'codex',
      model: 'model-a',
      effort: 'high',
      level: 'write',
      registerProject: false,
      bot: { boundModel: true, coordinated: true, role: 'work' },
    })
    expect(started.bot.specialist).toBeUndefined()
    expect(await manager.get(job.botId)).toMatchObject({ grants: [], chatLevel: 'read' })
    expect(h.bridge.createWorkSession).toHaveBeenCalledTimes(2)
  })

  it('keeps a custom specialist model on its chosen agent across restarts', async () => {
    const { grant, assignment, restart } = await specialistFixture()
    const view = (await grant()).delegation!
    const pair = { agentId: 'deepseek~reports', model: 'model-a' } as const
    await manager.delegation({
      botId,
      action: 'save',
      revision: view.revision,
      policy: { ...view.policy!, ...pair },
    })
    await restart()
    expect((await manager.get(botId)).delegation?.policy).toMatchObject(pair)
    await expect(
      manager.assignSpecialist(botId, sessionId, { ...assignment, ...pair, model: 'gone' }),
    ).rejects.toThrow()
    expect(h.bridge.createWorkSession).not.toHaveBeenCalled()
    const job = await manager.assignSpecialist(botId, sessionId, assignment)
    if (job.kind !== 'assigned') throw Error('Expected a custom assignment')
    expect(await manager.get(job.botId)).toMatchObject({ ...pair, grants: [], chatLevel: 'read' })
  })

  it('admits independent simultaneous specialist roles within one grant exactly once', async () => {
    const { grant, assignment, restart } = await specialistFixture()
    const view = (await grant()).delegation!
    await manager.delegation({
      botId,
      action: 'save',
      revision: view.revision,
      policy: { ...view.policy!, categories: ['Compatibility', 'Release'], maxConcurrent: 2 },
    })
    const other = { ...assignment, category: 'Release', responsibility: 'Review release notes' }
    const send = () =>
      Promise.all([
        manager.assignSpecialist(botId, sessionId, assignment),
        manager.assignSpecialist(botId, sessionId, other),
      ])
    const [a, b] = await send()
    if (a.kind !== 'assigned' || b.kind !== 'assigned') throw Error('Expected two assignments')
    expect(a.botId).not.toBe(b.botId)
    expect(a.handoffId).not.toBe(b.handoffId)
    expect((await manager.list()).bots).toHaveLength(3)
    expect((await manager.get(botId)).delegation).toMatchObject({ today: 2, active: 2 })
    const ids = [a.handoffId, b.handoffId]
    await restart()
    const repeated = await send()
    expect(repeated.map((r) => r.kind === 'assigned' && r.handoffId)).toEqual(ids)
    expect((await manager.get(botId)).delegation?.roles).toHaveLength(2)
    expect(h.bridge.createWorkSession).toHaveBeenCalledTimes(2)
  })

  it.each([
    { maxConcurrent: 1, maxDaily: 2, error: 'concurrency limit' },
    { maxConcurrent: 2, maxDaily: 1, error: 'daily delegation budget' },
  ])(
    'counts concurrent specialist reservations before creating a Bot ($error)',
    async ({ maxConcurrent, maxDaily, error }) => {
      const { grant, assignment, restart } = await specialistFixture()
      const view = (await grant()).delegation!
      await manager.delegation({
        botId,
        action: 'save',
        revision: view.revision,
        policy: { ...view.policy!, maxConcurrent, maxDaily },
      })
      const results = await Promise.allSettled(
        ['Review compatibility', 'Review release notes'].map((responsibility) =>
          manager.assignSpecialist(botId, sessionId, { ...assignment, responsibility }),
        ),
      )
      expect(results.filter((r) => r.status === 'fulfilled')).toHaveLength(1)
      const denied = results.find((r) => r.status === 'rejected')
      expect(denied?.reason).toMatchObject({
        code: 'conflict',
        message: expect.stringContaining(error),
      })
      await restart()
      expect((await manager.list()).bots).toHaveLength(2)
      expect((await manager.get(botId)).delegation?.roles).toHaveLength(1)
      expect(h.bridge.createWorkSession).toHaveBeenCalledTimes(1)
    },
  )

  it('invalidates a pending specialist assignment when the same grant is cleared and restored', async () => {
    const { grant, assignment, restart } = await specialistFixture()
    await grant()
    const send = manager.handoff.bind(manager)
    const pause = vi.spyOn(manager, 'handoff').mockImplementationOnce(async (params) => {
      const { revision } = (await manager.get(botId)).delegation!
      await manager.delegation({ botId, revision, action: 'clear' })
      await grant()
      return send(params)
    })
    await expect(manager.assignSpecialist(botId, sessionId, assignment)).rejects.toThrow(
      'changed the delegation',
    )
    expect(pause).toHaveBeenCalledTimes(1)
    expect(h.bridge.createWorkSession).not.toHaveBeenCalled()
    pause.mockRestore()
    await restart()
    const fresh = await manager.assignSpecialist(botId, sessionId, assignment)
    expect(fresh).toMatchObject({ kind: 'assigned', reused: true })
    expect((await manager.list()).bots).toHaveLength(2)
    expect(h.bridge.createWorkSession).toHaveBeenCalledTimes(1)
  })

  it('continues a specialist by its public handoff receipt only in the original item', async () => {
    const { grant, assignment, next, restart } = await specialistFixture()
    await grant()
    let sequence = 0
    h.bridge.addHandoffEntry = () => 'out-' + ++sequence
    const job = await manager.assignSpecialist(botId, sessionId, assignment)
    if (job.kind !== 'assigned') throw Error('Expected a specialist')
    const work = (await manager.list()).requests.find((r) => r.botId === job.botId)!
    await finish(work.sessionId!)
    const item = { itemId: assignment.itemId, revision: assignment.itemRevision }
    const other = (await manager.items(botId, { kind: 'create', title: 'Other goal' })).item!
    const question = {
      sessionId,
      botId: job.botId,
      hostId: null,
      requestId: job.handoffId,
      text: 'Confirm the release review.',
      item,
    }
    next('follow-up')
    const wrong = { itemId: other.id, revision: other.revision }
    await expect(manager.delegateMember({ ...question, item: wrong })).rejects.toThrow()
    await expect(
      manager.delegateMember({ ...question, requestId: work.id, item: wrong }),
    ).rejects.toThrow()
    await expect(manager.delegateMember({ ...question, botId })).rejects.toThrow()
    const replies = () => h.sentMessages.filter((m) => m.sessionId === work.sessionId)
    expect(replies()).toHaveLength(0)
    const receipt = await manager.delegateMember(question)
    expect(receipt).toMatchObject({ requestId: job.handoffId, botId: job.botId })
    expect(JSON.stringify(receipt)).not.toContain(work.id)
    expect(replies()).toHaveLength(1)
    expect(replies()[0]?.text).toContain(question.text)
    expect((await manager.get(botId)).delegation).toMatchObject({ active: 1, today: 1 })
    const during = (await manager.get(botId)).delegation!.roles[0]
    expect(during?.lastStatus).toBe('running')
    expect((await manager.delegateMember(question)).handoffId).toBe(receipt.handoffId)
    await finish(work.sessionId!)
    await restart()
    expect((await manager.delegateMember(question)).handoffId).toBe(receipt.handoffId)
    expect(replies()).toHaveLength(1)
    const view = (await manager.get(botId)).delegation!
    expect(view).toMatchObject({ active: 0, today: 1 })
    await manager.delegation({
      botId,
      revision: view.revision,
      action: 'revoke',
      roleId: job.roleId,
    })
    next('after-revoke')
    await expect(manager.delegateMember(question)).rejects.toThrow()
    expect(replies()).toHaveLength(1)
    expect(h.bridge.createWorkSession).toHaveBeenCalledTimes(1)
  })

  it('keeps specialist follow-ups inside the current concurrency budget without billing a new job', async () => {
    const { grant, assignment, next } = await specialistFixture()
    await grant()
    let sequence = 0
    h.bridge.addHandoffEntry = () => 'job-' + ++sequence
    const a = await manager.assignSpecialist(botId, sessionId, assignment)
    if (a.kind !== 'assigned') throw Error('Expected a specialist')
    const original = (await manager.list()).requests.find((r) => r.botId === a.botId)!
    await finish(original.sessionId!)
    next('another-specialist')
    const b = await manager.assignSpecialist(botId, sessionId, {
      ...assignment,
      responsibility: 'Review the release',
    })
    if (b.kind !== 'assigned') throw Error('Expected a second specialist')
    const other = (await manager.list()).requests.find((r) => r.botId === b.botId)!
    next('confirm')
    const ask = () =>
      manager.delegateMember({
        sessionId,
        botId: a.botId,
        hostId: null,
        requestId: a.handoffId,
        text: 'Confirm the release label.',
      })
    await expect(ask()).rejects.toThrow('concurrency')
    expect(h.sentMessages.some((m) => m.sessionId === original.sessionId)).toBe(false)
    await finish(other.sessionId!)
    expect(await ask()).toMatchObject({ requestId: a.handoffId })
    expect((await manager.get(botId)).delegation).toMatchObject({ active: 1, today: 2 })
    expect(h.bridge.createWorkSession).toHaveBeenCalledTimes(2)
  })

  it('reserves one specialist and one job across simultaneous delegation and owner retries', async () => {
    const { grant, assignment, next } = await specialistFixture()
    await grant()
    const delegate = () => manager.assignSpecialist(botId, sessionId, assignment)
    const [one, two] = await Promise.all([delegate(), delegate()])
    expect(one).toEqual(two)
    if (one.kind !== 'assigned') throw Error('Expected an in-scope assignment')
    expect((await manager.list()).bots).toHaveLength(2)
    expect(h.bridge.createWorkSession).toHaveBeenCalledTimes(1)
    const first = vi.mocked(h.bridge.createWorkSession).mock.calls[0]![0]
    expect(first).toMatchObject({
      agentId: 'codex',
      model: 'model-a',
      level: 'read',
      bot: { role: 'work', sourceKind: 'handoff', specialist: 'none' },
    })
    expect(first.prompt).toContain(assignment.expected)
    expect(first.prompt).not.toContain('# Keep me')
    const member = await manager.get(one.botId)
    expect(member).toMatchObject({
      grants: [],
      chatLevel: 'read',
      collab: { private: true, exceptions: [botId] },
    })
    expect(member.delegation).toBeUndefined()
    await expect(
      manager.handoff({ sessionId, botId: one.botId, text: 'Other job' }),
    ).rejects.toThrow()
    await expect(
      manager.assignSpecialist(botId, sessionId, { ...assignment, task: 'Replacement' }),
    ).rejects.toThrow()
    expect(await delegate()).toMatchObject({ handoffId: one.handoffId })
    next('ask-2')
    await expect(delegate()).rejects.toThrow()
    expect(h.bridge.createWorkSession).toHaveBeenCalledTimes(1)
    const request = (await manager.list()).requests.find((r) => r.botId === one.botId)!
    await finish(request.sessionId!)
    const linked = (
      await manager.items(botId, { kind: 'detail', itemId: assignment.itemId }, sessionId)
    ).item!
    expect(linked.delegations).toMatchObject([
      { handoffId: one.handoffId, sessionId, status: 'completed', roleId: one.roleId },
    ])
    expect(linked.requestIds).not.toContain(request.id)
    expect(JSON.stringify(linked.delegations)).not.toContain(request.sessionId)
    const secondAssignment = await delegate()
    expect(secondAssignment).toMatchObject({ kind: 'assigned', botId: one.botId })
    expect(secondAssignment).not.toMatchObject({ handoffId: one.handoffId })
    expect((await manager.list()).bots).toHaveLength(2)
    expect(h.bridge.createWorkSession).toHaveBeenCalledTimes(2)
    expect((await manager.get(botId)).delegation?.today).toBe(2)
  })

  it('binds a one-off confirmation to the request without authorizing any later job', async () => {
    const { assignment, next } = await specialistFixture()
    await manager.delegation({
      action: 'clear',
      botId,
      revision: (await manager.get(botId)).delegation!.revision,
    })
    const original = { ...assignment, agentId: 'codex' as const, model: 'model-a' }
    const propose = (key?: string) => manager.assignSpecialist(botId, sessionId, original, key)
    const card = await propose()
    if (card.kind !== 'approval') throw Error('Expected a card')
    await expect(propose('stale')).rejects.toThrow()
    const assigned = await propose(card.key)
    if (assigned.kind !== 'assigned') throw Error('Expected a one-time job')
    const request = (await manager.list()).requests.find((r) => r.botId === assigned.botId)!
    expect(request.level).toBe('read')
    expect(h.bridge.createWorkSession).toHaveBeenCalledWith(
      expect.objectContaining({ bot: expect.objectContaining({ specialist: 'none' }) }),
    )
    await finish(request.sessionId!)
    expect((await manager.get(botId)).delegation?.policy).toBeNull()
    next('another')
    expect(await propose()).toMatchObject({ kind: 'approval', target: assigned.botId })
    await expect(propose(card.key)).rejects.toThrow()
    expect(h.bridge.createWorkSession).toHaveBeenCalledTimes(1)
  })

  it('does not attach different responsibilities to one specialist within an approved category', async () => {
    const { grant, assignment, next } = await specialistFixture()
    await grant()
    const a = await manager.assignSpecialist(botId, sessionId, assignment)
    if (a.kind !== 'assigned') throw Error('Expected an assignment')
    await finish((await manager.list()).requests.find((r) => r.botId === a.botId)!.sessionId!)
    next('another')
    const b = await manager.assignSpecialist(botId, sessionId, {
      ...assignment,
      responsibility: 'Assess migration blockers',
    })
    if (b.kind !== 'assigned') throw Error('Expected a second role')
    expect(b.botId).not.toBe(a.botId)
    expect((await manager.get(botId)).delegation?.roles).toHaveLength(2)
  })

  it('checks personal delegation against the real opening and stops future assignments on revocation', async () => {
    const { grant, assignment, next, restart } = await specialistFixture()
    await manager.delegation({
      action: 'clear',
      botId,
      revision: (await manager.get(botId)).delegation!.revision,
    })
    const only = { ...assignment, agentId: 'codex' as const, model: 'model-a' }
    const proposal = await manager.assignSpecialist(botId, sessionId, only)
    if (proposal.kind !== 'approval') throw Error('Expected one-off approval')
    expect(h.bridge.createWorkSession).not.toHaveBeenCalled()
    next('changed')
    await expect(manager.assignSpecialist(botId, sessionId, only, proposal.key)).rejects.toThrow()
    const view = await grant()
    await expect(
      manager.assignSpecialist(botId, sessionId, { ...assignment, ownerQuote: 'compatibility' }),
    ).rejects.toThrow()
    await expect(
      manager.assignSpecialist(botId, sessionId, {
        ...assignment,
        project: { hostId: null, projectPath: '/other' },
      }),
    ).rejects.toThrow()
    next('')
    await expect(manager.assignSpecialist(botId, sessionId, assignment)).rejects.toThrow()
    next('ask-3')
    const one = await manager.assignSpecialist(botId, sessionId, assignment)
    if (one.kind !== 'assigned') throw Error('Expected a grant')
    await expect(
      manager.delegation({ botId, revision: view.delegation!.revision, action: 'clear' }),
    ).rejects.toThrow()
    const role = (await manager.get(botId)).delegation!
    expect(role.roles[0]?.active).toBe(1)
    const paused = await manager.delegation({
      botId,
      revision: role.revision,
      action: 'pause',
      roleId: one.roleId,
    })
    next('ask-4')
    await expect(manager.assignSpecialist(botId, sessionId, assignment)).rejects.toThrow()
    await manager.delegation({
      botId,
      revision: paused.delegation!.revision,
      action: 'revoke',
      roleId: one.roleId,
    })
    await restart()
    expect((await manager.get(botId)).delegation?.roles[0]).toMatchObject({
      status: 'revoked',
      botId: one.botId,
    })
    await expect(manager.assignSpecialist(botId, sessionId, assignment)).rejects.toThrow()
    expect((await manager.list()).bots).toHaveLength(2)
    expect(h.bridge.createWorkSession).toHaveBeenCalledTimes(1)
  })

  it('reuses the durable specialist reservation after its first handoff failed before sending', async () => {
    const { grant, assignment, restart } = await specialistFixture()
    await grant()
    const send = vi
      .spyOn(manager, 'handoff')
      .mockRejectedValueOnce(new Error('Preflight unavailable'))
    await expect(manager.assignSpecialist(botId, sessionId, assignment)).rejects.toThrow()
    const created = (await manager.get(botId)).delegation!.roles[0]!
    expect(created.lastStatus).toBe('pending')
    expect(h.bridge.createWorkSession).not.toHaveBeenCalled()
    send.mockRestore()
    const changed = await manager.items(botId, {
      kind: 'rename',
      itemId: assignment.itemId,
      revision: assignment.itemRevision,
      title: 'Upstream compatibility',
    })
    await restart()
    await expect(manager.assignSpecialist(botId, sessionId, assignment)).rejects.toThrow(
      'Item changed',
    )
    const refreshed = { ...assignment, itemRevision: changed.item!.revision }
    await expect(
      manager.assignSpecialist(botId, sessionId, { ...refreshed, task: 'Replace the work' }),
    ).rejects.toThrow('already claimed')
    expect(await manager.assignSpecialist(botId, sessionId, refreshed)).toMatchObject({
      kind: 'assigned',
      botId: created.botId,
      handoffId: created.lastHandoffId,
    })
    expect(await manager.assignSpecialist(botId, sessionId, assignment)).toMatchObject({
      handoffId: created.lastHandoffId,
    })
    expect((await manager.list()).bots).toHaveLength(2)
    expect(h.bridge.createWorkSession).toHaveBeenCalledTimes(1)
  })

  it('does not turn missing or unrelated execution results into a pass', async () => {
    await manager.update(botId, { coordination: { enabled: true } })
    for (const invalid of [
      [],
      [{ text: 'a', evidence: 'b', required: false }],
      [
        { text: 'A', evidence: '1' },
        { text: ' a ', evidence: '2' },
      ],
    ]) {
      await expect(
        manager.dispatch({ ...job(), acceptance: { done_when: invalid } }),
      ).rejects.toThrow()
    }
    const first = await manager.dispatch({ ...job(), acceptance: requirements })
    await finish(first.sessionId!)
    const a = first.acceptance!
    const review = {
      kind: 'assess' as const,
      requestId: first.id,
      revision: a.revision,
      version: 'A',
      findings: [
        {
          criterionId: a.criteria[1]!.id,
          outcome: 'passed' as const,
          evidenceRefs: ['invented'],
          reason: 'done',
        },
      ],
    }
    await expect(manager.reviewWork(botId, review, sessionId)).rejects.toThrow()
    await expect(manager.reviewWork(botId, review, 'unrelated')).rejects.toThrow()
    await expect(manager.reviewWork(botId, review)).rejects.toThrow()
    await manager.update(botId, { grants: [] })
    await expect(
      manager.reviewWork(botId, { kind: 'inspect', requestId: first.id, revision: 1 }),
    ).rejects.toThrow()
    expect(
      (await manager.list()).requests.find((r) => r.id === first.id)?.acceptance,
    ).toBeUndefined()
  })

  it('keeps paused downstream work out of the executable ledger and observes writer contention', async () => {
    await manager.update(botId, { coordination: { enabled: true } })
    const r = await manager.dispatch({ ...job(), acceptance: requirements })
    const d = await manager.dispatch({ ...job('Draft'), after: r.id, afterRequirement: 'accepted' })
    await expect(
      manager.dispatch({
        ...job('Cycle'),
        retryOf: r.id,
        after: d.id,
        afterRequirement: 'accepted',
      }),
    ).rejects.toThrow()
    await manager.update(botId, { coordination: { enabled: false } })
    await finish(r.sessionId!)
    await manager.retryPending(d.id)
    expect(d.sessionId).toBeNull()
    await manager.update(botId, { coordination: { enabled: true } })
    await manager.reviewWork(botId, { kind: 'recheck', requestId: r.id, revision: 1 })
    await manager.cancelRequest(r.id)
    await vi.waitFor(() => expect(d.status).toBe('failed'))
    expect(h.bridge.createWorkSession).toHaveBeenCalledTimes(1)
  })

  it('bounds requests for proof and invalidates prior evidence on rework of the original session', async () => {
    await manager.update(botId, { coordination: { enabled: true, maxSupplements: 1 } })
    const r = await manager.dispatch({ ...job(), acceptance: requirements })
    await finish(r.sessionId!)
    const act = { kind: 'supplement' as const, requestId: r.id, revision: 1 }
    await manager.reviewWork(botId, act)
    expect(h.sentMessages.at(-1)?.sessionId).toBe(r.sessionId)
    expect(r.acceptance).toMatchObject({ revision: 2, supplements: 1 })
    expect(r.acceptance?.proof).toBeUndefined()
    await expect(manager.reviewWork(botId, act)).rejects.toThrow()
    await finish(r.sessionId!)
    const workerMessages = () => h.sentMessages.filter((m) => m.sessionId === r.sessionId)
    const sent = workerMessages().length
    await manager.reviewWork(botId, { ...act, revision: 2 })
    expect(r.acceptance?.state).toBe('blocked')
    expect(workerMessages()).toHaveLength(sent)
    expect(h.bridge.createWorkSession).toHaveBeenCalledTimes(1)
  })

  async function approveBoth(requestId: string) {
    const { acceptance: a } = await manager.reviewWork(botId, {
      kind: 'inspect',
      requestId,
      revision: 1,
    })
    return manager.reviewWork(
      botId,
      {
        kind: 'assess',
        requestId,
        revision: a!.revision,
        version: a!.proof!.version,
        findings: a!.criteria.map((c, i) => ({
          criterionId: c.id,
          outcome: 'passed',
          evidenceRefs: [a!.proof!.evidence[i]!.id],
          reason: 'Executed ' + c.evidence,
        })),
      },
      sessionId,
    )
  }

  it('prevents a retry without a gate from launching a held task as ordinary work', async () => {
    await manager.update(botId, { coordination: { enabled: true } })
    const r = await manager.dispatch({ ...job(), acceptance: requirements })
    const d = await manager.dispatch({ ...job('Draft'), after: r.id, afterRequirement: 'accepted' })
    await finish(r.sessionId!)
    await expect(manager.dispatch({ ...job('Fallback'), retryOf: d.id })).rejects.toThrow()
    expect(h.bridge.createWorkSession).toHaveBeenCalledTimes(1)
    expect(d.supersededBy).toBeUndefined()
    await manager.update(botId, { coordination: { enabled: false } })
    await expect(manager.dispatch({ ...job('Fallback'), retryOf: d.id })).rejects.toThrow()
    expect(h.bridge.createWorkSession).toHaveBeenCalledTimes(1)
  })

  it('binds only the requested original sentences to work and preserves negations', async () => {
    await manager.update(botId, { coordination: { enabled: true } })
    h.bridge.readBotMessages = async () => [
      {
        role: 'user',
        text: 'Keep old clients. Do not merge.\nPrivate budget discussion.',
        at: 33,
        sessionId,
        id: 'owner',
      },
    ]
    const start = (source_quotes: string[]) =>
      manager.dispatch({
        ...job(),
        acceptance: { ...requirements, message_id: 'owner', source_quotes },
      })
    await expect(start(['merge.'])).rejects.toThrow()
    await expect(start(['Remove old clients.'])).rejects.toThrow()
    expect(h.bridge.createWorkSession).not.toHaveBeenCalled()
    await start(['Keep old clients.', 'Do not merge.'])
    const prompt = vi.mocked(h.bridge.createWorkSession).mock.calls[0]![0].prompt
    expect(prompt).toContain('Keep old clients.')
    expect(prompt).toContain('Do not merge.')
    expect(prompt).not.toContain('Private budget')
  })

  it('stops a stale item revision before launching work', async () => {
    await manager.update(botId, { coordination: { enabled: true } })
    const item = (await manager.items(botId, { kind: 'create', title: 'Compatibility' })).item!
    const args = {
      ...job(),
      itemId: item.id,
      itemRevision: item.revision,
      acceptance: requirements,
    }
    await manager.items(botId, {
      kind: 'decide',
      itemId: item.id,
      revision: item.revision,
      state: 'constraint',
      text: 'Linux only',
    })
    await expect(manager.dispatch(args)).rejects.toThrow()
    expect(h.bridge.createWorkSession).not.toHaveBeenCalled()
    const latest = (await manager.items(botId, { kind: 'detail', itemId: item.id })).item!
    await manager.dispatch({ ...args, itemRevision: latest.revision })
    expect(vi.mocked(h.bridge.createWorkSession).mock.calls[0]![0].prompt).toContain('Linux only')
  })

  it('does not accept a forged message when revising or release after the original has been deleted', async () => {
    await manager.update(botId, { coordination: { enabled: true } })
    let present = true
    h.bridge.readBotMessages = async () =>
      present
        ? [
            {
              role: 'user',
              text: 'Keep old clients working.',
              at: Date.now(),
              sessionId,
              id: 'owner',
            },
          ]
        : []
    const r = await manager.dispatch({
      ...job(),
      acceptance: { ...requirements, message_id: 'owner' },
    })
    const d = await manager.dispatch({ ...job('Draft'), after: r.id, afterRequirement: 'accepted' })
    checkCount = 2
    await finish(r.sessionId!)
    await expect(
      manager.reviewWork(botId, {
        kind: 'revise',
        requestId: r.id,
        revision: 1,
        acceptance: { ...requirements, message_id: 'made-up' },
      }),
    ).rejects.toThrow()
    present = false
    await expect(approveBoth(r.id)).rejects.toThrow()
    await manager.retryPending(d.id)
    expect(h.bridge.createWorkSession).toHaveBeenCalledTimes(1)
  })

  it('rechecks scoped pending rules before a queued assignment and a later follow-up', async () => {
    await manager.update(botId, { coordination: { enabled: true } })
    const item = (await manager.items(botId, { kind: 'create', title: 'Enroll safely' })).item!
    const a = await manager.dispatch({
      ...job(),
      itemId: item.id,
      itemRevision: item.revision,
      acceptance: requirements,
    })
    const linked = (await manager.items(botId, { kind: 'detail', itemId: item.id })).item!
    const b = await manager.dispatch({
      ...job('Independent report'),
      after: a.id,
      itemId: item.id,
      itemRevision: linked.revision,
      acceptance: requirements,
    })
    expect(b.status).toBe('queued')
    const withQueue = (await manager.items(botId, { kind: 'detail', itemId: item.id })).item!
    await manager.items(botId, {
      kind: 'decide',
      itemId: item.id,
      revision: withQueue.revision,
      state: 'pending',
      text: 'Which target should be used?',
    })
    await finish(a.sessionId!)
    // Claiming the launch leaves the queue before the current item has been checked.
    await vi.waitFor(() => expect(b.status).toBe('failed'))
    expect(h.bridge.createWorkSession).toHaveBeenCalledTimes(1)
    expect(b.error).toMatch(/outstanding|pending/i)
    expect(b.launch).toBeUndefined()
    await expect(manager.sendToWorkSession(a.id, 'Just continue.')).rejects.toThrow(
      /outstanding|pending/,
    )
    expect(h.sentMessages.filter((m) => m.sessionId === a.sessionId)).toHaveLength(0)
    expect(a.status).toBe('delivered')
  })

  it('blocks merging against a current item hold even on a delivery card created before it', async () => {
    await manager.update(botId, { coordination: { enabled: true } })
    const item = (await manager.items(botId, { kind: 'create', title: 'Rollout' })).item!
    const r = await manager.dispatch({ ...job(), itemId: item.id, itemRevision: item.revision })
    const report = {
      summary: 'Prepared',
      checks: [{ name: 'Tests', ok: true }],
      checksMs: 1,
      rule: null,
      steps: [],
    }
    await manager.reportDelivery(r.sessionId!, report)
    await finish(r.sessionId!)
    const text = 'Do not merge either change.'
    h.bridge.ownerInput = () => ({ sessionId, messageId: 'message', text })
    h.bridge.readBotMessages = async () => [{ id: 'message', sessionId, at: 1, text, role: 'user' }]
    const detail = async () =>
      (await manager.items(botId, { kind: 'detail', itemId: item.id })).item!
    const current = await detail()
    const held = (
      await manager.items(
        botId,
        {
          kind: 'hold_merge',
          itemId: item.id,
          revision: current.revision,
          text,
        },
        sessionId,
      )
    ).item!
    const card = async () =>
      (await manager.list()).requests.find((work) => work.id === r.id)!.delivery
    expect(await card()).toMatchObject({ itemHold: true })
    await expect(manager.deliveryAction(r.id, 'merge')).rejects.toThrow('item')
    await expect(manager.deliveryAction(r.id, 'continue')).rejects.toThrow('item')
    expect(
      await manager.reportDelivery(r.sessionId!, {
        ...report,
        rule: 'merge',
        steps: [{ kind: 'merge', state: 'todo' }],
      }),
    ).toContain('do not merge')
    const refreshed = await detail()
    await manager.items(botId, {
      kind: 'decide',
      itemId: item.id,
      revision: refreshed.revision,
      state: 'revoked',
      replaces: held.decisions[0]!.id,
      text: 'Released',
    })
    expect((await card())?.itemHold).toBeUndefined()
  })

  it('invalidates a correction before attempting delivery and never releases stale proof after a lost receipt', async () => {
    await manager.update(botId, { coordination: { enabled: true } })
    const item = (
      await manager.items(botId, { kind: 'create', title: 'Preserve existing pairing' })
    ).item!
    const r = await manager.dispatch({
      ...job(),
      itemId: item.id,
      itemRevision: item.revision,
      acceptance: requirements,
    })
    const linked = (await manager.items(botId, { kind: 'detail', itemId: item.id })).item!
    let text = ''
    vi.mocked(h.bridge.sendMessage).mockImplementationOnce(async (_, blocks) => {
      text = blocks.map((b) => (b.type === 'text' ? b.text : '')).join('')
      throw new Error('Lost receipt')
    })
    await expect(
      manager.items(botId, {
        kind: 'decide',
        itemId: item.id,
        revision: linked.revision,
        state: 'constraint',
        text: 'Check only on Ubuntu, no merge.',
      }),
    ).rejects.toThrow()
    expect(r.acceptance?.revision).toBe(2)
    expect(text).toContain('Check only on Ubuntu, no merge.')
    expect(r.acceptance?.pendingReceipt?.fingerprint).toBe(
      createHash('sha256').update(text).digest('hex'),
    )
    await finish(r.sessionId!)
    await expect(
      manager.reviewWork(botId, { kind: 'recheck', requestId: r.id, revision: 2 }),
    ).rejects.toThrow(/confirm/i)
    expect(r.acceptance?.state).not.toBe('passed')
    expect(h.bridge.createWorkSession).toHaveBeenCalledTimes(1)
  })

  it('persists an identified owner action once across simultaneous calls, replies and restart', async () => {
    await manager.update(botId, { coordination: { enabled: true } })
    let messageId = 'user-turn-1'
    h.bridge.ownerInput = () => ({ sessionId, messageId, text: 'Enroll without merging' })
    const args = { ...job(), actionId: 'enroll', acceptance: requirements, level: 'read' as const }
    const create = vi.mocked(h.bridge.createWorkSession)
    let prepared = false
    create.mockImplementationOnce(async ({ bot }) => {
      const data = JSON.parse(await readFile(path.join(dir, 'state', 'bots-requests.json'), 'utf8'))
      prepared =
        data.held?.some(
          (r: { id: string; launch?: string }) => r.id === bot.requestId && r.launch === 'claiming',
        ) === true
      return { sessionId: 'enroll-work', branch: null }
    })
    const [a, replay] = await Promise.all([manager.dispatch(args), manager.dispatch({ ...args })])
    expect(prepared).toBe(true)
    expect(replay.id).toBe(a.id)
    expect(create).toHaveBeenCalledTimes(1)
    await finish(a.sessionId!)
    expect((await manager.dispatch(args)).id).toBe(a.id)
    await expect(manager.dispatch({ ...args, prompt: 'Do something else' })).rejects.toThrow(
      /changed|different/,
    )
    await h.disposeAll()
    manager = h.makeManager()
    await manager.load()
    expect((await manager.dispatch(args)).id).toBe(a.id)
    expect(create).toHaveBeenCalledTimes(1)
    messageId = 'user-turn-2'
    const other = await manager.dispatch(args)
    expect(other.id).not.toBe(a.id)
    expect(create).toHaveBeenCalledTimes(2)
  })

  it('does not repeat ordinary coordinated work after the launch reply is lost', async () => {
    await manager.update(botId, { coordination: { enabled: true } })
    const args = { ...job(), acceptance: requirements }
    h.bridge.ownerInput = () => ({ sessionId, messageId: 'input', text: 'Keep legacy enrollment' })
    const create = vi.mocked(h.bridge.createWorkSession)
    create.mockRejectedValueOnce(new Error('transport lost'))
    const unknown = await manager.dispatch(args)
    expect(unknown.launch).toBe('unknown')
    expect(unknown.status).toBe('failed')
    expect((await manager.dispatch(args)).id).toBe(unknown.id)
    await expect(manager.retryPending(unknown.id)).rejects.toThrow()
    await expect(manager.dispatch({ ...job('Redo'), retryOf: unknown.id })).rejects.toThrow()
    expect(create).toHaveBeenCalledTimes(1)
    await h.disposeAll()
    h.bridge.readBotReceipt = async (query) => ({
      ...query,
      sessionId: 'work-after-loss',
      branch: null,
    })
    h.bridge.workState = () => ({
      status: 'running',
      permissionCount: 0,
      error: null,
      lastTurnEndedAt: null,
      workPending: true,
    })
    manager = h.makeManager()
    await manager.load()
    await vi.waitFor(async () => {
      const recovered = (await manager.list()).requests.find((r) => r.id === unknown.id)!
      expect(recovered.sessionId).toBe('work-after-loss')
      expect(recovered.status).toBe('running')
      expect(recovered.launch).toBeUndefined()
    })
    expect(create).toHaveBeenCalledTimes(1)
    expect(h.sentMessages.filter((m) => m.sessionId === 'work-after-loss')).toHaveLength(0)
  })

  it('rejects a stale source input when an approval finishes after an owner correction', async () => {
    await manager.update(botId, { coordination: { enabled: true } })
    let messageId = 'original'
    h.bridge.ownerInput = () => ({ sessionId, messageId, text: 'Please run' })
    const result = manager.checkDispatchTarget.bind(manager)
    const checked = vi.spyOn(manager, 'checkDispatchTarget')
    checked.mockImplementationOnce(async (p) => {
      const response = await result(p)
      messageId = 'correction'
      return response
    })
    const outcome = await manager.dispatchAsking(
      { ...job(), acceptance: requirements },
      sessionId,
      async () => ({ kind: 'granted', once: true, level: 'read' }),
    )
    expect(outcome.ok).toBe(false)
    expect(h.bridge.createWorkSession).not.toHaveBeenCalled()
  })

  it('resolves one attributable interrupted launch without sending the instruction again', async () => {
    await manager.update(botId, { coordination: { enabled: true } })
    checkCount = 2
    const r = await manager.dispatch({ ...job(), acceptance: requirements })
    const d = await manager.dispatch({ ...job('Draft'), after: r.id, afterRequirement: 'accepted' })
    await finish(r.sessionId!)
    vi.mocked(h.bridge.createWorkSession).mockRejectedValueOnce(new Error('transport lost'))
    await approveBoth(r.id)
    await vi.waitFor(() => expect(d.gate?.phase).toBe('unknown'))
    await expect(manager.retryPending(d.id)).rejects.toThrow()
    await h.disposeAll()
    h.bridge.readBotReceipt = async (query) => ({ ...query, sessionId: 'recovered', branch: null })
    h.bridge.workState = () => ({
      status: 'running',
      permissionCount: 0,
      error: null,
      lastTurnEndedAt: null,
      workPending: true,
    })
    manager = h.makeManager()
    await manager.load()
    await vi.waitFor(async () => {
      const draft = (await manager.list()).requests.find((q) => q.id === d.id)
      expect(draft).toMatchObject({
        sessionId: 'recovered',
        gate: { phase: 'started' },
        status: 'running',
      })
    })
    expect(h.bridge.createWorkSession).toHaveBeenCalledTimes(2)
    expect(h.sentMessages.filter((m) => m.sessionId === 'recovered')).toHaveLength(0)
  })

  it('does not use partial evidence for another criterion with a different explicit test target', async () => {
    await manager.update(botId, { coordination: { enabled: true } })
    const r = await manager.dispatch({ ...job(), acceptance: requirements })
    await finish(r.sessionId!)
    const a = r.acceptance!
    await expect(
      manager.reviewWork(
        botId,
        {
          kind: 'assess',
          requestId: r.id,
          revision: a.revision,
          version: 'A',
          findings: a.criteria.map((c) => ({
            criterionId: c.id,
            outcome: 'passed',
            evidenceRefs: ['A0'],
            reason: 'all tests',
          })),
        },
        sessionId,
      ),
    ).rejects.toThrow()
    expect(r.acceptance?.state).not.toBe('passed')
  })

  it('keeps acceptance instructions and tools out of reports after disabling coordination', async () => {
    await manager.update(botId, { coordination: { enabled: true } })
    const r = await manager.dispatch({ ...job(), acceptance: requirements })
    const before = h.sentMessages.length
    await manager.update(botId, { coordination: { enabled: false } })
    await finish(r.sessionId!)
    await vi.waitFor(() => expect(h.sentMessages).toHaveLength(before + 1))
    expect(h.sentMessages.at(-1)?.text).not.toContain('review_bot_work')
    expect(h.sentMessages.at(-1)?.text).toContain(r.id)
  })

  it.each(['reuse', 'retry', 'attach'])(
    'matches both machines to C, ignores B and late reports, and releases the draft once (%s)',
    async (path) => {
      const retry = path === 'retry'
      await h.disposeAll()
      let remoteVersion = 'B'
      let remoteAt = Date.now()
      const calls: string[] = []
      const extra: Partial<BotManagerDeps> = {
        settings: () => ({ ...makeHostSettings(), autoArchiveFinishedBotWork: path === 'reuse' }),
        remote: async (call) => {
          calls.push(call.kind)
          if (call.kind === 'list_targets')
            return {
              ok: true,
              data: [
                {
                  hostId: 'other',
                  name: 'Linux',
                  platform: 'linux',
                  online: true,
                  self: false,
                  projects: [{ path: '/srv/app', name: 'app' }],
                  agents: [{ id: 'claude-code', name: 'Claude', ready: true, mcp: true }],
                },
              ],
            }
          if (call.kind === 'dispatch_session')
            return {
              ok: true,
              data: {
                sessionId:
                  calls.filter((c) => c === 'dispatch_session').length === 1
                    ? 'linux-test'
                    : 'linux-retest',
                branch: null,
              },
            }
          if (call.kind === 'read_session_reply') return { ok: true, data: 'Test run ended.' }
          if (call.kind === 'work_delivery' && call.op === 'proof')
            return {
              ok: true,
              data: {
                proof: {
                  requestId: call.requestId,
                  sessionId: call.sessionId,
                  hostId: null,
                  project: call.project,
                  version: remoteVersion,
                  evidence: requirements.done_when.map((c, i) => ({
                    id: 'linux-' + remoteVersion + i,
                    entryId: 'tool-' + i,
                    method: 'command',
                    outcome: 'passed',
                    label: c.evidence,
                    version: remoteVersion,
                    at: remoteAt,
                  })),
                },
              },
            }
          return { ok: true, data: null }
        },
      }
      manager = h.makeManager(extra)
      const roleBefore = (await manager.list()).bots.find((b) => b.id === botId)!.roleMarkdown
      await manager.update(botId, {
        coordination: { enabled: true },
        grants: [
          { kind: 'project', hostId: null, path: '/Users/dev/app', level: 'commands' },
          { kind: 'project', hostId: 'other', path: '/srv/app', name: 'app', level: 'read' },
        ],
      })
      const item = (await manager.items(botId, { kind: 'create', title: 'One command enrollment' }))
        .item!
      await manager.items(botId, {
        kind: 'decide',
        state: 'constraint',
        text: 'Do not merge',
        itemId: item.id,
        revision: item.revision,
      })
      const r = await manager.dispatch({ ...job(), itemId: item.id, acceptance: requirements })
      const draft = await manager.dispatch({
        ...job('Draft'),
        after: r.id,
        afterRequirement: 'accepted',
      })
      await finish(r.sessionId!)
      expect(r.acceptance?.proof?.evidence).toHaveLength(1)
      await manager.reviewWork(botId, { kind: 'supplement', requestId: r.id, revision: 1 })
      version = 'C'
      checkCount = 2
      await finish(r.sessionId!)
      const second = await manager.dispatch({
        ...job('Run on Linux'),
        targetHostId: 'other',
        projectPath: '/srv/app',
        after: path === 'attach' ? undefined : r.id,
        level: 'read',
      })
      expect(second.sessionId).toEqual('linux-test')
      expect(second.checkFor).toBe(path === 'attach' ? undefined : r.id)
      const remoteDone = async (session = 'linux-test') => {
        remoteAt = Date.now()
        await manager.onRemoteEvent({
          kind: 'session_update',
          hostId: 'other',
          sessionId: session,
          status: 'ready',
          permissionCount: 0,
          lastTurnEndedAt: remoteAt,
          lastTurnReason: 'end_turn',
        })
      }
      await remoteDone()
      await vi.waitFor(() =>
        expect(h.sentMessages.some((message) => message.text.includes(second.id))).toBe(true),
      )
      expect(calls).not.toContain('archive_session')
      expect(second.archivedAt).toBeNull()
      const attached = await manager.reviewWork(
        botId,
        {
          kind: 'verify',
          requestId: r.id,
          revision: r.acceptance!.revision,
          verificationRequestId: second.id,
        },
        sessionId,
      )
      const a = attached.acceptance!
      expect(a.verification?.requestId).toBe(second.id)
      expect(second.checkFor).toBe(r.id)
      expect(manager.authorizeBotWork('unrelated', 'linux-test', 'other')).toBe(false)
      expect(a.verification?.proof).toBeUndefined()
      await expect(approveBoth(r.id)).rejects.toThrow()
      expect(draft.sessionId).toBeNull()
      await h.disposeAll()
      manager = h.makeManager(extra)
      await manager.load()
      let replacement: string | undefined
      if (retry) {
        const retest = await manager.dispatch({
          ...job('Test C'),
          targetHostId: 'other',
          projectPath: '/srv/app',
          level: 'read',
          retryOf: second.id,
        })
        expect(retest.sessionId).toBe('linux-retest')
        replacement = retest.id
        await remoteDone()
        expect((await manager.workOf(botId)).find((q) => q.id === draft.id)?.sessionId).toBeNull()
      }
      if (!retry) {
        await manager.rearmForRework('other', 'linux-test')
        expect(manager.reviewSender(sessionId, 'other', 'linux-test')).toMatchObject({
          sessionId,
          bot: { id: botId, level: 'read' },
          report: false,
        })
        expect(manager.reviewSender('unrelated', 'other', 'linux-test')).toBeNull()
      }
      remoteVersion = 'C'
      await remoteDone(replacement ? 'linux-retest' : 'linux-test')
      const check = await manager.reviewWork(
        botId,
        replacement
          ? {
              kind: 'verify',
              requestId: r.id,
              revision: a.revision,
              verificationRequestId: replacement,
            }
          : {
              kind: 'recheck',
              requestId: r.id,
              revision: a.revision,
            },
        sessionId,
      )
      expect(check.acceptance!.verification?.requestId).toBe(replacement ?? second.id)
      expect(check.acceptance?.verification?.proof?.version).toBe('C')
      await remoteDone()
      const accept = await manager.reviewWork(
        botId,
        {
          kind: 'assess',
          requestId: r.id,
          revision: check.acceptance!.revision,
          version: 'C',
          findings: check.acceptance!.criteria.map((c, i) => ({
            criterionId: c.id,
            outcome: 'passed',
            reason: 'Matched on both hosts',
            evidenceRefs: ['C' + i, 'linux-C' + i],
          })),
        },
        sessionId,
      )
      expect(accept.acceptance!.state).toBe('passed')
      await vi.waitFor(() => expect(h.bridge.createWorkSession).toHaveBeenCalledTimes(2))
      await expect(
        manager.reviewWork(
          botId,
          {
            kind: 'assess',
            requestId: r.id,
            revision: 1,
            version: 'A',
            findings: [
              {
                criterionId: a.criteria[0]!.id,
                outcome: 'passed',
                reason: 'Old',
                evidenceRefs: ['A0'],
              },
            ],
          },
          sessionId,
        ),
      ).rejects.toThrow()
      await remoteDone()
      expect(h.bridge.createWorkSession).toHaveBeenCalledTimes(2)
      expect(calls.filter((c) => c === 'dispatch_session')).toHaveLength(retry ? 2 : 1)
      expect((await manager.list()).bots.find((b) => b.id === botId)?.roleMarkdown).toBe(roleBefore)
      const detail = await manager.items(botId, { kind: 'detail', itemId: item.id }, sessionId)
      expect(detail.item?.requestIds).toContain(r.id)
      await manager.update(botId, {
        grants: [{ kind: 'project', hostId: null, path: '/Users/dev/app', level: 'commands' }],
      })
      await expect(
        manager.reviewWork(
          botId,
          { kind: 'inspect', requestId: r.id, revision: a.revision },
          sessionId,
        ),
      ).rejects.toThrow()
    },
  )

  it('separates a read-only reviewer verdict from the worker material report', async () => {
    await manager.update(botId, {
      coordination: { enabled: true, independentReview: true, reviewer: { agentId: 'codex' } },
    })
    const source = await manager.dispatch({ ...job(), level: 'read', acceptance: requirements })
    const verdict = {
      summary: 'Read the exact version',
      checks: [{ name: 'Document', ok: true }],
      checksMs: null,
      rule: null,
      steps: [],
      reviewVerdict: 'pass' as const,
    }
    await expect(manager.workContext(botId, source.sessionId!)).resolves.toContain(
      'Report final files',
    )
    await expect(manager.reportDelivery(source.sessionId!, verdict)).rejects.toThrow(
      /assigned read-only review/,
    )
    checkCount = 2
    await finish(source.sessionId!)
    await manager.reviewWork(botId, { kind: 'review', requestId: source.id, revision: 1 })
    const task = (await manager.workOf(botId)).find((r) => r.reviewOf?.requestId === source.id)!
    const context = await manager.workContext(botId, task.sessionId!)
    expect(context).toContain('review_verdict')
    expect(context).not.toContain('Report final files')
    expect(task.prompt).toContain('Omit materials')
    await expect(
      manager.reportDelivery(task.sessionId!, {
        ...verdict,
        materials: [{ role: 'evidence', kind: 'file', path: 'release.txt' }],
      }),
    ).rejects.toThrow()
    expect(task.delivery).toBeUndefined()
    await manager.reportDelivery(task.sessionId!, verdict)
    expect(task.delivery?.reviewVerdict?.outcome).toBe('pass')
    expect(task.delivery?.results).toBeUndefined()
    expect(source.acceptance?.state).not.toBe('passed')
  })

  it('requires real read-only evidence for the same snapshot, even with a successful reviewer summary', async () => {
    await manager.update(botId, {
      coordination: { enabled: true, independentReview: true, reviewer: { agentId: 'codex' } },
    })
    const source = await manager.dispatch({
      ...job(),
      prompt: 'Check an existing pairing on the original machine',
      level: 'read',
      acceptance: requirements,
    })
    checkCount = 2
    h.bridge.readLatestReply = async () => 'Worker reports the old pair still exists'
    await finish(source.sessionId!)
    await expect(approveBoth(source.id)).rejects.toThrow()
    await manager.reviewWork(botId, { kind: 'review', requestId: source.id, revision: 1 })
    const task = (await manager.workOf(botId)).find((r) => r.reviewOf?.requestId === source.id)!
    expect(task.level).toBe('read')
    expect(task.requestedMode).toBe('read-only')
    expect(task.prompt).toContain(source.prompt)
    expect(task.prompt).toContain(source.summary!)
    expect(task.prompt).toContain('Existing pairs still work')
    expect(task.prompt).toContain(source.id)
    const read = h.bridge.readBotProof!
    h.bridge.readBotProof = async (q) => (q.requestId === task.id ? null : read(q))
    await finish(task.sessionId!)
    await expect(approveBoth(source.id)).rejects.toThrow()
    h.bridge.readBotProof = read
    await approveBoth(source.id)
    expect(source.acceptance?.state).toBe('passed')
    expect(source.acceptance?.reviewerProof?.sessionId).toBe(task.sessionId)
  })

  it('reviews an isolated worktree at its actual folder and never registers it as a new project', async () => {
    await manager.update(botId, {
      coordination: { enabled: true, independentReview: true, reviewer: { agentId: 'codex' } },
    })
    checkCount = 2
    const created = vi.mocked(h.bridge.createWorkSession)
    created.mockResolvedValueOnce({ sessionId: 'original', branch: 'tested-branch' })
    h.bridge.reviewFolder = () => '/Users/dev/trees/review-test'
    const main = await manager.dispatch({ ...job(), acceptance: requirements })
    await finish(main.sessionId!)
    await manager.reviewWork(botId, { kind: 'review', requestId: main.id, revision: 1 })
    const review = (await manager.workOf(botId)).find((t) => t.reviewOf?.requestId === main.id)!
    expect(created.mock.calls.at(-1)?.[0]).toMatchObject({
      projectPath: '/Users/dev/trees/review-test',
      level: 'read',
      worktree: false,
      mode: 'read-only',
      registerProject: false,
    })
    await finish(review.sessionId!)
    expect((await approveBoth(main.id)).acceptance?.state).toBe('passed')
  })

  it('protects the private temp directory until review completes', async () => {
    await manager.update(botId, { coordination: { enabled: true } })
    const source = await manager.dispatch({ ...job(), workspace: true, acceptance: requirements })
    const temp = path.join(dir, 'bots', botId, 'workspace', 'tmp')
    await mkdir(temp, { recursive: true })
    const evidence = path.join(temp, 'receipt.txt')
    await writeFile(evidence, 'old evidence')
    await utimes(evidence, 1, 1)
    await finish(source.sessionId!)
    await manager.sweepTempFolders()
    expect(await readFile(evidence, 'utf8')).toBe('old evidence')
    await manager.cancelRequest(source.id)
    await manager.sweepTempFolders()
    await expect(readFile(evidence)).rejects.toMatchObject({ code: 'ENOENT' })
  })

  it('revalidates the upstream snapshot before the next slot opens and never reuses stale approval', async () => {
    await manager.update(botId, { coordination: { enabled: true }, limits: { maxConcurrent: 1 } })
    checkCount = 2
    const r = await manager.dispatch({ ...job(), acceptance: requirements })
    const d = await manager.dispatch({ ...job('Draft'), after: r.id, afterRequirement: 'accepted' })
    await finish(r.sessionId!)
    const other = await manager.dispatch(job('Other'))
    expect(other.status).toBe('running')
    await approveBoth(r.id)
    version = 'D'
    await finish(other.sessionId!)
    await vi.waitFor(() => expect(r.acceptance?.revision).toBe(2))
    expect(d.sessionId).toBeNull()
    expect(r.acceptance?.state).not.toBe('passed')
    await approveBoth(r.id)
    await vi.waitFor(() => expect(d.status).toBe('running'))
    expect(d.gate?.basis?.version).toBe('D')
  })

  it('updates all related deliveries before reporting a failed correction and keeps the original sender', async () => {
    await manager.update(botId, { coordination: { enabled: true } })
    const item = (await manager.items(botId, { kind: 'create', title: 'Client support' })).item!
    const first = await manager.dispatch({
      ...job('first'),
      itemId: item.id,
      level: 'read',
      acceptance: requirements,
    })
    const second = await manager.dispatch({
      ...job('second'),
      itemId: item.id,
      level: 'read',
      acceptance: requirements,
    })
    const loaded = (await manager.items(botId, { kind: 'detail', itemId: item.id })).item!
    expect(loaded.requestIds).toHaveLength(2)
    vi.mocked(h.bridge.sendMessage).mockRejectedValueOnce(new Error('Offline'))
    await expect(
      manager.items(botId, {
        kind: 'decide',
        itemId: item.id,
        revision: loaded.revision,
        state: 'constraint',
        text: 'No external data',
      }),
    ).rejects.toThrow()
    for (const r of [first, second])
      expect(r.acceptance).toMatchObject({ revision: 2, itemConstraints: ['No external data'] })
    expect(h.sentMessages.at(-1)).toMatchObject({
      sessionId: second.sessionId,
      options: { from: { sessionId } },
    })
  })

  it('loads a corrupt operational ledger only once across concurrent Bot calls', async () => {
    await h.disposeAll()
    const store = new BotStorage(dir, () => {})
    await writeFile(store.runtimeFile, '{')
    manager = h.makeManager()
    const reads = vi.spyOn(manager['storage'], 'loadRequestLedger')
    try {
      await Promise.all([
        manager.start(),
        expect(manager.list()).rejects.toThrow('bots-runtime.json'),
      ])
      await expect(manager.get(botId)).rejects.toThrow('bots-runtime.json')
      expect(reads).toHaveBeenCalledTimes(1)
    } finally {
      reads.mockRestore()
    }
  })

  it('does not dispatch from corrupt operational state and recovers the original after repair', async () => {
    const first = await manager.dispatch({ ...job(), level: 'read' })
    await finish(first.sessionId!)
    await h.disposeAll()
    const storage = new BotStorage(dir, () => {})
    const saved = await readFile(storage.requestsFile)
    const damaged = '{"version":1,"requests":[{"prompt":"sensitive fragment'
    await writeFile(storage.requestsFile, damaged)
    const calls = vi.mocked(h.bridge.createWorkSession).mock.calls.length
    manager = h.makeManager()
    await manager.start()
    await expect(manager.load()).rejects.toThrow('bots-requests.json')
    await expect(manager.dispatch(job('Next'))).rejects.toMatchObject({ code: 'conflict' })
    expect(h.bridge.createWorkSession).toHaveBeenCalledTimes(calls)
    await h.disposeAll()
    expect(await readFile(storage.requestsFile, 'utf8')).toBe(damaged)
    await writeFile(storage.requestsFile, saved)
    manager = h.makeManager()
    expect((await manager.workOf(botId)).map((r) => r.id)).toEqual([first.id])
  })

  it.each(['disabled', 'unreadable'])(
    'retains sources while a journal is %s at startup',
    async (condition) => {
      const first = await manager.dispatch({ ...job(), level: 'read' })
      await finish(first.sessionId!)
      const item = (
        await manager.items(botId, { kind: 'create', title: 'Keep', requestId: first.id })
      ).item!
      if (condition === 'disabled') await manager.update(botId, { coordination: null })
      await h.disposeAll()

      const storage = new BotStorage(dir, () => {})
      const file = path.join(storage.botDir(botId), 'items', 'items.json')
      const original = await readFile(file)
      if (condition === 'unreadable') await writeFile(file, '{')
      const [saved] = await storage.loadRequests()
      const more = Array.from({ length: 500 }, (_, i) => ({
        ...saved!,
        id: 'past-' + i,
        updatedAt: saved!.updatedAt + 1,
        archivedAt: saved!.updatedAt + 1,
      }))
      await storage.saveRequests([saved!, ...more], new Set([first.id, ...more.map((r) => r.id)]))
      manager = h.makeManager()
      await manager.load()
      await manager.dispatch({ ...job('Next'), level: 'read' })
      await h.disposeAll()
      expect((await storage.loadRequests()).some((r) => r.id === first.id)).toBe(true)
      if (condition === 'unreadable') await writeFile(file, original)
      manager = h.makeManager()
      await manager.load()
      const restored = await manager.items(botId, { kind: 'detail', itemId: item.id })
      expect(restored.item?.requestIds).toEqual([first.id])
    },
  )

  it('does not silently reattach work after the owner removes the item link', async () => {
    await manager.update(botId, { coordination: { enabled: true } })
    const item = (await manager.items(botId, { kind: 'create', title: 'Client support' })).item!
    const first = await manager.dispatch({
      ...job('first'),
      itemId: item.id,
      level: 'read',
      acceptance: requirements,
    })
    const loaded = (await manager.items(botId, { kind: 'detail', itemId: item.id })).item!
    await manager.items(botId, {
      kind: 'unlink',
      itemId: item.id,
      revision: loaded.revision,
      requestId: first.id,
    })
    expect(first.itemId).toBeUndefined()
    expect(first.acceptance?.itemId).toBeUndefined()
    await finish(first.sessionId!)
    expect(
      (await manager.items(botId, { kind: 'detail', itemId: item.id })).item?.requestIds,
    ).toEqual([])
  })

  it('recalls a personal item, applies owner corrections and refuses cross-chat escalation', async () => {
    await manager.update(botId, { coordination: { enabled: true, briefs: true } })
    const item = (
      await manager.items(botId, { kind: 'create', title: 'Machine enrollment' }, sessionId)
    ).item!
    await expect(
      manager.items(
        botId,
        {
          kind: 'decide',
          state: 'constraint',
          text: 'Merge',
          itemId: item.id,
          revision: item.revision,
        },
        sessionId,
      ),
    ).rejects.toThrow()
    await manager.items(botId, {
      kind: 'decide',
      state: 'constraint',
      text: 'Never merge',
      itemId: item.id,
      revision: item.revision,
    })
    const r = await manager.dispatch({ ...job(), itemId: item.id, acceptance: requirements })
    expect(vi.mocked(h.bridge.createWorkSession).mock.calls.at(-1)?.[0].prompt).toContain(
      'Never merge',
    )
    await finish(r.sessionId!)
    const read = await manager.items(botId, { kind: 'detail', itemId: item.id }, sessionId)
    expect(read.item?.requestIds).toContain(r.id)
    await manager.items(botId, {
      kind: 'decide',
      state: 'constraint',
      text: 'Linux required',
      itemId: item.id,
      revision: read.item!.revision,
    })
    expect(r.acceptance!.revision).toBe(2)
    expect(r.acceptance!.itemConstraints).toContain('Linux required')
    const revised = await manager.reviewWork(botId, {
      kind: 'revise',
      requestId: r.id,
      revision: 2,
      acceptance: requirements,
    })
    expect(revised.acceptance?.itemConstraints).toEqual(['Never merge', 'Linux required'])
    expect(revised.acceptance?.history.at(-1)?.itemConstraints).toEqual([
      'Never merge',
      'Linux required',
    ])
    await expect(
      manager.items(botId, { kind: 'detail', itemId: item.id }, 'outside'),
    ).rejects.toThrow()
    await manager.update(botId, { grants: [] })
    expect((await manager.items(botId, { kind: 'search', query: 'Machine' })).items).toHaveLength(0)
  })
})

describe('bound Routine ledger', () => {
  it.each(['never', 'always'] as const)(
    'commits the scheduler result once with report mode %s when an idle session arrives first',
    async (reportMode) => {
      const dir = await mkdtemp(path.join(os.tmpdir(), 'tutti-bot-run-'))
      const h = createHarness(dir)
      try {
        const events: string[] = []
        const manager = h.makeManager({
          emit: (event) => {
            if (event.type === 'bot.request') events.push(event.request.status)
          },
        })
        const bot = await manager.create({
          name: 'Ops',
          handle: 'ops',
          agentId: 'codex',
          roleMarkdown: '# Ops',
          grants: [],
        })
        const main = await manager.ensureMainSession(bot.id)
        const routine: Routine = {
          id: 'r-0123456789ab',
          name: 'Check',
          prompt: 'Collect the results',
          botId: bot.id,
          agentId: 'codex',
          projectPath: null,
          options: [],
          trigger: {
            kind: 'schedule',
            schedule: { kind: 'weekly', days: [5], time: '09:00', timeZone: 'UTC' },
          },
          scope: { level: 'read', web: false },
          allowSubsessions: true,
          reportMode,
          timeLimitMinutes: 15,
          keptRunSessions: 100,
          enabled: true,
          createdAt: 1,
          updatedAt: 1,
          checkedThrough: 1,
        }
        const sessionId = 'scheduled-session'
        const run: RoutineRun = {
          id: 'run-aaaaaaaaaaaa',
          routineId: routine.id,
          trigger: 'schedule',
          scheduledFor: 2,
          count: 1,
          status: 'running',
          reason: null,
          sessionId,
          startedAt: 2,
          endedAt: null,
          workingMs: 1,
          stopReason: null,
          error: null,
          output: null,
          usage: null,
          changedFiles: [],
          seen: false,
        }
        await manager.recordRoutineRun({
          botId: bot.id,
          routine,
          run,
          sessionId,
          projectPath: dir,
          agentId: routine.agentId,
          scope: routine.scope,
        })
        const running = {
          sessionId,
          origin: 'routine',
          status: 'running',
          archivedAt: null,
          permissionCount: 0,
        } as const
        await manager.onLocalSessionUpdate(running)
        expect(await manager.workOf(bot.id)).toMatchObject([
          { sessionId, archivedAt: null, status: 'running' },
        ])
        const idle = {
          ...running,
          status: 'ready',
          permissionCount: 0,
          lastTurnEndedAt: 3,
          lastTurnReason: 'end_turn',
        } as const
        await manager.onLocalSessionUpdate(idle)
        expect(events).toEqual(['running'])
        const end: RoutineRun = {
          ...run,
          status: 'succeeded',
          stopReason: 'end_turn',
          output: 'Combined',
          endedAt: 4,
        }
        await manager.notifyRoutineRunEnded(bot.id, routine, end)
        await manager.onLocalSessionUpdate(idle)
        await manager.notifyRoutineRunEnded(bot.id, routine, end)
        expect(events).toEqual(['running', 'delivered'])
        expect(await manager.workOf(bot.id)).toMatchObject([
          { status: 'delivered', archivedAt: null, summary: 'Combined', endedAt: 4 },
        ])
        expect(h.bridge.readLatestReply).not.toHaveBeenCalled()
        const reports = () =>
          h.sentMessages.filter((m) => m.sessionId === main && m.text.includes('Combined'))
        if (reportMode === 'always') await vi.waitFor(() => expect(reports()).toHaveLength(1))
        else expect(reports()).toHaveLength(0)
        await manager.onLocalSessionUpdate(idle)
        expect((await manager.workOf(bot.id))[0].archivedAt).toBeNull()
      } finally {
        await h.disposeAll()
        await rm(dir, { recursive: true, force: true })
      }
    },
  )
})

describe('personal Routine binding', () => {
  it('requires the owner source and grant on every run and reports locally without waking the model', async () => {
    const dir = await mkdtemp(path.join(os.tmpdir(), 'tutti-bot-routine-'))
    const h = createHarness(dir)
    try {
      const project = await realpath(dir)
      const manager = h.makeManager({
        projects: () => [{ path: project, name: 'Release', missing: false, lastOpenedAt: 1 }],
      })
      const bot = await manager.create({
        name: 'Ops',
        handle: 'ops',
        agentId: 'codex',
        roleMarkdown: '# Ops',
        grants: [{ kind: 'project', hostId: null, path: project, name: 'Release', level: 'read' }],
      })
      const { sessionId } = await manager.sendMain({ botId: bot.id, text: 'Release check' })
      await manager.update(bot.id, { coordination: { enabled: true } })
      const item = (await manager.items(bot.id, { kind: 'create', title: 'Release' }, sessionId))
        .item!
      const author = {
        sessionId,
        messageId: 'owner-1',
        text: 'Check the release file every Friday.',
      }
      h.bridge.ownerInput = () => author
      h.bridge.readBotMessages = async () => [
        { id: author.messageId, sessionId, role: 'user', at: 1, text: author.text },
      ]
      const file = path.join(project, 'manifest.txt')
      await writeFile(file, 'version 1')
      const proposal = {
        kind: 'recurring',
        itemId: item.id,
        projectPath: project,
        ownerQuote: author.text,
        check: { kind: 'file', path: 'manifest.txt' },
      } as const
      expect(
        await manager.bindRoutineFollowUp(sessionId, { ...proposal, ownerQuote: 'every Friday.' }),
      ).toBeNull()
      expect(await manager.bindRoutineFollowUp('external-chat', proposal)).toBeNull()
      const owner = await manager.bindRoutineFollowUp(sessionId, proposal)
      expect(owner).toMatchObject({ botId: bot.id, messageId: author.messageId, itemId: item.id })
      const routine: Routine = {
        id: 'r-0123456789ab',
        name: 'Release file',
        prompt: 'Check the approved file',
        botId: bot.id,
        agentId: 'codex',
        projectPath: project,
        options: [],
        trigger: {
          kind: 'schedule',
          schedule: { kind: 'weekly', days: [5], time: '09:00', timeZone: 'UTC' },
        },
        scope: { level: 'read', web: false },
        reportMode: 'changes',
        timeLimitMinutes: 15,
        keptRunSessions: 100,
        enabled: true,
        createdAt: 1,
        updatedAt: 1,
        checkedThrough: 1,
        followUp: {
          ...owner!,
          sessionId,
          kind: 'recurring',
          purpose: 'Check the approved file',
          ownerQuote: author.text,
          check: proposal.check,
          expiresAt: null,
        },
      }
      const first = await manager.prepareRoutineRun(bot.id, routine)
      expect(first).toMatchObject({ ok: true, observation: { fingerprint: owner!.baseline } })
      await writeFile(file, 'version 2 is available')
      const next = await manager.prepareRoutineRun(bot.id, routine)
      expect(next).toMatchObject({
        ok: true,
        observation: { output: expect.stringContaining('manifest.txt') },
      })
      expect(next).not.toMatchObject({ observation: { fingerprint: owner!.baseline } })

      const card = vi.fn()
      h.bridge.upsertRequestCard = card
      const run: RoutineRun = {
        id: 'run-aaaaaaaaaaaa',
        routineId: routine.id,
        trigger: 'schedule',
        scheduledFor: 2,
        count: 1,
        status: 'succeeded',
        reason: null,
        sessionId: null,
        startedAt: 2,
        endedAt: 3,
        workingMs: 1,
        stopReason: 'end_turn',
        error: null,
        output: 'Release file changed.',
        usage: null,
        changedFiles: [],
        seen: false,
      }
      const sentBefore = h.sentMessages.length
      await manager.notifyRoutineRunEnded(bot.id, routine, {
        ...run,
        completion: 'no-material-change',
      })
      expect(card).not.toHaveBeenCalled()
      await manager.notifyRoutineRunEnded(bot.id, routine, run)
      await manager.notifyRoutineRunEnded(bot.id, routine, run)
      expect(card).toHaveBeenCalledTimes(1)
      expect(card).toHaveBeenCalledWith(
        sessionId,
        expect.objectContaining({
          kind: 'bot_notice',
          sourceKind: 'routine',
          asked: 'Release file changed.',
        }),
      )
      expect(h.sentMessages).toHaveLength(sentBefore)
      expect(h.workReports).toHaveLength(0)

      h.bridge.readBotMessages = async () => []
      expect(await manager.prepareRoutineRun(bot.id, routine)).toMatchObject({
        ok: false,
        reason: expect.stringContaining('owner message'),
      })
      h.bridge.readBotMessages = async () => [
        { id: author.messageId, sessionId, role: 'user', at: 1, text: author.text },
      ]
      await manager.update(bot.id, { grants: [] })
      expect(await manager.prepareRoutineRun(bot.id, routine)).toMatchObject({
        ok: false,
        reason: expect.stringContaining('project'),
      })
    } finally {
      await h.disposeAll()
      await rm(dir, { recursive: true, force: true })
    }
  })
})
