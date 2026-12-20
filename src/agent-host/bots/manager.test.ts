// Unit tests for BotManager sibling conversation splitting (`open_bot_chat`),
// anti-loop / anti-spam guardrails, brief seeding, work routing isolation, and
// SessionManager.isUserBotMainTurn gating.

import { mkdtemp, rm } from 'node:fs/promises'
import os from 'node:os'
import path from 'node:path'
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import type { AgentOptions, AgentStatus } from '@shared/agent-host'
import type { AgentId } from '@shared/agents'
import { botChatOfSession, botChats, botRequestChatSession } from '@shared/bots'
import { botChannelKey } from '@shared/plugin-bot-channels'
import { DEFAULT_SETTINGS, type HostSettings } from '@shared/settings'
import type { FromChannel, FromSession, UserContent } from '@shared/thread'
import type { InstalledBotChannel } from '../plugins/service'
import { SessionManager } from '../sessions'
import { BotManager, type BotManagerDeps, type BotSessionBridge } from './manager'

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
