// 防复发回归测试：验证纯静态模型服务商的 4 条核心会话与账号隔离硬不变量：
// 1) 未选用模型服务商时默认零侵入透传（绝不触发 officialProviderIsolation）；
// 2) 仅用户显式传入 provider: null 切回官方时才触发 officialProviderIsolation；
// 3) 第三方服务商会话不上报全局账号（不覆盖订阅与套餐限额），且 401/鉴权错误不锁死智能体全局登录态；
// 4) 第三方服务商会话启动时不被历史记忆的官方模型覆写。

import { randomBytes } from 'node:crypto'
import { once } from 'node:events'
import { createServer } from 'node:http'
import { mkdtemp, rm, writeFile } from 'node:fs/promises'
import os from 'node:os'
import path from 'node:path'
import { afterEach, describe, expect, it, vi } from 'vitest'
import type { AgentAccount } from '@shared/agent-host'
import type { AgentProvidersConfig } from '@shared/agent-providers'
import type { ModelProvider } from '@shared/providers'
import type { AgentId, ConfigOption } from '@shared/thread'
import { agentOptionsFile, AgentOptionsStore } from '../agent-options'
import type { AgentManager } from '../agents'
import { CLAUDE_CODE } from '../catalog'
import { claudeSdkDriver } from '../claude/driver'
import { configBackupsLedgerFile, SealedConfigBackups } from '../config-backup'
import { AgentRequestError, type AgentConnection, type SessionOptions } from '../connection'
import { Diagnostics } from '../diagnostics'
import type { HostedContext } from '../driver'
import type { Projects } from '../projects'
import type { ScratchFolders } from '../scratch'
import { SessionManager, type SessionEvents } from '../sessions'
import { returnedFile, sessionsFile } from '../storage'
import { FakeChild, FakeClaudeSdk } from '../testing/fake-claude-sdk'
import { AgentProviderManager } from './manager'

const tempDirs: string[] = []
const managers: SessionManager[] = []

async function makeTempDir(prefix: string): Promise<string> {
  const dir = await mkdtemp(path.join(os.tmpdir(), prefix))
  tempDirs.push(dir)
  return dir
}

afterEach(async () => {
  for (const mgr of managers.splice(0)) {
    mgr.shutdown()
    await mgr.flush()
  }
  await Promise.all(tempDirs.splice(0).map((dir) => rm(dir, { recursive: true, force: true })))
})

function makeProvider(overrides: Partial<ModelProvider> = {}): ModelProvider {
  return {
    id: 'deepseek',
    name: 'DeepSeek',
    icon: 'deepseek',
    kind: 'preset',
    presetId: 'deepseek',
    followPresetUpdates: true,
    endpoints: { anthropic: 'https://api.deepseek.com/anthropic' },
    authKind: 'bearer',
    headers: {},
    isLocal: false,
    key: { set: true, last4: '1234' },
    currency: null,
    balanceSpec: null,
    balance: null,
    budget: null,
    models: [
      {
        id: 'deepseek-chat',
        name: 'DeepSeek Chat',
        contextWindow: 128_000,
        price: null,
        enabled: true,
        source: 'preset',
      },
    ],
    status: { state: 'connected', checkedAt: 1, latencyMs: 10, error: null },
    createdAt: 1,
    updatedAt: 1,
    ...overrides,
  }
}

describe('ClaudeConnection 单会话服务商隔离（不变量 #1 / #4）', () => {
  it('带 providerLaunch 时注入 claudeFlagEnv 且跳过 reportAccount，不覆盖全局官方订阅', async () => {
    const dir = await makeTempDir('kettu-claude-provider-')
    const entry = path.join(dir, 'sdk.mjs')
    await writeFile(path.join(dir, 'package.json'), JSON.stringify({ version: '0.3.314' }))
    const sdk = new FakeClaudeSdk()
    const accounts: AgentAccount[] = []
    const context: HostedContext = {
      def: CLAUDE_CODE,
      hooks: {
        traffic: () => {},
        account: (account) => accounts.push(account),
        signInEnds: () => {},
        ignored: () => {},
        log: () => {},
      },
      spec: {
        command: entry,
        args: [],
        env: { CLAUDE_CODE_EXECUTABLE: '/opt/claude/bin/claude' },
        shell: false,
        display: { command: entry, args: [], env: {} },
      },
      env: {
        PATH: '/usr/bin',
        HOME: dir,
        ANTHROPIC_BASE_URL: 'http://127.0.0.1:3425',
        ANTHROPIC_AUTH_TOKEN: 'user-magpie-token',
      },
      claudeSettingsDir: path.join(dir, 'claude-settings'),
      spawn: () => new FakeChild() as never,
    }
    const connection = claudeSdkDriver(async () => sdk).connect(context)
    await connection.initialize('1.0.0')

    // 1) 带 providerLaunch 启动：应跳过 reportAccount，并注入服务商环境变量。
    await connection.newSession(dir, {
      providerLaunch: {
        env: {
          ANTHROPIC_BASE_URL: 'https://api.deepseek.com/anthropic',
          ANTHROPIC_AUTH_TOKEN: 'sk-deepseek-secret',
          ANTHROPIC_API_KEY: '',
          ANTHROPIC_MODEL: 'deepseek-chat',
        },
        claudeFlagEnv: {
          ANTHROPIC_BASE_URL: 'https://api.deepseek.com/anthropic',
          ANTHROPIC_AUTH_TOKEN: 'sk-deepseek-secret',
          ANTHROPIC_API_KEY: '',
          ANTHROPIC_MODEL: 'deepseek-chat',
        },
      },
    })
    expect(accounts).toHaveLength(0)
    expect(sdk.queries[0].options.env).toMatchObject({
      ANTHROPIC_BASE_URL: 'https://api.deepseek.com/anthropic',
      ANTHROPIC_AUTH_TOKEN: 'sk-deepseek-secret',
      ANTHROPIC_API_KEY: '',
      ANTHROPIC_MODEL: 'deepseek-chat',
    })

    // 2) 未带 providerLaunch 且未设 officialProviderIsolation：零侵入保留用户原 Magpie 环境并正常上报账号。
    await connection.newSession(dir, {})
    expect(accounts.length).toBeGreaterThan(0)
    expect(sdk.queries[1].options.env).toMatchObject({
      ANTHROPIC_BASE_URL: 'http://127.0.0.1:3425',
      ANTHROPIC_AUTH_TOKEN: 'user-magpie-token',
    })
  })
})

describe('SessionManager 纯静态服务商硬不变量（#1 / #2 / #4 / #5）', () => {
  async function createHarness(params?: {
    agentId?: 'claude-code' | 'deepseek'
    agentProvidersConfig?: Partial<Record<AgentId, AgentProvidersConfig>>
    newSessionError?: Error
    rememberedModel?: string
    providerOverrides?: Partial<ModelProvider>
  }) {
    const agentId = params?.agentId ?? 'claude-code'
    const dir = await makeTempDir('kettu-session-iso-')
    const repoDir = path.join(dir, 'repo')
    await writeFile(path.join(dir, 'dummy'), '')
    const provider = makeProvider(params?.providerOverrides)
    const persisted: Partial<Record<AgentId, AgentProvidersConfig>> = {
      ...(params?.agentProvidersConfig ?? {}),
    }
    const key = randomBytes(32)
    const agentProviders = new AgentProviderManager({
      agents: {
        harnessOf: (id) => (id === agentId ? agentId : null),
        nameOf: () => (agentId === 'deepseek' ? 'DeepSeek Harness' : 'Claude Code'),
        envOf: () => ({}),
        configDirOf: () => null,
        listAgentIds: () => [agentId],
      },
      persistence: {
        read: (id) => persisted[id] ?? { bindings: [] },
        write: async (id, cfg) => {
          persisted[id] = cfg
        },
        readAll: () => ({ ...persisted }),
      },
      platform: 'darwin',
      home: dir,
      port: {
        listProviders: async () => [provider],
        getProvider: async (id) => (id === provider.id ? provider : null),
        listPresets: async () => [],
        readProviderKey: async () => 'sk-ds-test-key',
        importProvider: async () => provider,
      },
      backups: new SealedConfigBackups({
        folder: path.join(dir, 'backups'),
        ledger: configBackupsLedgerFile(path.join(dir, 'backups.json'), () => {}),
        log: () => {},
        key: () => key,
      }),
    })

    const receivedOptions: SessionOptions[] = []
    const setConfigCalls: { optionId: string; value: string | boolean }[] = []
    const authRequired = vi.fn()
    const signedIn = vi.fn()
    const modelOption: ConfigOption = {
      id: 'model',
      name: 'Model',
      category: 'model',
      type: 'select',
      value: 'deepseek-chat',
      choices: [
        { value: 'deepseek-chat', name: 'DeepSeek Chat' },
        { value: 'claude-opus-4-1', name: 'Claude Opus 4.1' },
      ],
    }

    const fakeConnection: Partial<AgentConnection> = {
      isClosed: false,
      newSession: async (_cwd, opts) => {
        receivedOptions.push(opts ?? {})
        if (params?.newSessionError) throw params.newSessionError
        return { sessionId: `acp-${receivedOptions.length}`, config: [modelOption] }
      },
      setConfigOption: async (_sid, optionId, value) => {
        setConfigCalls.push({ optionId, value })
        return [{ ...modelOption, value: String(value) }]
      },
      register: () => {},
      unregister: () => {},
      closeSession: async () => {},
    }

    const optionsStore = new AgentOptionsStore({
      file: agentOptionsFile(dir, () => {}),
      changed: () => {},
    })
    await optionsStore.load()
    if (params?.rememberedModel) {
      optionsStore.started(agentId, [modelOption], repoDir)
      optionsStore.chose(agentId, modelOption, params.rememberedModel, [modelOption])
    }

    const sessions = new SessionManager({
      platform: 'darwin',
      agents: {
        has: () => true,
        name: () => (agentId === 'deepseek' ? 'DeepSeek Harness' : 'Claude Code'),
        isDisabled: () => false,
        assertEnabled: () => {},
        runningConfig: () => null,
        sessionsChanged: () => {},
        restoreConfig: (_agentId: string, config: unknown[]) => config,
        status: () => ({ capabilities: null, signIn: 'signed-in' }),
        whileOpening: (_agentId: string, start: Promise<unknown>) => start,
        runtime: () => null,
        ensureReady: async () => ({
          init: { capabilities: {} },
          connection: fakeConnection,
        }),
        authRequired,
        signedIn,
      } as unknown as AgentManager,
      agentProviders,
      options: optionsStore,
      projects: {
        list: () => [],
        find: () => null,
        resolveDirectory: async (folder: string) => folder,
        add: async () => {},
      } as unknown as Projects,
      scratch: { contains: () => false, create: async () => dir } as unknown as ScratchFolders,
      file: sessionsFile(dir, () => {}),
      returned: returnedFile(dir, () => {}),
      portOpen: () => true,
      threads: null,
      reportsDir: path.join(dir, 'reports'),
      diagnostics: new Diagnostics(),
      git: () => null,
      events: new Proxy({}, { get: () => () => {} }) as SessionEvents,
      settings: () => ({ startModes: {} }) as never,
    })
    managers.push(sessions)
    return {
      sessions,
      agentProviders,
      repoDir,
      receivedOptions,
      setConfigCalls,
      authRequired,
      signedIn,
      optionsStore,
    }
  }

  it('keeps the selected model when the composer sends cached native options twice', async () => {
    const { sessions, repoDir, setConfigCalls } = await createHarness()
    const request = {
      agentId: 'claude-code' as const,
      projectPath: repoDir,
      provider: { providerId: 'deepseek', model: 'deepseek-chat' },
      options: { model: 'claude-opus-4-1' },
    }
    await sessions.prepare(request, 'window')
    await sessions.prepare(request, 'window')
    expect(setConfigCalls).not.toContainEqual({ optionId: 'model', value: 'claude-opus-4-1' })
  })

  it('reopens a prepared provider when its model changes, even for the same binding', async () => {
    const { sessions, repoDir, receivedOptions } = await createHarness()
    const prepare = (model: string) =>
      sessions.prepare(
        {
          agentId: 'claude-code',
          projectPath: repoDir,
          provider: { providerId: 'deepseek', model },
        },
        'window',
      )
    const first = await prepare('deepseek-chat')
    expect((await prepare('deepseek-chat')).id).toBe(first.id)
    expect((await prepare('custom-v2')).id).not.toBe(first.id)
    expect(receivedOptions.at(-1)?.providerLaunch?.claudeFlagEnv?.ANTHROPIC_MODEL).toBe('custom-v2')
  })

  it('follows edits to a binding when an old default repeated its main model', async () => {
    const { agentProviders, sessions, repoDir, receivedOptions } = await createHarness({
      agentProvidersConfig: {
        'claude-code': {
          bindings: [{ providerId: 'deepseek', mainModel: 'deepseek-chat' }],
          defaultSelection: { kind: 'provider', providerId: 'deepseek', model: 'deepseek-chat' },
        },
      },
    })
    await agentProviders.setSelectedProviders('claude-code', [
      { providerId: 'deepseek', mainModel: 'custom-v2' },
    ])
    await sessions.prepare({ agentId: 'claude-code', projectPath: repoDir }, 'window')
    expect(receivedOptions[0].providerLaunch?.claudeFlagEnv?.ANTHROPIC_MODEL).toBe('custom-v2')
  })

  it('routes the selected Claude model through the local bridge without exposing the upstream key', async () => {
    const requests: unknown[] = []
    const upstream = createServer(async (req, res) => {
      const chunks: Buffer[] = []
      for await (const chunk of req) chunks.push(Buffer.from(chunk))
      requests.push({
        path: req.url,
        auth: req.headers.authorization,
        body: JSON.parse(Buffer.concat(chunks).toString()),
      })
      res.setHeader('content-type', 'application/json')
      res.end(
        JSON.stringify({
          status: 'completed',
          output: [{ type: 'message', content: [{ type: 'output_text', text: 'pong' }] }],
        }),
      )
    })
    upstream.listen(0, '127.0.0.1')
    await once(upstream, 'listening')
    const address = upstream.address()
    if (!address || typeof address === 'string') throw new Error('Missing upstream')
    const { agentProviders, sessions, repoDir, receivedOptions } = await createHarness({
      providerOverrides: { endpoints: { responses: 'http://127.0.0.1:' + address.port + '/v1' } },
    })
    try {
      await sessions.prepare(
        {
          agentId: 'claude-code',
          projectPath: repoDir,
          provider: { providerId: 'deepseek', model: 'custom-v2' },
          options: { model: 'claude-opus-4-1' },
        },
        'window',
      )
      const env = receivedOptions[0].providerLaunch!.claudeFlagEnv!
      expect(env.ANTHROPIC_AUTH_TOKEN).not.toBe('sk-ds-test-key')
      const response = await fetch(env.ANTHROPIC_BASE_URL + '/v1/messages', {
        method: 'POST',
        headers: { Authorization: 'Bearer ' + env.ANTHROPIC_AUTH_TOKEN },
        body: JSON.stringify({
          model: env.ANTHROPIC_MODEL,
          messages: [{ role: 'user', content: 'ping' }],
          max_tokens: 32,
        }),
      })
      expect(response.status).toBe(200)
      expect(await response.json()).toMatchObject({ content: [{ type: 'text', text: 'pong' }] })
      expect(requests).toMatchObject([
        {
          path: '/v1/responses',
          auth: 'Bearer sk-ds-test-key',
          body: { model: 'custom-v2', max_output_tokens: 32, store: false },
        },
      ])
    } finally {
      agentProviders.dispose()
      upstream.close()
      upstream.closeAllConnections()
    }
  })

  it('repairs legacy Claude aliases once without erasing user choices or terminal mappings', async () => {
    const dir = await makeTempDir('tutti-options-')
    const file = agentOptionsFile(dir, () => {})
    const load = async (terminal = false) => {
      const store = new AgentOptionsStore({
        file: agentOptionsFile(dir, () => {}),
        changed: () => {},
      })
      await store.load({
        'claude-code': {
          bindings: [
            { providerId: 'deepseek', mainModel: 'deepseek-chat', terminal: { enabled: terminal } },
          ],
        },
      })
      return store
    }
    const aliases = ['Opus', 'Sonnet', 'Haiku']
    const model: ConfigOption = {
      id: 'model',
      name: 'Model',
      category: 'model',
      type: 'select',
      value: 'opus',
      choices: [
        { value: 'default', name: 'Default', modelId: 'deepseek-chat[1m]' },
        ...aliases.map((name) => ({
          value: name.toLowerCase(),
          name: 'deepseek-chat',
          modelId: 'deepseek-chat',
          description: `Custom ${name} model`,
        })),
        { value: 'fable', name: 'Fable', modelId: 'claude-fable-5-2' },
      ],
    }
    const original = {
      agentId: 'claude-code' as const,
      config: [model],
      levels: {},
      noLevels: ['deepseek-chat', 'opus', 'fable'],
      remembered: { model: 'opus', effort: 'high' },
      pinned: ['sonnet'],
      observedAt: 123,
    }
    file.save({
      version: 1,
      agents: { 'claude-code': original },
      configFingerprints: { 'claude-code': 'old' },
    })
    await file.flush()
    expect((await load(true)).get('claude-code')?.config).toEqual([model])
    const store = await load()
    expect(store.get('claude-code')).toMatchObject({
      remembered: original.remembered,
      pinned: original.pinned,
      noLevels: ['fable'],
      provisional: true,
    })
    expect(store.get('claude-code')?.config[0]?.choices).toEqual([
      { value: 'default', name: 'Default' },
      ...aliases.map((name) => ({ value: name.toLowerCase(), name })),
      { value: 'fable', name: 'Fable', modelId: 'claude-fable-5-2' },
    ])
    expect(store.configFingerprint('claude-code')).toBeNull()
    await store.flush()
    expect((await load()).get('claude-code')).toEqual(store.get('claude-code'))
    // A subsequent native observation is authoritative, even if its user-defined aliases match.
    store.started('claude-code', [model], dir)
    await store.flush()
    expect((await load()).get('claude-code')?.config).toEqual([model])
  })

  it('keeps the native Claude model catalog when a provider session reports its own models', async () => {
    const { sessions, repoDir, optionsStore } = await createHarness()
    const native: ConfigOption = {
      id: 'model',
      name: 'Model',
      category: 'model',
      type: 'select',
      value: 'opus',
      choices: [
        { value: 'opus', name: 'Opus' },
        { value: 'sonnet', name: 'Sonnet' },
        { value: 'haiku', name: 'Haiku' },
      ],
    }
    optionsStore.started('claude-code', [native], repoDir)
    const prepared = await sessions.prepare(
      {
        agentId: 'claude-code',
        projectPath: repoDir,
        provider: { providerId: 'deepseek', model: 'deepseek-chat' },
      },
      'win-1',
    )
    expect(prepared.prepared?.config[0]?.value).toBe('deepseek-chat')
    expect(optionsStore.get('claude-code')?.config).toEqual([native])
  })

  it('未指定 provider 且未配置服务商时保持零侵入透传；仅显式 provider: null 才启用官方隔离', async () => {
    const { sessions, repoDir, receivedOptions } = await createHarness()

    // 默认未选服务商（provider 省略）
    await sessions.prepare({ agentId: 'claude-code', projectPath: repoDir }, 'win-1')
    expect(receivedOptions[0].providerLaunch).toBeUndefined()
    expect(receivedOptions[0].officialProviderIsolation).toBeUndefined()

    // 显式切回官方（provider: null）
    await sessions.prepare(
      { agentId: 'claude-code', projectPath: repoDir, provider: null, replace: true },
      'win-1',
    )
    expect(receivedOptions[1].providerLaunch).toBeUndefined()
    expect(receivedOptions[1].officialProviderIsolation).toBe(true)
  })

  it('第三方服务商会话遇到 auth_required 绝不锁死智能体全局登录态', async () => {
    const { sessions, repoDir, authRequired } = await createHarness({
      newSessionError: new AgentRequestError('auth_required', 'Invalid API key 401'),
    })

    await expect(
      sessions.prepare(
        {
          agentId: 'claude-code',
          projectPath: repoDir,
          provider: { providerId: 'deepseek', model: 'deepseek-chat' },
        },
        'win-1',
      ),
    ).rejects.toThrow(/Invalid API key 401/)

    expect(authRequired).not.toHaveBeenCalled()
  })

  it('第三方服务商会话启动时跳过历史记忆的官方模型，绝不覆写服务商模型', async () => {
    const { sessions, repoDir, receivedOptions, setConfigCalls, signedIn } = await createHarness({
      rememberedModel: 'claude-opus-4-1',
    })

    await sessions.prepare(
      {
        agentId: 'claude-code',
        projectPath: repoDir,
        provider: { providerId: 'deepseek', model: 'deepseek-chat' },
      },
      'win-1',
    )

    expect(receivedOptions[0].providerLaunch?.claudeFlagEnv?.ANTHROPIC_MODEL).toBe('deepseek-chat')
    expect(
      setConfigCalls.some((c) => c.optionId === 'model' && c.value === 'claude-opus-4-1'),
    ).toBe(false)
    // 使用第三方服务商不篡改全局官方 signedIn 状态。
    expect(signedIn).not.toHaveBeenCalled()
  })

  it('DeepSeek 静态服务商会话装配 dshProvider、跳过官方记忆模型覆写，且 401 绝不锁死全局登录态', async () => {
    const { sessions, repoDir, receivedOptions, setConfigCalls, signedIn } = await createHarness({
      agentId: 'deepseek',
      rememberedModel: 'claude-opus-4-1',
      providerOverrides: {
        endpoints: {
          anthropic: 'https://api.deepseek.com/anthropic',
          chat: 'https://api.deepseek.com/v1',
        },
      },
    })

    // 1) 未指定 provider 时零侵入透传（不注入 providerLaunch）
    await sessions.prepare({ agentId: 'deepseek', projectPath: repoDir }, 'win-1')
    expect(receivedOptions[0].providerLaunch).toBeUndefined()

    // 2) 显式选用静态服务商时装配 dshProvider 且跳过官方记忆模型覆写、不触发 signedIn
    setConfigCalls.length = 0
    signedIn.mockClear()
    await sessions.prepare(
      {
        agentId: 'deepseek',
        projectPath: repoDir,
        provider: { providerId: 'deepseek', model: 'deepseek-chat' },
        replace: true,
      },
      'win-1',
    )
    expect(receivedOptions[1].providerLaunch?.dshProvider).toMatchObject({
      providerKey: 'kettu_deepseek',
      api: 'openai-completions',
      baseUrl: 'https://api.deepseek.com/v1',
      model: 'deepseek-chat',
      apiKey: 'sk-ds-test-key',
    })
    expect(
      setConfigCalls.some((c) => c.optionId === 'model' && c.value === 'claude-opus-4-1'),
    ).toBe(false)
    expect(signedIn).not.toHaveBeenCalled()

    // 3) DeepSeek 第三方服务商会话遇 auth_required 绝不调用 agents.authRequired 锁死全局登录态
    const failing = await createHarness({
      agentId: 'deepseek',
      newSessionError: new AgentRequestError('auth_required', '401 invalid custom key'),
      providerOverrides: {
        endpoints: { chat: 'https://api.deepseek.com/v1' },
      },
    })
    await expect(
      failing.sessions.prepare(
        {
          agentId: 'deepseek',
          projectPath: failing.repoDir,
          provider: { providerId: 'deepseek', model: 'deepseek-chat' },
        },
        'win-1',
      ),
    ).rejects.toThrow(/401 invalid custom key/)
    expect(failing.authRequired).not.toHaveBeenCalled()
  })
})
