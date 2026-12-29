import { randomBytes } from 'node:crypto'
import { mkdir, mkdtemp, readFile, rm, writeFile } from 'node:fs/promises'
import os from 'node:os'
import path from 'node:path'
import { afterEach, describe, expect, it, vi } from 'vitest'
import { encodeProviderModelChoice, type AgentProvidersConfig } from '@shared/agent-providers'
import type { ModelProvider } from '@shared/providers'
import type { AgentId } from '@shared/thread'
import { configBackupsLedgerFile, SealedConfigBackups } from '../config-backup'
import { AgentRequestError } from '../connection'
import { AgentProviderManager } from './manager'
import type { ImportProviderPayload, ProviderLibraryPort } from './port'

const tempDirs: string[] = []

async function makeTempDir(): Promise<string> {
  const dir = await mkdtemp(path.join(os.tmpdir(), 'tutti-agent-providers-mgr-'))
  tempDirs.push(dir)
  return dir
}

function makeProvider(overrides: Partial<ModelProvider> = {}): ModelProvider {
  return {
    id: 'magpie',
    name: 'Magpie Local',
    icon: 'custom',
    kind: 'local',
    presetId: null,
    followPresetUpdates: false,
    endpoints: {
      anthropic: 'http://127.0.0.1:3425',
      chat: 'http://127.0.0.1:3425/v1',
    },
    authKind: 'bearer',
    headers: {},
    isLocal: true,
    key: { set: true, last4: 'code' },
    currency: null,
    balanceSpec: null,
    balance: null,
    budget: null,
    models: [
      {
        id: 'claude-sonnet-4-5',
        name: 'Claude Sonnet 4.5',
        contextWindow: 200_000,
        price: null,
        enabled: true,
        source: 'custom',
      },
    ],
    status: { state: 'connected', checkedAt: 1, latencyMs: 10, error: null },
    createdAt: 1,
    updatedAt: 1,
    ...overrides,
  }
}

afterEach(async () => {
  await Promise.all(tempDirs.splice(0).map((dir) => rm(dir, { recursive: true, force: true })))
})

describe('AgentProviderManager 纯静态直连与 OpenCode 进程注入', () => {
  it('prepareSessionLaunch 静态直连上游且保留本机反代令牌，支持连续多次调用无租约吊销', async () => {
    const root = await makeTempDir()
    const provider = makeProvider()
    const persisted: Partial<Record<AgentId, AgentProvidersConfig>> = {
      'claude-code': {
        bindings: [{ providerId: 'magpie', mainModel: 'claude-sonnet-4-5' }],
      },
    }
    const key = randomBytes(32)
    const manager = new AgentProviderManager({
      agents: {
        harnessOf: (id) => (id === 'claude-code' ? 'claude-code' : null),
        nameOf: () => 'Claude Code',
        envOf: () => ({}),
        configDirOf: () => null,
        listAgentIds: () => ['claude-code'],
      },
      persistence: {
        read: (id) => persisted[id] ?? { bindings: [] },
        write: async (id, cfg) => {
          persisted[id] = cfg
        },
        readAll: () => ({ ...persisted }),
      },
      platform: 'darwin',
      home: root,
      port: {
        listProviders: async () => [provider],
        getProvider: async (id) => (id === provider.id ? provider : null),
        listPresets: async () => [],
        readProviderKey: async () => 'local-claude-code',
        importProvider: async () => provider,
      },
      backups: new SealedConfigBackups({
        folder: path.join(root, 'backups'),
        ledger: configBackupsLedgerFile(path.join(root, 'backups.json'), () => {}),
        log: () => {},
        key: () => key,
      }),
    })

    const first = await manager.prepareSessionLaunch({
      agentId: 'claude-code',
      providerId: 'magpie',
      model: 'claude-sonnet-4-5',
    })
    const second = await manager.prepareSessionLaunch({
      agentId: 'claude-code',
      providerId: 'magpie',
      model: 'claude-sonnet-4-5',
    })
    expect(first.launch.claudeFlagEnv).toMatchObject({
      ANTHROPIC_BASE_URL: 'http://127.0.0.1:3425',
      ANTHROPIC_AUTH_TOKEN: 'local-claude-code',
      ANTHROPIC_API_KEY: '',
      ANTHROPIC_MODEL: 'claude-sonnet-4-5',
    })
    expect(second.launch.claudeFlagEnv).toEqual(first.launch.claudeFlagEnv)

    const pinned = {
      agentId: 'claude-code',
      providerId: 'magpie',
      model: 'claude-sonnet-4-5',
      requireBoundModel: true,
    } as const
    expect((await manager.prepareSessionLaunch(pinned)).model).toBe(pinned.model)
    await expect(manager.prepareSessionLaunch({ ...pinned, model: 'missing' })).rejects.toThrow(
      /no longer available/,
    )
    provider.models[0].enabled = false
    await expect(manager.prepareSessionLaunch(pinned)).rejects.toThrow(/no longer available/)
    provider.models[0].enabled = true
    persisted['claude-code'] = { bindings: [] }
    await expect(manager.prepareSessionLaunch(pinned)).rejects.toThrow(/no longer available/)
  })

  it('OpenCode 绑定和底层密钥变更时实时刷新 OPENCODE_CONFIG_CONTENT 镜像并触发 env 刷新回调', async () => {
    const root = await makeTempDir()
    let secret = 'sk-opencode-v1'
    const provider = makeProvider({
      id: 'deepseek',
      name: 'DeepSeek',
      kind: 'preset',
      isLocal: false,
      endpoints: { anthropic: 'https://api.deepseek.com/anthropic' },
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
    })
    const listeners = new Set<() => void>()
    const persisted: Partial<Record<AgentId, AgentProvidersConfig>> = {}
    const onOpenCodeEnvChanged = vi.fn()
    const key = randomBytes(32)
    const manager = new AgentProviderManager({
      agents: {
        harnessOf: (id) => (id === 'opencode' ? 'opencode' : null),
        nameOf: () => 'OpenCode',
        envOf: () => ({}),
        configDirOf: () => null,
        listAgentIds: () => ['opencode'],
      },
      persistence: {
        read: (id) => persisted[id] ?? { bindings: [] },
        write: async (id, cfg) => {
          persisted[id] = cfg
        },
        readAll: () => ({ ...persisted }),
      },
      platform: 'darwin',
      home: root,
      port: {
        listProviders: async () => [provider],
        getProvider: async (id) => (id === 'deepseek' ? provider : null),
        listPresets: async () => [],
        readProviderKey: async () => secret,
        importProvider: async () => provider,
        onProvidersChanged: (listener) => {
          listeners.add(listener)
          return () => listeners.delete(listener)
        },
      },
      backups: new SealedConfigBackups({
        folder: path.join(root, 'backups'),
        ledger: configBackupsLedgerFile(path.join(root, 'backups.json'), () => {}),
        log: () => {},
        key: () => key,
      }),
      onOpenCodeEnvChanged,
    })

    await manager.refreshOpenCodeCache(false)
    expect(manager.launchEnv('opencode', { FOO: '1' })).toEqual({ FOO: '1' })

    await manager.setSelectedProviders('opencode', [
      { providerId: 'deepseek', mainModel: 'deepseek-chat' },
    ])
    expect(onOpenCodeEnvChanged).toHaveBeenCalledTimes(1)

    const env1 = manager.launchEnv('opencode', {
      OPENCODE_CONFIG_CONTENT: JSON.stringify({ skills: { paths: ['/tmp/kettu-skills'] } }),
    })
    const cfg1 = JSON.parse(env1.OPENCODE_CONFIG_CONTENT!)
    expect(cfg1.skills).toEqual({ paths: ['/tmp/kettu-skills'] })
    expect(cfg1.provider.kettu_deepseek.options).toMatchObject({
      baseURL: 'https://api.deepseek.com/anthropic',
      apiKey: 'sk-opencode-v1',
      headers: { Authorization: 'Bearer sk-opencode-v1' },
    })

    // 底层服务商更换密钥后，自动通知刷新并更新镜像。
    secret = 'sk-opencode-v2'
    for (const listener of listeners) listener()
    await vi.waitFor(() => expect(onOpenCodeEnvChanged).toHaveBeenCalledTimes(2))
    const cfg2 = JSON.parse(manager.launchEnv('opencode', {}).OPENCODE_CONFIG_CONTENT!)
    expect(cfg2.provider.kettu_deepseek.options.apiKey).toBe('sk-opencode-v2')
    expect(cfg2.provider.kettu_deepseek.options.headers.Authorization).toBe('Bearer sk-opencode-v2')
  })

  it('notifies and awaits onOpenCodeEnvChanged when ensureOpenCodeProviderCached or prepareSessionLaunch backfills openCodeCache (#5525)', async () => {
    const root = await makeTempDir()
    const deepseek = makeProvider({
      id: 'deepseek',
      name: 'DeepSeek',
      endpoints: { anthropic: 'https://api.deepseek.com/anthropic' },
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
    })
    const events: string[] = []
    const onOpenCodeEnvChanged = vi.fn(async (agentId: AgentId) => {
      events.push(`start:${agentId}`)
      await Promise.resolve()
      events.push(`done:${agentId}`)
    })
    const persisted: Partial<Record<AgentId, AgentProvidersConfig>> = {}
    const key = randomBytes(32)
    const manager = new AgentProviderManager({
      agents: {
        harnessOf: (id) => (id === 'opencode' ? 'opencode' : null),
        nameOf: () => 'OpenCode',
        envOf: () => ({}),
        configDirOf: () => null,
        listAgentIds: () => ['opencode'],
      },
      persistence: {
        read: (id) => persisted[id] ?? { bindings: [] },
        write: async (id, cfg) => {
          persisted[id] = cfg
        },
        readAll: () => ({ ...persisted }),
      },
      platform: 'darwin',
      home: root,
      port: {
        listProviders: async () => [deepseek],
        getProvider: async (id) => (id === 'deepseek' ? deepseek : null),
        listPresets: async () => [],
        readProviderKey: async () => 'sk-opencode-backfill',
        importProvider: async () => deepseek,
      },
      backups: new SealedConfigBackups({
        folder: path.join(root, 'backups'),
        ledger: configBackupsLedgerFile(path.join(root, 'backups.json'), () => {}),
        log: () => {},
        key: () => key,
      }),
      onOpenCodeEnvChanged,
    })

    // Cache starts empty (e.g. provider selected before binding cache refresh or newly added model).
    await manager.refreshOpenCodeCache(false)
    expect(manager.launchEnv('opencode', {})).toEqual({})

    // 1) Pre-warming before ensureReady populates openCodeCache and awaits onOpenCodeEnvChanged.
    await manager.ensureOpenCodeProviderCached('opencode', {
      providerId: 'deepseek',
      model: 'deepseek-chat',
    })
    expect(onOpenCodeEnvChanged).toHaveBeenCalledTimes(1)
    expect(events).toEqual(['start:opencode', 'done:opencode'])
    const cfg1 = JSON.parse(manager.launchEnv('opencode', {}).OPENCODE_CONFIG_CONTENT!)
    expect(cfg1.provider.kettu_deepseek.models['deepseek-chat']).toBeDefined()

    // 2) Subsequent prepareSessionLaunch for the same provider & model does not notify again.
    await manager.prepareSessionLaunch({
      agentId: 'opencode',
      providerId: 'deepseek',
      model: 'deepseek-chat',
    })
    expect(onOpenCodeEnvChanged).toHaveBeenCalledTimes(1)

    // 3) Selecting a newly added model not yet in the cached entry updates the entry and notifies.
    await manager.prepareSessionLaunch({
      agentId: 'opencode',
      providerId: 'deepseek',
      model: 'deepseek-reasoner',
    })
    expect(onOpenCodeEnvChanged).toHaveBeenCalledTimes(2)
    const cfg2 = JSON.parse(manager.launchEnv('opencode', {}).OPENCODE_CONFIG_CONTENT!)
    expect(cfg2.provider.kettu_deepseek.models['deepseek-chat']).toBeDefined()
    expect(cfg2.provider.kettu_deepseek.models['deepseek-reasoner']).toBeDefined()
  })

  it('refreshOpenCodeCache honors probed protocol availability, keeps session dynamic models, and avoids spurious restarts (#7752)', async () => {
    const root = await makeTempDir()
    let secret = 'sk-multi-v1'
    let provider = makeProvider({
      id: 'multi-proto',
      name: 'Multi Protocol Gateway',
      kind: 'custom',
      isLocal: false,
      endpoints: {
        anthropic: 'https://gw.example.com/anthropic',
        chat: 'https://gw.example.com/v1',
      },
      models: [
        {
          id: 'model-default',
          name: 'Default Model',
          contextWindow: 128_000,
          price: null,
          enabled: true,
          source: 'custom',
        },
      ],
      status: {
        state: 'connected',
        checkedAt: 1,
        latencyMs: 12,
        error: null,
        protocols: {
          anthropic: {
            protocol: 'anthropic',
            status: 'error',
            url: 'https://gw.example.com/anthropic',
            latencyMs: null,
            error: '502',
          },
          chat: {
            protocol: 'chat',
            status: 'ok',
            url: 'https://gw.example.com/v1',
            latencyMs: 12,
            error: null,
          },
        },
      },
    })
    const listeners = new Set<() => void>()
    const persisted: Partial<Record<AgentId, AgentProvidersConfig>> = {
      opencode: {
        bindings: [{ providerId: 'multi-proto', mainModel: 'model-default' }],
      },
    }
    const onOpenCodeEnvChanged = vi.fn()
    const key = randomBytes(32)
    const manager = new AgentProviderManager({
      agents: {
        harnessOf: (id) => (id === 'opencode' ? 'opencode' : null),
        nameOf: () => 'OpenCode',
        envOf: () => ({}),
        configDirOf: () => null,
        listAgentIds: () => ['opencode'],
      },
      persistence: {
        read: (id) => persisted[id] ?? { bindings: [] },
        write: async (id, cfg) => {
          persisted[id] = cfg
        },
        readAll: () => ({ ...persisted }),
      },
      platform: 'darwin',
      home: root,
      port: {
        listProviders: async () => [provider],
        getProvider: async (id) => (id === provider.id ? provider : null),
        listPresets: async () => [],
        readProviderKey: async () => secret,
        importProvider: async () => provider,
        onProvidersChanged: (listener) => {
          listeners.add(listener)
          return () => listeners.delete(listener)
        },
      },
      backups: new SealedConfigBackups({
        folder: path.join(root, 'backups'),
        ledger: configBackupsLedgerFile(path.join(root, 'backups.json'), () => {}),
        log: () => {},
        key: () => key,
      }),
      onOpenCodeEnvChanged,
    })

    // 1) Initial cache refresh picks the verified chat endpoint instead of failing anthropic.
    await manager.refreshOpenCodeCache(false)
    const initialCfg = JSON.parse(manager.launchEnv('opencode', {}).OPENCODE_CONFIG_CONTENT!)
    expect(initialCfg.provider['kettu_multi-proto']).toMatchObject({
      npm: '@ai-sdk/openai-compatible',
      options: {
        baseURL: 'https://gw.example.com/v1',
        apiKey: 'sk-multi-v1',
      },
    })
    expect(onOpenCodeEnvChanged).not.toHaveBeenCalled()

    // 2) Preparing the default model reuses the exact cached entry without triggering a restart.
    await manager.ensureOpenCodeProviderCached('opencode', {
      providerId: 'multi-proto',
      model: 'model-default',
    })
    await manager.prepareSessionLaunch({
      agentId: 'opencode',
      providerId: 'multi-proto',
      model: 'model-default',
    })
    expect(onOpenCodeEnvChanged).not.toHaveBeenCalled()

    // 3) Sessions launching unlisted dynamic models add them on the verified chat protocol.
    await manager.ensureOpenCodeProviderCached('opencode', {
      providerId: 'multi-proto',
      model: 'session-dyn-b',
    })
    await manager.prepareSessionLaunch({
      agentId: 'opencode',
      providerId: 'multi-proto',
      model: 'session-dyn-a',
    })
    expect(onOpenCodeEnvChanged).toHaveBeenCalledTimes(2)

    // 4) Unrelated provider broadcasts (e.g. balance update) keep chat and dynamic models with no restart.
    provider = {
      ...provider,
      balance: {
        total: 42,
        currency: 'USD',
        unlimited: false,
        fetchedAt: 2,
        error: null,
      },
    }
    for (const listener of listeners) listener()
    await manager.refreshOpenCodeCache(true)
    expect(onOpenCodeEnvChanged).toHaveBeenCalledTimes(2)
    const afterBroadcast = JSON.parse(manager.launchEnv('opencode', {}).OPENCODE_CONFIG_CONTENT!)
    expect(afterBroadcast.provider['kettu_multi-proto']).toMatchObject({
      npm: '@ai-sdk/openai-compatible',
      options: {
        baseURL: 'https://gw.example.com/v1',
        apiKey: 'sk-multi-v1',
      },
    })
    expect(afterBroadcast.provider['kettu_multi-proto'].models['model-default']).toBeDefined()
    expect(afterBroadcast.provider['kettu_multi-proto'].models['session-dyn-a']).toBeDefined()
    expect(afterBroadcast.provider['kettu_multi-proto'].models['session-dyn-b']).toBeDefined()

    // 5) Real credential updates still trigger a refresh while keeping chat and dynamic models.
    secret = 'sk-multi-v2'
    for (const listener of listeners) listener()
    await vi.waitFor(() => expect(onOpenCodeEnvChanged).toHaveBeenCalledTimes(3))
    const afterKeyChange = JSON.parse(manager.launchEnv('opencode', {}).OPENCODE_CONFIG_CONTENT!)
    expect(afterKeyChange.provider['kettu_multi-proto']).toMatchObject({
      npm: '@ai-sdk/openai-compatible',
      options: {
        baseURL: 'https://gw.example.com/v1',
        apiKey: 'sk-multi-v2',
      },
    })
    expect(afterKeyChange.provider['kettu_multi-proto'].models['session-dyn-a']).toBeDefined()
    expect(afterKeyChange.provider['kettu_multi-proto'].models['session-dyn-b']).toBeDefined()
    manager.dispose()
  })

  it('refreshOpenCodeCache respects model protocol constraints and retains active session protocol until unavailable (#7752)', async () => {
    const root = await makeTempDir()
    let provider = makeProvider({
      id: 'dual-model',
      name: 'Dual Model Provider',
      kind: 'custom',
      isLocal: false,
      endpoints: {
        anthropic: 'https://dual.example.com/anthropic',
        chat: 'https://dual.example.com/v1',
      },
      models: [
        {
          id: 'claude-native',
          name: 'Claude Native',
          contextWindow: 200_000,
          price: null,
          enabled: true,
          source: 'custom',
          protocols: ['anthropic'],
        },
        {
          id: 'gpt-chat-only',
          name: 'GPT Chat Only',
          contextWindow: 128_000,
          price: null,
          enabled: true,
          source: 'custom',
          protocols: ['chat'],
        },
      ],
      status: {
        state: 'connected',
        checkedAt: 1,
        latencyMs: 10,
        error: null,
        protocols: {
          anthropic: {
            protocol: 'anthropic',
            status: 'ok',
            url: 'https://dual.example.com/anthropic',
            latencyMs: 10,
            error: null,
          },
          chat: {
            protocol: 'chat',
            status: 'ok',
            url: 'https://dual.example.com/v1',
            latencyMs: 12,
            error: null,
          },
        },
      },
    })
    const persisted: Partial<Record<AgentId, AgentProvidersConfig>> = {
      opencode: {
        bindings: [{ providerId: 'dual-model', mainModel: 'gpt-chat-only' }],
      },
    }
    const onOpenCodeEnvChanged = vi.fn()
    const key = randomBytes(32)
    const manager = new AgentProviderManager({
      agents: {
        harnessOf: (id) => (id === 'opencode' ? 'opencode' : null),
        nameOf: () => 'OpenCode',
        envOf: () => ({}),
        configDirOf: () => null,
        listAgentIds: () => ['opencode'],
      },
      persistence: {
        read: (id) => persisted[id] ?? { bindings: [] },
        write: async (id, cfg) => {
          persisted[id] = cfg
        },
        readAll: () => ({ ...persisted }),
      },
      platform: 'darwin',
      home: root,
      port: {
        listProviders: async () => [provider],
        getProvider: async (id) => (id === provider.id ? provider : null),
        listPresets: async () => [],
        readProviderKey: async () => 'sk-dual',
        importProvider: async () => provider,
      },
      backups: new SealedConfigBackups({
        folder: path.join(root, 'backups'),
        ledger: configBackupsLedgerFile(path.join(root, 'backups.json'), () => {}),
        log: () => {},
        key: () => key,
      }),
      onOpenCodeEnvChanged,
    })

    // 1) Binding whose mainModel restricts protocols to ['chat'] uses chat even when anthropic is ok.
    await manager.refreshOpenCodeCache(false)
    const cfg1 = JSON.parse(manager.launchEnv('opencode', {}).OPENCODE_CONFIG_CONTENT!)
    expect(cfg1.provider['kettu_dual-model']).toMatchObject({
      npm: '@ai-sdk/openai-compatible',
      options: { baseURL: 'https://dual.example.com/v1' },
    })

    // 2) Switching binding mainModel to claude-native switches cache to anthropic.
    await manager.updateBinding('opencode', {
      providerId: 'dual-model',
      mainModel: 'claude-native',
    })
    expect(onOpenCodeEnvChanged).toHaveBeenCalledTimes(1)
    const cfg2 = JSON.parse(manager.launchEnv('opencode', {}).OPENCODE_CONFIG_CONTENT!)
    expect(cfg2.provider['kettu_dual-model']).toMatchObject({
      npm: '@ai-sdk/anthropic',
      options: { baseURL: 'https://dual.example.com/anthropic/v1' },
    })

    // 3) Starting a session on gpt-chat-only switches the cached entry to chat; background refresh
    // must keep chat instead of reverting to binding.mainModel's anthropic protocol.
    await manager.ensureOpenCodeProviderCached('opencode', {
      providerId: 'dual-model',
      model: 'gpt-chat-only',
    })
    expect(onOpenCodeEnvChanged).toHaveBeenCalledTimes(2)
    await manager.refreshOpenCodeCache(true)
    expect(onOpenCodeEnvChanged).toHaveBeenCalledTimes(2)
    const cfg3 = JSON.parse(manager.launchEnv('opencode', {}).OPENCODE_CONFIG_CONTENT!)
    expect(cfg3.provider['kettu_dual-model']).toMatchObject({
      npm: '@ai-sdk/openai-compatible',
      options: { baseURL: 'https://dual.example.com/v1' },
    })

    // 4) If chat later probes as error while anthropic stays ok, refresh falls back to anthropic.
    provider = {
      ...provider,
      status: {
        ...provider.status,
        protocols: {
          anthropic: {
            protocol: 'anthropic',
            status: 'ok',
            url: 'https://dual.example.com/anthropic',
            latencyMs: 10,
            error: null,
          },
          chat: {
            protocol: 'chat',
            status: 'error',
            url: 'https://dual.example.com/v1',
            latencyMs: null,
            error: '503',
          },
        },
      },
    }
    await manager.refreshOpenCodeCache(true)
    expect(onOpenCodeEnvChanged).toHaveBeenCalledTimes(3)
    const cfg4 = JSON.parse(manager.launchEnv('opencode', {}).OPENCODE_CONFIG_CONTENT!)
    expect(cfg4.provider['kettu_dual-model']).toMatchObject({
      npm: '@ai-sdk/anthropic',
      options: { baseURL: 'https://dual.example.com/anthropic/v1' },
    })
    manager.dispose()
  })

  it('retains unbound session-cached OpenCode entries across provider refreshes and evicts them on disconnect or removal (#7752)', async () => {
    const root = await makeTempDir()
    let available: ModelProvider | null = makeProvider({
      id: 'ephemeral',
      name: 'Ephemeral Provider',
      kind: 'custom',
      isLocal: false,
      endpoints: {
        anthropic: 'https://ephemeral.example.com/anthropic',
        chat: 'https://ephemeral.example.com/v1',
      },
      models: [
        {
          id: 'm-base',
          name: 'Base Model',
          contextWindow: 128_000,
          price: null,
          enabled: true,
          source: 'custom',
        },
      ],
      status: {
        state: 'connected',
        checkedAt: 1,
        latencyMs: 8,
        error: null,
        protocols: {
          anthropic: {
            protocol: 'anthropic',
            status: 'unsupported',
            url: null,
            latencyMs: null,
            error: '404',
          },
          chat: {
            protocol: 'chat',
            status: 'ok',
            url: 'https://ephemeral.example.com/v1',
            latencyMs: 8,
            error: null,
          },
        },
      },
    })
    const persisted: Partial<Record<AgentId, AgentProvidersConfig>> = {}
    const onOpenCodeEnvChanged = vi.fn()
    const key = randomBytes(32)
    const manager = new AgentProviderManager({
      agents: {
        harnessOf: (id) => (id === 'opencode' ? 'opencode' : null),
        nameOf: () => 'OpenCode',
        envOf: () => ({}),
        configDirOf: () => null,
        listAgentIds: () => ['opencode'],
      },
      persistence: {
        read: (id) => persisted[id] ?? { bindings: [] },
        write: async (id, cfg) => {
          persisted[id] = cfg
        },
        readAll: () => ({ ...persisted }),
      },
      platform: 'darwin',
      home: root,
      port: {
        listProviders: async () => (available ? [available] : []),
        getProvider: async (id) => (available?.id === id ? available : null),
        listPresets: async () => [],
        readProviderKey: async () => 'sk-ephemeral',
        importProvider: async () => available!,
      },
      backups: new SealedConfigBackups({
        folder: path.join(root, 'backups'),
        ledger: configBackupsLedgerFile(path.join(root, 'backups.json'), () => {}),
        log: () => {},
        key: () => key,
      }),
      onOpenCodeEnvChanged,
    })

    await manager.refreshOpenCodeCache(false)
    await manager.ensureOpenCodeProviderCached('opencode', {
      providerId: 'ephemeral',
      model: 'm-dynamic',
    })
    expect(onOpenCodeEnvChanged).toHaveBeenCalledTimes(1)

    // Background refresh keeps the unbound session entry on verified chat without restarting.
    await manager.refreshOpenCodeCache(true)
    expect(onOpenCodeEnvChanged).toHaveBeenCalledTimes(1)
    const cfg1 = JSON.parse(manager.launchEnv('opencode', {}).OPENCODE_CONFIG_CONTENT!)
    expect(cfg1.provider.kettu_ephemeral.npm).toBe('@ai-sdk/openai-compatible')
    expect(cfg1.provider.kettu_ephemeral.models['m-dynamic']).toBeDefined()

    // Binding and then disconnecting removes the provider from openCodeCache cleanly.
    await manager.setSelectedProviders('opencode', [{ providerId: 'ephemeral' }])
    expect(onOpenCodeEnvChanged).toHaveBeenCalledTimes(1)
    await manager.disconnectProvider('opencode', 'ephemeral')
    expect(onOpenCodeEnvChanged).toHaveBeenCalledTimes(2)
    expect(manager.launchEnv('opencode', {})).toEqual({})

    // Re-caching as unbound and then deleting the provider evicts it on refresh.
    await manager.ensureOpenCodeProviderCached('opencode', {
      providerId: 'ephemeral',
      model: 'm-dynamic',
    })
    expect(onOpenCodeEnvChanged).toHaveBeenCalledTimes(3)
    available = null
    await manager.refreshOpenCodeCache(true)
    expect(onOpenCodeEnvChanged).toHaveBeenCalledTimes(4)
    expect(manager.launchEnv('opencode', {})).toEqual({})
    manager.dispose()
  })

  it('只读导入保留本机反代令牌与 authKind，且终端直写对本机反代完整落盘令牌并加密备份', async () => {
    const root = await makeTempDir()
    const claudeDir = path.join(root, '.claude')
    await mkdir(claudeDir, { recursive: true })
    const settingsPath = path.join(claudeDir, 'settings.json')
    const rawSettings = JSON.stringify(
      {
        env: {
          ANTHROPIC_BASE_URL: 'http://127.0.0.1:3425',
          ANTHROPIC_AUTH_TOKEN: 'magpie-short-key',
          ANTHROPIC_MODEL: 'claude-sonnet-4-5',
        },
      },
      null,
      2,
    )
    await writeFile(settingsPath, rawSettings)

    const importedPayloads: ImportProviderPayload[] = []
    let storedProvider: ModelProvider | null = null
    let storedSecret: string | null = null
    const port: ProviderLibraryPort = {
      listProviders: async () => (storedProvider ? [storedProvider] : []),
      getProvider: async (id) => (storedProvider?.id === id ? storedProvider : null),
      listPresets: async () => [],
      readProviderKey: async () => storedSecret,
      importProvider: async (input) => {
        importedPayloads.push(input)
        storedSecret = input.key ?? null
        storedProvider = makeProvider({
          id: 'magpie-imported',
          name: input.name,
          endpoints: input.endpoints,
          authKind: input.authKind ?? 'bearer',
          isLocal: true,
        })
        return storedProvider
      },
    }
    const persisted: Partial<Record<AgentId, AgentProvidersConfig>> = {}
    const key = randomBytes(32)
    const manager = new AgentProviderManager({
      agents: {
        harnessOf: (id) => (id === 'claude-code' ? 'claude-code' : null),
        nameOf: () => 'Claude Code',
        envOf: () => ({}),
        configDirOf: () => null,
        listAgentIds: () => ['claude-code'],
      },
      persistence: {
        read: (id) => persisted[id] ?? { bindings: [] },
        write: async (id, cfg) => {
          persisted[id] = cfg
        },
        readAll: () => ({ ...persisted }),
      },
      platform: 'darwin',
      home: root,
      port,
      backups: new SealedConfigBackups({
        folder: path.join(root, 'backups'),
        ledger: configBackupsLedgerFile(path.join(root, 'backups.json'), () => {}),
        log: () => {},
        key: () => key,
      }),
    })

    const { provider } = await manager.importDiscoveredProvider({
      agentId: 'claude-code',
      discoveredId: 'claude:settings.json',
      name: 'Magpie',
    })
    expect(importedPayloads[0]).toMatchObject({
      key: 'magpie-short-key',
      authKind: 'bearer',
    })
    // 导入严格只读，不修改原文件。
    expect(await readFile(settingsPath, 'utf8')).toBe(rawSettings)

    // 显式开启“同时写入终端配置”时，保留本机反代令牌并生成加密备份。
    await manager.updateBinding('claude-code', {
      providerId: provider.id,
      mainModel: 'claude-sonnet-4-5',
      terminal: { enabled: true },
    })
    const written = JSON.parse(await readFile(settingsPath, 'utf8'))
    expect(written.env.ANTHROPIC_AUTH_TOKEN).toBe('magpie-short-key')
    const backups = await manager.listTerminalBackups('claude-code')
    expect(backups.length).toBeGreaterThanOrEqual(1)
  })

  it('binds cross-protocol providers via conversion without requiring mainModel and blocks terminal writes on converted providers', async () => {
    const root = await makeTempDir()
    const chatOnlyProvider = makeProvider({
      id: 'deepseek',
      name: 'DeepSeek',
      kind: 'preset',
      isLocal: false,
      endpoints: { chat: 'https://api.deepseek.com/v1' },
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
    })
    const persisted: Partial<Record<AgentId, AgentProvidersConfig>> = {}
    const key = randomBytes(32)
    const manager = new AgentProviderManager({
      agents: {
        harnessOf: (id) => (id === 'codex' ? 'codex' : null),
        nameOf: () => 'Codex',
        envOf: () => ({}),
        configDirOf: () => null,
        listAgentIds: () => ['codex'],
      },
      persistence: {
        read: (id) => persisted[id] ?? { bindings: [] },
        write: async (id, cfg) => {
          persisted[id] = cfg
        },
        readAll: () => ({ ...persisted }),
      },
      platform: 'darwin',
      home: root,
      port: {
        listProviders: async () => [chatOnlyProvider],
        getProvider: async (id) => (id === 'deepseek' ? chatOnlyProvider : null),
        listPresets: async () => [],
        readProviderKey: async () => 'sk-deepseek-key-1234',
        importProvider: async () => chatOnlyProvider,
      },
      backups: new SealedConfigBackups({
        folder: path.join(root, 'backups'),
        ledger: configBackupsLedgerFile(path.join(root, 'backups.json'), () => {}),
        log: () => {},
        key: () => key,
      }),
    })

    // Codex speaks Responses while DeepSeek here only exposes Chat; binding succeeds via conversion.
    const selected = await manager.setSelectedProviders('codex', [{ providerId: 'deepseek' }])
    expect(selected.bindings).toHaveLength(1)
    expect(selected.bindings[0]?.providerId).toBe('deepseek')

    // Writing a converted provider to terminal config is rejected.
    await expect(
      manager.updateBinding('codex', {
        providerId: 'deepseek',
        terminal: { enabled: true },
      }),
    ).rejects.toThrow(/Converted providers cannot be written to terminal/)

    // Toggling convert off persists cleanly without dropping the binding.
    const updated = await manager.updateBinding('codex', {
      providerId: 'deepseek',
      convert: false,
    })
    expect(updated.bindings[0]?.convert).toBe(false)
  })

  it('syncs legacy defaultSelection.model when updateBinding or setSelectedProviders changes mainModel', async () => {
    const root = await makeTempDir()
    const customProvider = makeProvider({
      id: 'magpie',
      name: 'Magpie',
      kind: 'local',
      isLocal: true,
      endpoints: { responses: 'http://127.0.0.1:3425/v1' },
      models: [
        {
          id: 'codex/model-a',
          name: 'Model A',
          contextWindow: 200_000,
          price: null,
          enabled: true,
          source: 'custom',
        },
        {
          id: 'codex/model-b',
          name: 'Model B',
          contextWindow: 200_000,
          price: null,
          enabled: true,
          source: 'custom',
        },
      ],
    })
    const persisted: Partial<Record<AgentId, AgentProvidersConfig>> = {
      codex: {
        bindings: [{ providerId: 'magpie', mainModel: 'codex/model-a' }],
        defaultSelection: {
          kind: 'provider',
          providerId: 'magpie',
          model: 'codex/model-a',
        },
      },
    }
    const key = randomBytes(32)
    const manager = new AgentProviderManager({
      agents: {
        harnessOf: (id) => (id === 'codex' ? 'codex' : null),
        nameOf: () => 'Codex',
        envOf: () => ({}),
        configDirOf: () => null,
        listAgentIds: () => ['codex'],
      },
      persistence: {
        read: (id) => persisted[id] ?? { bindings: [] },
        write: async (id, cfg) => {
          persisted[id] = cfg
        },
        readAll: () => ({ ...persisted }),
      },
      platform: 'darwin',
      home: root,
      port: {
        listProviders: async () => [customProvider],
        getProvider: async (id) => (id === 'magpie' ? customProvider : null),
        listPresets: async () => [],
        readProviderKey: async () => 'magpie-token',
        importProvider: async () => customProvider,
      },
      backups: new SealedConfigBackups({
        folder: path.join(root, 'backups'),
        ledger: configBackupsLedgerFile(path.join(root, 'backups.json'), () => {}),
        log: () => {},
        key: () => key,
      }),
    })

    // Updating mainModel via updateBinding keeps legacy defaultSelection.model in sync.
    const afterUpdate = await manager.updateBinding('codex', {
      providerId: 'magpie',
      mainModel: 'codex/model-b',
    })
    expect(afterUpdate.bindings[0]?.mainModel).toBe('codex/model-b')
    expect(afterUpdate.defaultSelection).toEqual({
      kind: 'provider',
      providerId: 'magpie',
      model: 'codex/model-b',
    })

    // Clearing mainModel drops the stale model from defaultSelection so fallback logic applies.
    const afterClear = await manager.updateBinding('codex', {
      providerId: 'magpie',
      mainModel: '',
    })
    expect(afterClear.bindings[0]?.mainModel).toBeUndefined()
    expect(afterClear.defaultSelection).toEqual({
      kind: 'provider',
      providerId: 'magpie',
    })

    // Updating mainModel through setSelectedProviders also syncs defaultSelection.model.
    const afterSelect = await manager.setSelectedProviders('codex', [
      { providerId: 'magpie', mainModel: 'codex/model-a' },
    ])
    expect(afterSelect.defaultSelection).toEqual({
      kind: 'provider',
      providerId: 'magpie',
      model: 'codex/model-a',
    })
  })

  it('passes GEMINI_CLI_TRUSTED_FOLDERS_PATH pointing to the user home when launching Gemini CLI on a provider', async () => {
    const root = await makeTempDir()
    const userHome = path.join(root, 'user-home')
    const harnessHomes = path.join(root, 'harness-homes')
    await mkdir(path.join(userHome, '.gemini'), { recursive: true })
    await writeFile(
      path.join(userHome, '.gemini', 'trustedFolders.json'),
      JSON.stringify({ '/repo/dmp': 'TRUST_FOLDER' }),
    )

    const geminiProvider = makeProvider({
      id: 'tokgate',
      name: 'tokgate',
      kind: 'custom',
      isLocal: false,
      authKind: 'x-api-key',
      endpoints: { gemini: 'https://tokgate.example/v1beta' },
      models: [
        {
          id: 'gemini-4-hydrogen',
          name: 'gemini-4-hydrogen',
          contextWindow: 1_000_000,
          price: null,
          enabled: true,
          source: 'custom',
        },
      ],
    })
    const persisted: Partial<Record<AgentId, AgentProvidersConfig>> = {
      gemini: {
        bindings: [{ providerId: 'tokgate', mainModel: 'gemini-4-hydrogen' }],
      },
    }
    const key = randomBytes(32)
    let agentEnv: Record<string, string | undefined> = {}
    const manager = new AgentProviderManager({
      agents: {
        harnessOf: (id) => (id === 'gemini' ? 'gemini' : null),
        nameOf: () => 'Gemini CLI',
        envOf: () => agentEnv,
        configDirOf: () => null,
        listAgentIds: () => ['gemini'],
      },
      persistence: {
        read: (id) => persisted[id] ?? { bindings: [] },
        write: async (id, cfg) => {
          persisted[id] = cfg
        },
        readAll: () => ({ ...persisted }),
      },
      platform: 'darwin',
      home: userHome,
      harnessHomes,
      port: {
        listProviders: async () => [geminiProvider],
        getProvider: async (id) => (id === 'tokgate' ? geminiProvider : null),
        listPresets: async () => [],
        readProviderKey: async () => 'tokgate-key',
        importProvider: async () => geminiProvider,
      },
      backups: new SealedConfigBackups({
        folder: path.join(root, 'backups'),
        ledger: configBackupsLedgerFile(path.join(root, 'backups.json'), () => {}),
        log: () => {},
        key: () => key,
      }),
    })

    const resolved = await manager.prepareSessionLaunch({
      agentId: 'gemini',
      providerId: 'tokgate',
      model: 'gemini-4-hydrogen',
    })
    expect(resolved.launch.env.GEMINI_CLI_HOME).toBe(path.join(harnessHomes, 'gemini', 'gemini'))
    expect(resolved.launch.env.GEMINI_CLI_TRUSTED_FOLDERS_PATH).toBe(
      path.join(userHome, '.gemini', 'trustedFolders.json'),
    )

    // Explicit user GEMINI_CLI_TRUSTED_FOLDERS_PATH is preserved rather than overwritten.
    agentEnv = { GEMINI_CLI_TRUSTED_FOLDERS_PATH: '/custom/trusted.json' }
    const resolvedCustom = await manager.prepareSessionLaunch({
      agentId: 'gemini',
      providerId: 'tokgate',
      model: 'gemini-4-hydrogen',
    })
    expect(resolvedCustom.launch.env.GEMINI_CLI_TRUSTED_FOLDERS_PATH).toBeUndefined()

    // Untrusted (held) folder uses a separate held provider home with ignoreLocalEnv + folderTrust
    // enabled and omits GEMINI_CLI_TRUSTED_FOLDERS_PATH so folderConfigOff's empty trust list wins.
    agentEnv = {}
    const resolvedHeld = await manager.prepareSessionLaunch({
      agentId: 'gemini',
      providerId: 'tokgate',
      model: 'gemini-4-hydrogen',
      projectTrusted: false,
    })
    expect(resolvedHeld.launch.env.GEMINI_CLI_HOME).toBe(
      path.join(harnessHomes, 'gemini', 'gemini-held'),
    )
    expect(resolvedHeld.launch.env.GEMINI_CLI_TRUSTED_FOLDERS_PATH).toBeUndefined()
    const heldSettings = JSON.parse(
      await readFile(
        path.join(resolvedHeld.launch.env.GEMINI_CLI_HOME!, '.gemini', 'settings.json'),
        'utf8',
      ),
    ) as Record<string, unknown>
    expect(heldSettings).toEqual({
      security: { auth: { selectedType: 'gateway' }, folderTrust: { enabled: true } },
      model: { name: 'gemini-4-hydrogen' },
      advanced: { ignoreLocalEnv: true },
    })
  })

  it('resolves providerLaunch for lightweight tasks across defaultSelection, preferredProvider, fastModel, and auth_required fallback (#5545)', async () => {
    const root = await makeTempDir()
    const codexProvider = makeProvider({
      id: 'custom-codex',
      name: 'Custom Codex',
      kind: 'custom',
      isLocal: false,
      endpoints: { responses: 'https://gateway.example.com/v1' },
      models: [
        {
          id: 'gpt-6.2-sol',
          name: 'GPT-6.2 Sol',
          contextWindow: 200_000,
          price: null,
          enabled: true,
          source: 'custom',
        },
        {
          id: 'gpt-6.2-mini',
          name: 'GPT-6.2 Mini',
          contextWindow: 128_000,
          price: null,
          enabled: true,
          source: 'custom',
        },
      ],
    })
    const persisted: Partial<Record<AgentId, AgentProvidersConfig>> = {
      codex: {
        bindings: [
          {
            providerId: 'custom-codex',
            mainModel: 'gpt-6.2-sol',
            fastModel: 'gpt-6.2-mini',
          },
        ],
        defaultSelection: {
          kind: 'provider',
          providerId: 'custom-codex',
          model: 'gpt-6.2-sol',
        },
      },
    }
    const key = randomBytes(32)
    const manager = new AgentProviderManager({
      agents: {
        harnessOf: (id) => (id === 'codex' ? 'codex' : null),
        nameOf: () => 'Codex',
        envOf: () => ({}),
        configDirOf: () => null,
        listAgentIds: () => ['codex'],
      },
      persistence: {
        read: (id) => persisted[id] ?? { bindings: [] },
        write: async (id, cfg) => {
          persisted[id] = cfg
        },
        readAll: () => ({ ...persisted }),
      },
      platform: 'darwin',
      home: root,
      port: {
        listProviders: async () => [codexProvider],
        getProvider: async (id) => (id === 'custom-codex' ? codexProvider : null),
        listPresets: async () => [],
        readProviderKey: async () => 'sk-codex-secret',
        importProvider: async () => codexProvider,
      },
      backups: new SealedConfigBackups({
        folder: path.join(root, 'backups'),
        ledger: configBackupsLedgerFile(path.join(root, 'backups.json'), () => {}),
        log: () => {},
        key: () => key,
      }),
    })

    // Small mode uses binding.fastModel when configured on defaultSelection provider.
    const smallLaunch = await manager.prepareLightTaskLaunch({
      agentId: 'codex',
      model: { small: true, model: null },
    })
    expect(smallLaunch?.codexThreadConfig).toMatchObject({
      modelProvider: 'kettu_custom-codex',
      model: 'gpt-6.2-mini',
    })

    // Session mode follows preferredProvider.model rather than fastModel.
    const sessionLaunch = await manager.prepareLightTaskLaunch({
      agentId: 'codex',
      model: { small: false, model: 'gpt-6.2-sol' },
      preferredProvider: { providerId: 'custom-codex', model: 'gpt-6.2-sol' },
    })
    expect(sessionLaunch?.codexThreadConfig?.model).toBe('gpt-6.2-sol')

    // Encoded pinned provider model choice launches directly against that provider/model.
    const pinnedEncoded = await manager.prepareLightTaskLaunch({
      agentId: 'codex',
      model: {
        small: false,
        model: encodeProviderModelChoice('custom-codex', 'gpt-6.2-sol'),
        pinned: true,
      },
    })
    expect(pinnedEncoded?.codexThreadConfig?.model).toBe('gpt-6.2-sol')

    // Without defaultSelection: signed-in official stays undefined, while unsigned-in or cold-start
    // auth_required falls back to the bound provider.
    persisted.codex = {
      bindings: [{ providerId: 'custom-codex', mainModel: 'gpt-6.2-sol' }],
    }
    expect(
      await manager.prepareLightTaskLaunch({
        agentId: 'codex',
        model: { small: true, model: null },
        missingOfficialSignIn: false,
      }),
    ).toBeUndefined()

    const unsignedLaunch = await manager.prepareLightTaskLaunch({
      agentId: 'codex',
      model: { small: true, model: null },
      missingOfficialSignIn: true,
    })
    expect(unsignedLaunch?.codexThreadConfig?.model).toBe('gpt-6.2-sol')

    const seenModels: (string | undefined)[] = []
    const recovered = await manager.runLightTaskWithProvider(
      {
        agentId: 'codex',
        model: { small: true, model: null },
        missingOfficialSignIn: false,
      },
      async (launch) => {
        seenModels.push(launch?.codexThreadConfig?.model)
        if (!launch) {
          throw new AgentRequestError('auth_required', 'codex login required')
        }
        return 'ok'
      },
    )
    expect(recovered).toBe('ok')
    expect(seenModels).toEqual([undefined, 'gpt-6.2-sol'])
  })

  it('finds Kettu providers by Codex model_provider key and detects managed kettu_* config.toml entries (#5518)', async () => {
    const root = await makeTempDir()
    const codexDir = path.join(root, '.codex')
    await mkdir(codexDir, { recursive: true })
    await writeFile(
      path.join(codexDir, 'config.toml'),
      'profile = "work"\n\n[profiles.work]\nmodel_provider = "kettu_844621257-qq-com"\n',
      'utf8',
    )

    const boundProvider = makeProvider({
      id: '844621257-qq-com',
      name: 'Primary Codex Provider',
      kind: 'custom',
      isLocal: false,
      endpoints: { responses: 'https://primary.example.com/v1' },
      models: [
        {
          id: 'gpt-5',
          name: 'GPT-5',
          contextWindow: 200_000,
          price: null,
          enabled: true,
          source: 'custom',
        },
      ],
    })
    const unboundProvider = makeProvider({
      id: 'op844',
      name: 'Unbound Provider',
      kind: 'custom',
      isLocal: false,
      endpoints: { responses: 'https://op844.example.com/v1' },
      models: [
        {
          id: 'gpt-5',
          name: 'GPT-5',
          contextWindow: 200_000,
          price: null,
          enabled: true,
          source: 'custom',
        },
      ],
    })
    const persisted: Partial<Record<AgentId, AgentProvidersConfig>> = {
      codex: {
        bindings: [{ providerId: boundProvider.id, mainModel: 'gpt-5' }],
      },
    }
    const key = randomBytes(32)
    const manager = new AgentProviderManager({
      agents: {
        harnessOf: (id) => (id === 'codex' ? 'codex' : null),
        nameOf: () => 'Codex',
        envOf: () => ({}),
        configDirOf: () => null,
        listAgentIds: () => ['codex'],
      },
      persistence: {
        read: (id) => persisted[id] ?? { bindings: [] },
        write: async (id, cfg) => {
          persisted[id] = cfg
        },
        readAll: () => ({ ...persisted }),
      },
      platform: 'darwin',
      home: root,
      port: {
        listProviders: async () => [boundProvider, unboundProvider],
        getProvider: async (id) =>
          [boundProvider, unboundProvider].find((p) => p.id === id) ?? null,
        listPresets: async () => [],
        readProviderKey: async () => 'sk-test',
        importProvider: async () => boundProvider,
      },
      backups: new SealedConfigBackups({
        folder: path.join(root, 'backups'),
        ledger: configBackupsLedgerFile(path.join(root, 'backups.json'), () => {}),
        log: () => {},
        key: () => key,
      }),
    })

    expect(manager.inspectCodexManagedProvider('codex')).toBe('kettu_844621257-qq-com')
    expect(await manager.findProviderByCodexKey('codex', 'kettu_844621257-qq-com')).toMatchObject({
      provider: { id: '844621257-qq-com' },
      binding: { providerId: '844621257-qq-com' },
    })
    expect(await manager.findProviderByCodexKey('codex', 'kettu_op844')).toMatchObject({
      provider: { id: 'op844' },
      binding: null,
    })
    expect(await manager.findProviderByCodexKey('codex', 'kettu_deleted')).toBeNull()
    expect(await manager.findProviderByCodexKey('codex', 'openai')).toBeNull()

    // External edit to a non-Kettu provider must return null from inspectCodexManagedProvider.
    await writeFile(
      path.join(codexDir, 'config.toml'),
      'model_provider = "my_custom"\n[model_providers.my_custom]\nbase_url = "https://custom.example/v1"\n',
      'utf8',
    )
    expect(manager.inspectCodexManagedProvider('codex')).toBeNull()
  })
})
