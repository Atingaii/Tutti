// AgentManager 能力缓存防闪烁与跨目录会话列表降级持久化单元测试（KettuAI/Kettu#4778）。

import { chmod, writeFile } from 'node:fs/promises'
import path from 'node:path'
import { PassThrough } from 'node:stream'
import { describe, expect, it, vi } from 'vitest'
import type { AgentAccount, AgentStatus } from '@shared/agent-host'
import { DEFAULT_SETTINGS, type HostSettings } from '@shared/settings'
import type { AgentId, ConfigOption } from '@shared/thread'
import { AgentOptionsStore, type AgentOptionsFile } from './agent-options'
import { AgentManager } from './agents'
import type { ExitInfo, SpawnedAgent } from './agent-process'
import type { AgentConnection, AgentInit, ConnectionHooks, SessionOptions } from './connection'
import type { Env } from './find-command'
import { setLocale } from './i18n'
import { ANTIGRAVITY } from './agents/antigravity'
import { CLAUDE_CODE } from './agents/claude-code'
import { CLINE } from './agents/cline'
import { CODEX } from './agents/codex'
import { TextRing } from './ring'
import type { WindowsNvmProxyFs } from './windows-nvm-proxy'
import { GEMINI } from './agents/gemini'
import { DEVIN } from './agents/devin'
import { KIMI } from './agents/kimi'
import { MINIMAX } from './agents/minimax'
import { OMP } from './agents/omp'
import { OPENCODE } from './agents/opencode'
import { PI } from './agents/pi'
import type { AgentDefinition, Detection } from './catalog'
import { Diagnostics } from './diagnostics'
import type { CliVersion } from './installed-cli'
import { EnvironmentService } from './shell-env'
import type { AgentsFile, JsonFile } from './storage'
import { tempFolder } from './testing/temp'

/** 构造测试用 HostSettings，按需覆盖 agents 配置或禁用列表。 */
function makeSettings(overrides: Partial<HostSettings> = {}): HostSettings {
  return {
    locale: 'zh-CN',
    initialSetupDone: true,
    agents: {},
    addedAgents: [],
    disabledAgents: [],
    proxy: DEFAULT_SETTINGS.proxy,
    git: DEFAULT_SETTINGS.git,
    mcp: DEFAULT_SETTINGS.mcp,
    marketplace: DEFAULT_SETTINGS.marketplace,
    startModes: DEFAULT_SETTINGS.startModes,
    idleSessions: DEFAULT_SETTINGS.idleSessions,
    workflow: DEFAULT_SETTINGS.workflow,
    startedSessions: DEFAULT_SETTINGS.startedSessions,
    usage: { fromComputer: false },
    sessionTitles: true,
    promptSuggestions: true,
    continueAfterLimit: true,
    agentPasswords: false,
    lightModel: { mode: 'small' },
    defaultAgent: null,
    computerUse: DEFAULT_SETTINGS.computerUse,
    downloadService: false,
    ...overrides,
  }
}

/** 构造指向真实临时可执行文件的 binary 可用探测结果。 */
function availableBinaryDetection(program: string, args: string[] = ['acp']): Detection {
  return {
    state: 'available',
    spec: {
      command: program,
      args,
      env: {},
      shell: false,
      display: { command: program, args, env: {} },
    },
    adapter: null,
  }
}

/** 创建轻量化 AgentManager 测试夹具，不启动真实外部进程。 */
async function createManager(options: {
  catalog: readonly AgentDefinition[]
  settings: () => HostSettings
  detect: (def: AgentDefinition) => Promise<Detection>
  probeCli?: (program: string) => Promise<CliVersion>
}) {
  const root = await tempFolder('kettu-agents-remembered-')
  const program = path.join(root, process.platform === 'win32' ? 'agent.cmd' : 'agent')
  await writeFile(program, '')
  await chmod(program, 0o755)
  const platform = process.platform === 'win32' ? 'win32' : process.platform
  const nodeRuntime = { command: process.execPath, env: {} }
  const emitted: AgentStatus[] = []
  const rememberedSnapshots: AgentsFile[] = []
  const agents = new AgentManager({
    catalog: options.catalog,
    platform,
    nodeRuntime,
    appVersion: '0.0.0-test',
    env: new EnvironmentService({
      platform,
      nodeRuntime,
      baseEnv: { PATH: '', HOME: root },
      resolve: async ({ baseEnv }) => ({
        env: baseEnv,
        source: 'inherited',
        shell: null,
        durationMs: 0,
        warning: null,
      }),
      probe: async () => ({ nodeVersion: null, npmPath: null, nodePath: null }),
    }),
    diagnostics: new Diagnostics(),
    launcher: {
      launch: () => {
        throw new Error('本单测不应拉起真实子进程')
      },
    },
    settings: options.settings,
    reportsDir: path.join(root, 'reports'),
    adaptersDir: root,
    detect: async (def) => options.detect(def),
    probeCli: options.probeCli ? async (prog) => options.probeCli!(prog) : undefined,
    remember: (file) => rememberedSnapshots.push(file),
    status: (status) => emitted.push(status),
    processes: () => {},
    authCommands: () => {},
  })
  return { agents, program, emitted, rememberedSnapshots }
}

describe('AgentManager 能力缓存防闪烁与跨目录降级持久化 (#4778)', () => {
  it('binary Agent 在检测前、版本探测挂起及版本探测超时期间持续沿用历史 initRecord 能力且不闪烁', async () => {
    let resolveProbe!: (answer: CliVersion) => void
    const probePending = new Promise<CliVersion>((resolve) => {
      resolveProbe = resolve
    })
    let currentSettings = makeSettings({
      agents: {
        omp: { enabled: true },
        minimax: { enabled: true },
      },
    })
    let probeMode: 'pending' | 'error' = 'pending'
    const { agents, program, emitted } = await createManager({
      catalog: [OMP, MINIMAX],
      settings: () => currentSettings,
      detect: async () => availableBinaryDetection(program),
      probeCli: async () =>
        probeMode === 'pending' ? probePending : { error: 'ETIMEDOUT: --version timed out' },
    })

    try {
      // 1. 重启恢复阶段（h.detection 仍为 null）：应立即沿用历史 initRecord 能力。
      agents.restore({
        version: 1,
        agents: {
          omp: {
            account: null,
            limits: [],
            init: {
              version: '19.4.3',
              capabilities: { listSessions: true, listAllSessions: true, loadSession: true },
            },
          },
          minimax: {
            account: null,
            limits: [],
            init: {
              version: '0.8.5',
              capabilities: { listSessions: true, loadSession: true },
            },
          },
        },
      })
      expect(agents.status('omp').capabilities.listSessions).toBe(true)
      expect(agents.status('omp').capabilities.listAllSessions).toBe(true)
      expect(agents.status('minimax').capabilities.listSessions).toBe(true)
      // 升级兼容：旧缓存仅有 listSessions: true 的 ACP Agent 自动推导 listAllSessions: true。
      expect(agents.status('minimax').capabilities.listAllSessions).toBe(true)

      // 2. detectAll 完成但后台 --version 尚未返回时（binaryVersion 为 null），仍保持沿用不闪烁。
      await agents.detectAll()
      expect(agents.status('omp').capabilities.listSessions).toBe(true)
      expect(agents.status('minimax').capabilities.listSessions).toBe(true)

      // 3. 后台 --version 返回等价版本号（带前导 v 前缀）后，仍保持沿用。
      resolveProbe({ version: 'v19.4.3' })
      // 等待微任务让后台 askBinaryVersion 完成状态广播。
      await Promise.resolve()
      await Promise.resolve()
      expect(agents.status('omp').capabilities.listSessions).toBe(true)

      // 4. 后续刷新时 --version 超时报错（binaryVersion 回到 null），依然回退沿用历史缓存。
      probeMode = 'error'
      await agents.check('omp')
      expect(agents.status('omp').capabilities.listSessions).toBe(true)

      // 整个检测/探测过程中广播出的 OMP 状态从未把 listSessions 覆写为 false。
      const ompStatuses = emitted.filter((status) => status.id === 'omp')
      expect(ompStatuses.length).toBeGreaterThan(0)
      expect(ompStatuses.every((status) => status.capabilities.listSessions === true)).toBe(true)

      // 保持引用以便按需检查 settings 更新。
      currentSettings = makeSettings({ agents: { omp: { enabled: true } } })
    } finally {
      await agents.stopAll()
    }
  })

  it('明确探测到不同的新版本号或 Agent 不可用/禁用/卸载时使旧 initRecord 能力缓存失效', async () => {
    let currentSettings = makeSettings({
      agents: {
        omp: { enabled: true },
        minimax: { enabled: true },
      },
    })
    let ompDetection: Detection | null = null
    let ompVersion: CliVersion = { version: '19.4.3' }
    let minimaxDetection: Detection | null = null
    const { agents, program } = await createManager({
      catalog: [OMP, MINIMAX],
      settings: () => currentSettings,
      detect: async (def) => {
        if (def.id === 'omp') return ompDetection ?? availableBinaryDetection(program)
        return minimaxDetection ?? availableBinaryDetection(`${program}-minimax`)
      },
      probeCli: async (prog) => (prog.endsWith('-minimax') ? { version: '0.8.5' } : ompVersion),
    })

    try {
      agents.restore({
        version: 1,
        agents: {
          omp: {
            account: null,
            limits: [],
            init: {
              version: '19.4.3',
              capabilities: { listSessions: true, listAllSessions: true },
            },
          },
          minimax: {
            account: null,
            limits: [],
            init: { version: '0.8.5', capabilities: { listSessions: true, listAllSessions: true } },
          },
        },
      })

      await agents.check()
      expect(agents.status('omp').capabilities.listSessions).toBe(true)
      expect(agents.status('minimax').capabilities.listSessions).toBe(true)

      // 1. 明确探测到不同的新版本号 -> 旧缓存失效。
      ompVersion = { version: '20.0.0' }
      await agents.check('omp')
      expect(agents.status('omp').capabilities.listSessions).toBe(false)
      expect(agents.status('omp').capabilities.listAllSessions).toBeUndefined()

      // 版本回退回原版本后，同版本缓存可再次命中。
      ompVersion = { version: '19.4.3' }
      await agents.check('omp')
      expect(agents.status('omp').capabilities.listSessions).toBe(true)

      // 2. 明确探测到 Agent 未安装 -> 旧缓存失效。
      ompDetection = {
        state: 'not-installed',
        detail: 'omp not found',
        reason: { kind: 'not-installed' },
      }
      await agents.check('omp')
      expect(agents.status('omp').capabilities.listSessions).toBe(false)

      // 3. 明确探测到 Node 缺失 / 过旧 -> 旧缓存失效。
      minimaxDetection = {
        state: 'node-outdated',
        detail: 'node outdated',
        reason: { kind: 'needs-node', minimum: '22.0.0', installed: '18.0.0' },
      }
      await agents.check('minimax')
      expect(agents.status('minimax').capabilities.listSessions).toBe(false)

      // 4. 恢复可用后若禁用或卸载 Agent -> 旧缓存失效。
      minimaxDetection = availableBinaryDetection(`${program}-minimax`)
      await agents.check('minimax')
      expect(agents.status('minimax').capabilities.listSessions).toBe(true)

      currentSettings = makeSettings({
        agents: { omp: { enabled: true }, minimax: { enabled: true } },
        disabledAgents: ['minimax'],
      })
      expect(agents.status('minimax').capabilities.listSessions).toBe(false)

      currentSettings = makeSettings({
        agents: { omp: { enabled: true }, minimax: { enabled: true, uninstalled: true } },
      })
      expect(agents.status('minimax').capabilities.listSessions).toBe(false)
    } finally {
      await agents.stopAll()
    }
  })

  it('ACP 旧缓存自动推导 listAllSessions、非 ACP 优选协议不误推导，且降级标记后持久化生效', async () => {
    const currentSettings = makeSettings({
      agents: {
        kimi: { enabled: true },
        opencode: { enabled: true },
      },
    })
    const { agents, program, rememberedSnapshots } = await createManager({
      catalog: [KIMI, OPENCODE],
      settings: () => currentSettings,
      detect: async (def) =>
        def.id === 'opencode'
          ? {
              ...availableBinaryDetection(program),
              cli: { path: program, version: '2.4.0', variable: null, problem: null },
            }
          : {
              ...availableBinaryDetection(program),
              cli: { path: program, version: '2.9.1', variable: null, problem: null },
            },
      probeCli: async () => ({ version: '2.9.1' }),
    })

    try {
      agents.restore({
        version: 1,
        agents: {
          kimi: {
            account: null,
            limits: [],
            // 模拟升级前旧版 agents.json：只存了 listSessions: true，尚未写入 listAllSessions。
            init: { version: '2.9.1', capabilities: { listSessions: true } },
          },
          opencode: {
            account: null,
            limits: [],
            // OpenCode >= 2.3.2 走 opencode-server 优选协议，不应按 ACP 误推导 listAllSessions。
            init: { version: '2.4.0', capabilities: { listSessions: true } },
          },
        },
      })
      await agents.detectAll()

      expect(agents.status('kimi').capabilities.listAllSessions).toBe(true)
      expect(agents.status('opencode').capabilities.listAllSessions).toBeUndefined()

      // 运行时降级标记不支持跨目录列表：应立即关闭状态中的 listAllSessions 并落盘持久化。
      agents.markListAllSessionsUnsupported('kimi')
      expect(agents.status('kimi').capabilities.listAllSessions).toBeUndefined()
      const persisted = rememberedSnapshots.at(-1)
      expect(persisted?.agents.kimi?.init?.capabilities.listAllSessions).toBe(false)

      // 重启恢复同一份持久化数据后，保持 listAllSessions 关闭，不被旧缓存推导逻辑重新打开。
      const restarted = await createManager({
        catalog: [KIMI],
        settings: () => currentSettings,
        detect: async () => ({
          ...availableBinaryDetection(program),
          cli: { path: program, version: '2.9.1', variable: null, problem: null },
        }),
      })
      try {
        restarted.agents.restore(persisted!)
        await restarted.agents.detectAll()
        expect(restarted.agents.status('kimi').capabilities.listSessions).toBe(true)
        expect(restarted.agents.status('kimi').capabilities.listAllSessions).toBeUndefined()
      } finally {
        await restarted.agents.stopAll()
      }
    } finally {
      await agents.stopAll()
    }
  })

  it('通过 AgentManager.restoreConfig 在不启动 omp 进程时按当前语言升级旧版 2 项英文权限模式 (#4917)', async () => {
    const { agents, program } = await createManager({
      catalog: [OMP, MINIMAX],
      settings: () => makeSettings({ agents: { omp: { enabled: true } } }),
      detect: async () => availableBinaryDetection(program),
    })

    const legacyOmpConfig: ConfigOption[] = [
      {
        id: 'mode',
        name: 'Mode',
        category: 'mode',
        type: 'select',
        value: 'default',
        choices: [
          { value: 'default', name: 'Default', description: 'Standard ACP headless mode' },
          { value: 'plan', name: 'Plan', description: 'Read-only planning mode' },
        ],
      },
      {
        id: 'model',
        name: 'Model',
        category: 'model',
        type: 'select',
        value: 'anthropic/claude-sonnet-4-5',
        choices: [{ value: 'anthropic/claude-sonnet-4-5', name: 'Claude Sonnet 4.5' }],
      },
    ]

    try {
      setLocale('zh-CN')
      const zhRestored = agents.restoreConfig('omp', legacyOmpConfig)
      expect(zhRestored[0]).toMatchObject({
        id: 'mode',
        name: '权限模式',
        value: 'default',
        choices: [
          { value: 'default', name: '默认' },
          { value: 'auto', name: '自动' },
          { value: 'plan', name: '计划' },
          { value: 'full-access', name: '完全访问' },
        ],
      })
      expect(zhRestored[1]).toEqual(legacyOmpConfig[1])

      setLocale('en')
      const enRestored = agents.restoreConfig('omp', zhRestored)
      expect(enRestored[0]).toMatchObject({
        id: 'mode',
        name: 'Permission mode',
        value: 'default',
        choices: [
          { value: 'default', name: 'Default' },
          { value: 'auto', name: 'Auto' },
          { value: 'plan', name: 'Plan' },
          { value: 'full-access', name: 'Full access' },
        ],
      })

      // 非 OMP 的 ACP 智能体配置保持原样不被覆盖。
      expect(agents.restoreConfig('minimax', legacyOmpConfig)).toEqual(legacyOmpConfig)
    } finally {
      setLocale('en')
      await agents.stopAll()
    }
  })

  it('strips stored Pi permission mode on interactive sessions while opt-in toggle is off, and restores it when enabled', async () => {
    let piModes = false
    const { agents, program } = await createManager({
      catalog: [PI],
      settings: () =>
        makeSettings({
          agents: piModes
            ? { pi: { enabled: true, permissionModes: true } }
            : { pi: { enabled: true } },
        }),
      detect: async () => availableBinaryDetection(program),
    })

    const storedPiConfig: ConfigOption[] = [
      {
        id: 'mode',
        name: 'Permission mode',
        category: 'mode',
        type: 'select',
        value: 'auto',
        choices: [
          { value: 'default', name: 'Default' },
          { value: 'auto', name: 'Auto' },
        ],
      },
      {
        id: 'model',
        name: 'Model',
        category: 'model',
        type: 'select',
        value: 'anthropic/claude-sonnet-4-5',
        choices: [{ value: 'anthropic/claude-sonnet-4-5', name: 'Claude Sonnet 4.5' }],
      },
    ]

    try {
      // Off by default: interactive Pi sessions drop stored mode, enforced sessions keep it.
      expect(agents.restoreConfig('pi', storedPiConfig, { origin: 'user' })).toEqual([
        storedPiConfig[1],
      ])
      expect(agents.restoreConfig('pi', storedPiConfig, { origin: 'routine' })).toEqual(
        storedPiConfig,
      )
      expect(agents.restoreConfig('pi', storedPiConfig, { origin: 'task' })).toEqual(storedPiConfig)
      expect(await agents.defaultMode('pi', path.dirname(program))).toBeNull()

      // Opted in: interactive Pi sessions retain mode and defaultMode resolves to auto.
      piModes = true
      expect(agents.restoreConfig('pi', storedPiConfig, { origin: 'user' })).toEqual(storedPiConfig)
      expect(await agents.defaultMode('pi', path.dirname(program))).toBe('auto')
    } finally {
      await agents.stopAll()
    }
  })
})

describe('AgentManager per-agent proxy lifecycle (#3108)', () => {
  it('launches agents with per-agent proxy env, recycles idle processes, and defers busy ones', async () => {
    const root = await tempFolder('kettu-agents-proxy-')
    const program = path.join(root, process.platform === 'win32' ? 'agent.cmd' : 'agent')
    await writeFile(program, '')
    await chmod(program, 0o755)
    const platform = process.platform === 'win32' ? 'win32' : process.platform
    const nodeRuntime = { command: process.execPath, env: {} }

    const env = new EnvironmentService({
      platform,
      nodeRuntime,
      baseEnv: {
        PATH: '',
        HOME: root,
        HTTP_PROXY: 'http://shell-proxy:8080',
        HTTPS_PROXY: 'http://shell-proxy:8080',
      },
      resolve: async ({ baseEnv }) => ({
        env: baseEnv,
        source: 'inherited',
        shell: null,
        durationMs: 0,
        warning: null,
      }),
      probe: async () => ({ nodeVersion: null, npmPath: null, nodePath: null }),
    })

    let currentSettings = makeSettings({
      agents: {
        omp: { enabled: true },
        minimax: { enabled: true },
      },
      proxy: { mode: 'custom', url: 'http://global:7890', noProxy: '.global' },
      agentProxies: {
        omp: { mode: 'custom', url: 'http://omp-proxy:9001', noProxy: '.omp' },
        minimax: { mode: 'direct' },
      },
    })
    env.setProxy(currentSettings.proxy)
    env.setAgentProxies(currentSettings.agentProxies ?? {})

    const launches: Array<{ agentId: AgentId; env: Env; stopped: boolean }> = []
    const agents = new AgentManager({
      catalog: [OMP, MINIMAX],
      // Use the injected ACP driver for both proxy fixtures.
      protocols: { omp: 'acp', minimax: 'acp' },
      platform,
      nodeRuntime,
      appVersion: '0.0.0-test',
      env,
      diagnostics: new Diagnostics(),
      launcher: {
        launch: (def, _spec, launchEnv) => {
          let resolveExit!: (info: ExitInfo) => void
          const exited = new Promise<ExitInfo>((resolve) => {
            resolveExit = resolve
          })
          const record = { agentId: def.id, env: launchEnv, stopped: false }
          launches.push(record)
          const spawned: SpawnedAgent = {
            pid: 1000 + launches.length,
            startedAt: Date.now(),
            exited,
            get hasExited() {
              return record.stopped
            },
            stop: async () => {
              record.stopped = true
              const info: ExitInfo = { code: 0, signal: null }
              resolveExit(info)
              return info
            },
            kill: async () => {
              record.stopped = true
              resolveExit({ code: 0, signal: 'SIGKILL' })
            },
            transport: {
              kind: 'stdio',
              stdin: new PassThrough(),
              stdout: new PassThrough(),
            },
            child: {} as SpawnedAgent['child'],
          }
          return spawned
        },
      },
      drivers: {
        acp: {
          kind: 'process',
          connect: () =>
            ({
              initialize: async (): Promise<AgentInit> => ({
                name: 'fake',
                version: '1.0.0',
                authMethods: [],
                raw: {},
                capabilities: {
                  loadSession: true,
                  listSessions: false,
                  resumeSession: true,
                  closeSession: false,
                  deleteSession: false,
                  forkSession: false,
                  forkAtMessage: false,
                  ownTitles: null,
                  logout: false,
                  steering: false,
                  mcpHttp: false,
                  mcpSse: false,
                  mcpStdio: false,
                  prompt: { image: false, audio: false, embeddedContext: false },
                },
              }),
              close: () => {},
            }) as unknown as AgentConnection,
        },
      },
      settings: () => currentSettings,
      reportsDir: path.join(root, 'reports'),
      adaptersDir: root,
      detect: async () => availableBinaryDetection(program),
      probeCli: async () => ({ version: '1.0.0' }),
      status: () => {},
      processes: () => {},
      authCommands: () => {},
    })

    let liveCounts: Partial<Record<AgentId, number>> = {}
    let busyCounts: Partial<Record<AgentId, number>> = {}
    agents.hooks = {
      liveSessions: (id) => liveCounts[id] ?? 0,
      busySessions: (id) => busyCounts[id] ?? 0,
      agentExited: () => {},
      signedIn: () => {},
      accountChanged: (id) => {
        if ((busyCounts[id] ?? 0) === 0) liveCounts[id] = 0
      },
      optionsKnown: () => true,
      optionsSeen: () => {},
      configChanged: () => {},
    }

    try {
      await agents.detectAll()

      // 1. Both agents launch with their own per-agent proxy env, isolated from global proxy.
      await agents.ensureReady('omp')
      await agents.ensureReady('minimax')
      expect(launches).toHaveLength(2)
      expect(launches[0]!.env.HTTPS_PROXY).toBe('http://omp-proxy:9001')
      expect(launches[0]!.env.NO_PROXY).toBe('.omp,localhost,127.0.0.1,::1')
      expect(launches[1]!.env.HTTPS_PROXY).toBeUndefined()
      expect(launches[1]!.env.HTTP_PROXY).toBeUndefined()
      expect(launches[1]!.env.NO_PROXY).toBeUndefined()

      // 2. Changing omp's proxy while omp is idle stops omp's process immediately, leaving minimax running.
      const prev1 = currentSettings
      currentSettings = {
        ...currentSettings,
        agentProxies: {
          ...currentSettings.agentProxies,
          omp: { mode: 'custom', url: 'socks5://127.0.0.1:1080', noProxy: '' },
        },
      }
      env.setAgentProxies(currentSettings.agentProxies ?? {})
      await agents.settingsChanged(prev1, currentSettings)
      expect(launches[0]!.stopped).toBe(true)
      expect(launches[1]!.stopped).toBe(false)

      // Next start of omp picks up the new SOCKS5 proxy.
      await agents.ensureReady('omp')
      expect(launches).toHaveLength(3)
      expect(launches[2]!.env.ALL_PROXY).toBe('socks5://127.0.0.1:1080')
      expect(launches[2]!.env.NO_PROXY).toBe('localhost,127.0.0.1,::1')

      // 3. Changing minimax's proxy while minimax has a busy turn defers stop until idle.
      liveCounts = { minimax: 1 }
      busyCounts = { minimax: 1 }
      const prev2 = currentSettings
      currentSettings = {
        ...currentSettings,
        agentProxies: {
          ...currentSettings.agentProxies,
          minimax: { mode: 'follow' },
        },
      }
      env.setAgentProxies(currentSettings.agentProxies ?? {})
      await agents.settingsChanged(prev2, currentSettings)
      // Must NOT interrupt the running turn.
      expect(launches[1]!.stopped).toBe(false)

      // Once the turn finishes (busy drops to 0), sessionActivityChanged flushes the pending restart.
      busyCounts = { minimax: 0 }
      agents.sessionActivityChanged('minimax')
      // Wait a microtask/tick for the async pending flush to finish stopping.
      await new Promise((resolve) => setTimeout(resolve, 20))
      expect(launches[1]!.stopped).toBe(true)
      // Unaffected omp stays running.
      expect(launches[2]!.stopped).toBe(false)

      // Next start of minimax inherits the global custom proxy.
      await agents.ensureReady('minimax')
      expect(launches).toHaveLength(4)
      expect(launches[3]!.env.HTTPS_PROXY).toBe('http://global:7890')
      expect(launches[3]!.env.NO_PROXY).toBe('.global,localhost,127.0.0.1,::1')
    } finally {
      await agents.stopAll()
    }
  })

  it('routes deferred agents to all and non-deferred or gateway agents to core tool listing', async () => {
    const { agents } = await createManager({
      catalog: [CLAUDE_CODE, CODEX, PI, ANTIGRAVITY, OPENCODE, CLINE, KIMI],
      settings: () => makeSettings(),
      detect: async () => availableBinaryDetection('/bin/true'),
    })
    try {
      expect(agents.toolListing('claude-code')).toBe('all')
      expect(agents.toolListing('codex')).toBe('all')
      expect(agents.toolListing('pi')).toBe('all')
      expect(agents.toolListing('antigravity')).toBe('core')
      expect(agents.toolListing('opencode')).toBe('core')
      expect(agents.toolListing('cline')).toBe('core')
      expect(agents.toolListing('kimi')).toBe('core')
    } finally {
      await agents.stopAll()
    }
  })
})

describe('AgentManager automatic model-options refresh on plan upgrade (#5362)', () => {
  async function createCodexPlanHarness(options: {
    initialAccount: AgentAccount
    modelsForPlan: (label: string) => ConfigOption[]
    onNewSession?: (planLabel: string) => Promise<void>
  }) {
    const root = await tempFolder('kettu-agents-codex-plan-')
    const program = path.join(root, process.platform === 'win32' ? 'codex.cmd' : 'codex')
    await writeFile(program, '')
    await chmod(program, 0o755)
    const platform = process.platform === 'win32' ? 'win32' : process.platform
    const nodeRuntime = { command: process.execPath, env: {} }
    const env = new EnvironmentService({
      platform,
      nodeRuntime,
      baseEnv: { PATH: '', HOME: root, CODEX_HOME: path.join(root, '.codex') },
      resolve: async ({ baseEnv }) => ({
        env: baseEnv,
        source: 'inherited',
        shell: null,
        durationMs: 0,
        warning: null,
      }),
      probe: async () => ({ nodeVersion: null, npmPath: null, nodePath: null }),
    })

    let currentAccount = options.initialAccount
    let connHooks: ConnectionHooks | null = null
    let hiddenSessionReads = 0
    const seenOptions: ConfigOption[][] = []

    const agents = new AgentManager({
      catalog: [CODEX],
      platform,
      nodeRuntime,
      appVersion: '0.0.0-test',
      env,
      diagnostics: new Diagnostics(),
      launcher: {
        launch: () => {
          let resolveExit!: (info: ExitInfo) => void
          const exited = new Promise<ExitInfo>((resolve) => {
            resolveExit = resolve
          })
          let stopped = false
          return {
            pid: 3001,
            startedAt: Date.now(),
            exited,
            get hasExited() {
              return stopped
            },
            stop: async () => {
              stopped = true
              const info: ExitInfo = { code: 0, signal: null }
              resolveExit(info)
              return info
            },
            kill: async () => {
              stopped = true
              resolveExit({ code: 0, signal: 'SIGKILL' })
            },
            transport: {
              kind: 'stdio',
              stdin: new PassThrough(),
              stdout: new PassThrough(),
            },
            child: {} as SpawnedAgent['child'],
          }
        },
      },
      drivers: {
        'codex-app-server': {
          kind: 'process',
          reads: { limits: true },
          connect: (_transport, context) => {
            const { hooks } = context
            connHooks = hooks
            return {
              unpromptedSessions: true,
              initialize: async (): Promise<AgentInit> => ({
                name: 'codex',
                version: '0.177.0',
                authMethods: [],
                raw: {},
                capabilities: {
                  authStatus: true,
                  loadSession: true,
                  listSessions: true,
                  listAllSessions: true,
                  resumeSession: true,
                  closeSession: true,
                  deleteSession: true,
                  forkSession: true,
                  forkAtMessage: false,
                  ownTitles: null,
                  logout: true,
                  steering: true,
                  mcpHttp: true,
                  mcpSse: false,
                  mcpStdio: true,
                  prompt: { image: true, audio: false, embeddedContext: true },
                },
              }),
              readAuthStatus: async () => {
                hooks.account(currentAccount)
              },
              readLimits: async () => {
                hooks.account(currentAccount)
                return [
                  {
                    window: '5h',
                    usedPercent: 10,
                    resetsAt: Date.now() + 3_600_000,
                    observedAt: Date.now(),
                    pool: 'codex',
                  },
                ]
              },
              newSession: async (_cwd: string, sessionOpts?: SessionOptions) => {
                if (sessionOpts?.hidden === 'options') {
                  hiddenSessionReads++
                  const planAtStart = currentAccount.label
                  await options.onNewSession?.(planAtStart)
                  return {
                    sessionId: `hidden-${hiddenSessionReads}`,
                    config: options.modelsForPlan(planAtStart),
                    commands: [],
                    modelLevels: {},
                  }
                }
                return {
                  sessionId: 'session-1',
                  config: options.modelsForPlan(currentAccount.label),
                  commands: [],
                  modelLevels: {},
                }
              },
              removeHidden: async () => {},
              close: () => {},
            } as unknown as AgentConnection
          },
        },
      },
      settings: () => makeSettings({ agents: { codex: { enabled: true } } }),
      reportsDir: path.join(root, 'reports'),
      adaptersDir: root,
      detect: async () => availableBinaryDetection(program),
      probeCli: async () => ({ version: '0.177.0' }),
      timings: { optionsMs: 5_000, limitsMs: 0 },
      status: () => {},
      processes: () => {},
      authCommands: () => {},
    })

    agents.hooks = {
      liveSessions: () => 0,
      agentExited: () => {},
      signedIn: () => {},
      accountChanged: () => {},
      optionsKnown: () => seenOptions.length > 0,
      optionsSeen: (_id, config) => {
        seenOptions.push(config)
      },
      configChanged: () => {},
    }

    return {
      agents,
      seenOptions,
      hiddenSessionReads: () => hiddenSessionReads,
      setAccountOnServer: (next: AgentAccount) => {
        currentAccount = next
      },
      emitAccount: (next: AgentAccount) => {
        currentAccount = next
        connHooks?.account(next)
      },
      cleanup: async () => {
        await agents.stopAll()
      },
    }
  }

  function modelConfig(values: string[]): ConfigOption[] {
    return [
      {
        id: 'model',
        name: 'Model',
        category: 'model',
        type: 'select',
        value: values[0]!,
        choices: values.map((value) => ({ value, name: value })),
      },
    ]
  }

  it('refreshes cached Codex model options automatically when ChatGPT plan upgrades from Free to Plus without looping', async () => {
    const h = await createCodexPlanHarness({
      initialAccount: { kind: 'account', label: 'ChatGPT Free', email: 'user@example.com' },
      modelsForPlan: (label) =>
        label === 'ChatGPT Free'
          ? modelConfig(['gpt-5.3-mini'])
          : modelConfig(['gpt-5.3-mini', 'gpt-5.4-pro']),
    })
    try {
      await h.agents.detectAll()
      await h.agents.ensureReady('codex')
      // Initial discovery does not trigger an extra background options refresh.
      expect(h.hiddenSessionReads()).toBe(0)

      await h.agents.readOptions('codex')
      expect(h.hiddenSessionReads()).toBe(1)
      expect(h.seenOptions.at(-1)?.[0]?.choices?.map((c) => c.value)).toEqual(['gpt-5.3-mini'])

      // Upgrade account from Free to Plus and trigger refreshLimits().
      h.setAccountOnServer({ kind: 'account', label: 'ChatGPT Plus', email: 'user@example.com' })
      await h.agents.refreshLimits('codex', { force: true })

      await vi.waitFor(() => {
        expect(h.seenOptions.at(-1)?.[0]?.choices?.map((c) => c.value)).toEqual([
          'gpt-5.3-mini',
          'gpt-5.4-pro',
        ])
      })
      expect(h.hiddenSessionReads()).toBe(2)
      expect(h.agents.status('codex').account?.label).toBe('ChatGPT Plus')

      // Repeated limits refresh with unchanged ChatGPT Plus plan does not trigger redundant reads.
      await h.agents.refreshLimits('codex', { force: true })
      await new Promise((resolve) => setTimeout(resolve, 25))
      expect(h.hiddenSessionReads()).toBe(2)
    } finally {
      await h.cleanup()
    }
  })

  it('runs one fresh follow-up options read when a plan upgrade arrives mid-flight during readOptions', async () => {
    let releaseFirstRead: (() => void) | null = null
    const h = await createCodexPlanHarness({
      initialAccount: { kind: 'account', label: 'ChatGPT Free', email: 'user@example.com' },
      modelsForPlan: (label) =>
        label === 'ChatGPT Free'
          ? modelConfig(['gpt-5.3-mini'])
          : modelConfig(['gpt-5.3-mini', 'gpt-5.4-pro']),
      onNewSession: async (planAtStart) => {
        if (planAtStart === 'ChatGPT Free' && releaseFirstRead === null) {
          await new Promise<void>((resolve) => {
            releaseFirstRead = resolve
          })
        }
      },
    })
    try {
      await h.agents.detectAll()
      await h.agents.ensureReady('codex')

      // Start a readOptions() call while still on Free plan.
      const firstRead = h.agents.readOptions('codex')
      await vi.waitFor(() => {
        expect(releaseFirstRead).not.toBeNull()
      })

      // While that Free read is still in flight, the account upgrades to Plus.
      h.emitAccount({ kind: 'account', label: 'ChatGPT Plus', email: 'user@example.com' })
      releaseFirstRead!()
      await firstRead

      // Coalesced follow-up read completes automatically with the Plus model list.
      await vi.waitFor(() => {
        expect(h.seenOptions.at(-1)?.[0]?.choices?.map((c) => c.value)).toEqual([
          'gpt-5.3-mini',
          'gpt-5.4-pro',
        ])
      })
      expect(h.hiddenSessionReads()).toBe(2)
    } finally {
      await h.cleanup()
    }
  })

  it('clears cached Codex limits when switching ChatGPT plans/workspaces so stale monthly caps do not carry over', async () => {
    const h = await createCodexPlanHarness({
      initialAccount: {
        kind: 'account',
        label: 'ChatGPT Enterprise',
        email: 'member@corp.example',
      },
      modelsForPlan: () => modelConfig(['gpt-5.3-mini']),
    })
    try {
      await h.agents.detectAll()
      await h.agents.ensureReady('codex')
      h.agents.setLimit('codex', {
        window: 'monthly',
        label: 'Monthly',
        usedPercent: 100,
        resetsAt: 1_798_761_600_000,
        state: 'reached',
        observedAt: 1_770_000_000_000,
      })
      expect(h.agents.limitsOf('codex').map((l) => l.window)).toEqual(['monthly'])

      h.emitAccount({
        kind: 'account',
        label: 'ChatGPT Business Premium',
        email: 'member@corp.example',
      })
      expect(h.agents.limitsOf('codex')).toEqual([])
    } finally {
      await h.cleanup()
    }
  })
})

describe('Codex plan limits', () => {
  it('prunes stale reached Codex monthly spend-control limits on restore and live setLimit', async () => {
    const detect = vi.fn(async (): Promise<Detection> => ({
      state: 'not-installed',
      detail: 'missing',
      reason: { kind: 'not-installed' },
    }))
    const enterpriseFolder = await tempFolder('kettu-codex-ent-')
    const settings = makeSettings({
      addedAgents: [
        {
          id: 'codex~ent',
          name: 'Codex Enterprise',
          configDir: enterpriseFolder,
          created: true,
        },
      ],
    })
    const { agents } = await createManager({
      catalog: [CODEX],
      settings: () => settings,
      detect,
    })

    // 1. restore(): stale reached monthly alongside active 7d (1% used) is pruned on Codex,
    // whereas pure-Enterprise monthly (no 5h/7d window) is preserved.
    agents.restore({
      version: 1,
      agents: {
        codex: {
          account: {
            kind: 'account',
            label: 'ChatGPT Business Premium',
            email: 'member@biz.example',
          },
          limits: [
            {
              window: 'seven_day',
              label: 'Weekly',
              usedPercent: 1,
              resetsAt: 1_770_600_000_000,
              state: 'ok',
              observedAt: 1_770_000_000_000,
            },
            {
              window: 'monthly',
              label: 'Monthly',
              usedPercent: 100,
              resetsAt: 1_798_761_600_000,
              state: 'reached',
              observedAt: 1_770_000_000_000,
            },
          ],
        },
        'codex~ent': {
          account: {
            kind: 'account',
            label: 'ChatGPT Enterprise',
            email: 'member@ent.example',
          },
          limits: [
            {
              window: 'monthly',
              label: 'Monthly',
              usedPercent: 100,
              resetsAt: 1_798_761_600_000,
              state: 'reached',
              observedAt: 1_770_000_000_000,
            },
          ],
        },
      },
    })

    expect(agents.limitsOf('codex').map((l) => l.window)).toEqual(['seven_day'])
    expect(agents.limitsOf('codex~ent').map((l) => l.window)).toEqual(['monthly'])

    // 2. setLimit(): a fresher live 7d update clears an older stale reached monthly limit.
    agents.setLimit('codex~ent', {
      window: 'seven_day',
      label: 'Weekly',
      usedPercent: 1,
      resetsAt: 1_770_600_000_000,
      state: 'ok',
      observedAt: 1_770_000_060_000,
    })
    expect(agents.limitsOf('codex~ent').map((l) => l.window)).toEqual(['seven_day'])
  })

  it('refreshes stale cached options for a non-running generic agent like Devin on age or binary update (#5582)', async () => {
    const dir = await tempFolder('kettu-devin-stale-options-')
    const binaryFile = path.join(dir, 'devin')
    await writeFile(binaryFile, '#!/bin/sh\necho 3000.17.16\n', 'utf8')
    await chmod(binaryFile, 0o755)

    let currentVersion = '3000.17.16'
    let now = Date.now()
    let diskSaves = 0
    let launches = 0
    let unprompted = true
    let serverChoices = [
      { value: 'gpt-6-2-astra-medium', name: 'GPT-6.2 Astra' },
      { value: 'gpt-6-3-astra-medium', name: 'GPT-6.3 Astra' },
    ]

    const savedFiles: AgentOptionsFile[] = []
    const optionsFile = {
      file: path.join(dir, 'agent-options.json'),
      load: async () => ({
        version: 1 as const,
        agents: {
          devin: {
            agentId: 'devin' as const,
            config: [
              {
                id: 'model',
                name: 'Model',
                category: 'model' as const,
                type: 'select' as const,
                value: 'gpt-6-2-astra-medium',
                choices: [{ value: 'gpt-6-2-astra-medium', name: 'GPT-6.2 Astra' }],
              },
            ],
            levels: {},
            remembered: {},
            // Two days stale at test start (matching a cached entry from before a model rollout).
            observedAt: now - 48 * 60 * 60_000,
          },
        },
      }),
      save: (data: AgentOptionsFile) => {
        diskSaves++
        savedFiles.push(structuredClone(data))
      },
      flush: async () => {},
    } as unknown as JsonFile<AgentOptionsFile>

    const optionsStore = new AgentOptionsStore({
      file: optionsFile,
      changed: () => {},
      now: () => now,
    })
    await optionsStore.load()

    const settings = makeSettings({
      agents: { devin: { enabled: true } },
    })

    const env = new EnvironmentService({
      platform: process.platform === 'win32' ? 'win32' : process.platform,
      nodeRuntime: { command: process.execPath, env: {} },
      baseEnv: { PATH: '', HOME: dir },
      resolve: async ({ baseEnv }) => ({
        env: baseEnv,
        source: 'inherited',
        shell: null,
        durationMs: 0,
        warning: null,
      }),
      probe: async () => ({ nodeVersion: null, npmPath: null, nodePath: null }),
    })

    const agents = new AgentManager({
      catalog: [DEVIN],
      platform: process.platform === 'win32' ? 'win32' : process.platform,
      nodeRuntime: { command: process.execPath, env: {} },
      appVersion: '0.1.71',
      env,
      diagnostics: new Diagnostics(),
      detect: async () => ({
        state: 'available',
        spec: {
          command: binaryFile,
          args: ['acp'],
          env: {},
          shell: false,
          display: { command: binaryFile, args: ['acp'], env: {} },
        },
        adapter: null,
        cli: { path: binaryFile, version: currentVersion, variable: null, problem: null },
      }),
      launcher: {
        launch: (): SpawnedAgent => {
          launches++
          let resolveExited!: (info: ExitInfo) => void
          let exitedFlag = false
          const exited = new Promise<ExitInfo>((resolve) => {
            resolveExited = resolve
          })
          const finish = (): void => {
            if (exitedFlag) return
            exitedFlag = true
            resolveExited({ code: 0, signal: null })
          }
          return {
            transport: {
              kind: 'stdio',
              stdin: new PassThrough(),
              stdout: new PassThrough(),
            },
            child: {} as SpawnedAgent['child'],
            pid: 9000 + launches,
            startedAt: now,
            exited,
            get hasExited() {
              return exitedFlag
            },
            stop: async () => {
              finish()
              return exited
            },
            kill: async () => finish(),
          }
        },
      },
      drivers: {
        acp: {
          kind: 'process',
          connect: () =>
            ({
              unpromptedSessions: unprompted,
              hiddenSessions: unprompted,
              initialize: async () => ({
                name: 'Devin',
                version: currentVersion,
                capabilities: {
                  loadSession: true,
                  listSessions: true,
                  resumeSession: false,
                  closeSession: true,
                  deleteSession: false,
                  forkSession: false,
                  forkAtMessage: false,
                  ownTitles: null,
                  logout: false,
                  steering: false,
                  mcpHttp: true,
                  mcpSse: false,
                  mcpStdio: true,
                  prompt: { image: true, audio: false, embeddedContext: true },
                },
                authMethods: [],
                raw: {},
              }),
              authenticate: async () => {},
              newSession: async () => ({
                sessionId: `devin-opt-${launches}`,
                config: [
                  {
                    id: 'model',
                    name: 'Model',
                    category: 'model',
                    type: 'select',
                    value: serverChoices[serverChoices.length - 1]!.value,
                    choices: [...serverChoices],
                  },
                ],
              }),
              loadSession: async () => ({ config: [] }),
              listSessions: async () => ({ sessions: [], nextCursor: null }),
              prompt: async () => ({ stopReason: 'end_turn', tokens: null, models: [] }),
              cancel: async () => {},
              setConfigOption: async () => [],
              closeSession: async () => {},
              removeHidden: async () => {},
              register: () => () => {},
              close: () => {},
              isClosed: false,
            }) as unknown as AgentConnection,
        },
      },
      settings: () => settings,
      reportsDir: path.join(dir, 'reports'),
      adaptersDir: dir,
      probeCli: async () => ({ version: currentVersion }),
      timings: { idleMs: 60_000, optionsStaleMs: 6 * 60 * 60_000 },
      status: () => {},
      processes: () => {},
      authCommands: () => {},
    })

    agents.hooks = {
      liveSessions: () => 0,
      activeSessions: () => 0,
      busySessions: () => 0,
      agentExited: () => {},
      signedIn: () => {},
      accountChanged: () => {},
      optionsKnown: (id) => optionsStore.known(id),
      optionsMeta: (id) => {
        const entry = optionsStore.get(id)
        if (!entry) return null
        return {
          observedAt: entry.observedAt,
          configFingerprint: optionsStore.configFingerprint(id),
        }
      },
      optionsFingerprintSeen: (id, fp) => {
        optionsStore.setConfigFingerprint(id, fp)
      },
      optionsSeen: (id, config) => {
        optionsStore.started(id, config)
      },
      configChanged: () => {},
    }

    try {
      await agents.detectAll()
      expect(agents.runtime('devin')).toBeNull()

      // 1. Stale 48h-old cache is flagged even while Devin is not running.
      expect(await agents.hasStaleConfigOptions('devin')).toBe(true)

      // 2. readOptions() starts Devin on demand and refreshes GPT-6.3 Astra into agent-options.json.
      await agents.readOptions('devin')
      expect(launches).toBe(1)
      expect(optionsStore.get('devin')?.config[0]?.choices?.map((c) => c.value)).toContain(
        'gpt-6-3-astra-medium',
      )
      expect(optionsStore.configFingerprint('devin')).toContain('3000.17.16')
      expect(await agents.hasStaleConfigOptions('devin')).toBe(false)

      // Stop Devin to simulate returning to non-running state.
      await agents.stop('devin')
      expect(agents.runtime('devin')).toBeNull()

      // 3. While fresh and binary unchanged, readOptions() does not respawn Devin.
      await agents.readOptions('devin')
      expect(launches).toBe(1)

      // 4. Upgrading the Devin binary immediately invalidates the cache and refreshes on demand.
      currentVersion = '3000.17.17'
      serverChoices = [
        ...serverChoices,
        { value: 'gpt-6-3-astra-fusion', name: 'GPT-6.3 Astra Fusion' },
      ]
      await writeFile(binaryFile, '#!/bin/sh\necho 3000.17.17\n# updated binary\n', 'utf8')
      await agents.check('devin')
      expect(await agents.hasStaleConfigOptions('devin')).toBe(true)
      await agents.readFirstOptions('devin')
      expect(launches).toBe(2)
      expect(optionsStore.get('devin')?.config[0]?.choices?.map((c) => c.value)).toContain(
        'gpt-6-3-astra-fusion',
      )
      expect(await agents.hasStaleConfigOptions('devin')).toBe(false)

      // 5. Even when models stay identical after an age refresh, AgentOptionsStore persists observedAt.
      const savesBefore = diskSaves
      now += 2 * 60 * 60_000
      optionsStore.started('devin', optionsStore.get('devin')!.config)
      expect(diskSaves).toBe(savesBefore + 1)
      expect(savedFiles.at(-1)?.agents.devin?.observedAt).toBe(now)

      // 6. An agent whose connection reports unpromptedSessions=false is not repeatedly spawned.
      await agents.stop('devin')
      unprompted = false
      currentVersion = '3000.17.18'
      await agents.check('devin')
      expect(await agents.hasStaleConfigOptions('devin')).toBe(true)
      await agents.readOptions('devin')
      expect(launches).toBe(3)
      expect(await agents.hasStaleConfigOptions('devin')).toBe(false)
      await agents.stop('devin')
      await agents.readOptions('devin')
      expect(launches).toBe(3)
    } finally {
      await agents.stopAll()
    }
  })
})

describe('Windows NVM for Windows 2.0 proxy install-source detection (#7858)', () => {
  function makeWinNvmFs(
    files: Record<string, string>,
    realpaths: Record<string, string> = {},
  ): WindowsNvmProxyFs {
    const keyOf = (file: string): string => {
      const normalized = path.win32.normalize(file).toLowerCase()
      return /^[a-z]:\\$/.test(normalized) ? normalized : normalized.replace(/\\+$/, '')
    }
    const fileMap = new Map<string, string>()
    const dirSet = new Set<string>()
    const children = new Map<string, Map<string, string>>()
    const realMap = new Map<string, string>()

    const registerDir = (dir: string): void => {
      let current = path.win32.normalize(dir)
      while (current) {
        const key = keyOf(current)
        dirSet.add(key)
        const parent = path.win32.dirname(current)
        if (!parent || keyOf(parent) === key) break
        const parentKey = keyOf(parent)
        const base = path.win32.basename(current)
        let map = children.get(parentKey)
        if (!map) {
          map = new Map()
          children.set(parentKey, map)
        }
        map.set(base.toLowerCase(), base)
        current = parent
      }
    }

    for (const [filePath, content] of Object.entries(files)) {
      const normalized = path.win32.normalize(filePath)
      fileMap.set(keyOf(normalized), content)
      const dir = path.win32.dirname(normalized)
      registerDir(dir)
      const dirKey = keyOf(dir)
      const base = path.win32.basename(normalized)
      let map = children.get(dirKey)
      if (!map) {
        map = new Map()
        children.set(dirKey, map)
      }
      map.set(base.toLowerCase(), base)
    }
    for (const [from, to] of Object.entries(realpaths)) {
      realMap.set(keyOf(from), path.win32.normalize(to))
    }

    return {
      isDir: async (dir) => dirSet.has(keyOf(dir)),
      isFile: async (file) => fileMap.has(keyOf(file)),
      readDir: async (dir) => [...(children.get(keyOf(dir))?.values() ?? [])],
      readText: async (file, limit = 64 * 1024) => {
        const text = fileMap.get(keyOf(file))
        return text !== undefined && Buffer.byteLength(text, 'utf8') <= limit ? text : null
      },
      realpath: async (file) => {
        const normalized = path.win32.normalize(file)
        const exact = realMap.get(keyOf(normalized))
        if (exact) return exact
        for (const [fromKey, target] of realMap) {
          if (keyOf(normalized).startsWith(`${fromKey}\\`)) {
            return path.win32.join(target, normalized.slice(fromKey.length + 1))
          }
        }
        return normalized
      },
    }
  }

  it('detects npm global installs behind NVM 2.0 .nodejs proxies for OpenCode and Gemini and surfaces the update plan', async () => {
    const root = await tempFolder('kettu-win-nvm2-proxy-')
    const home = 'C:\\Users\\alice'
    const localAppData = `${home}\\AppData\\Local`
    const nvmRoot = `${localAppData}\\Author Software\\nvm`
    const v24 = `${nvmRoot}\\installs\\v24.22.2`
    const openCodeProxy = `${nvmRoot}\\.nodejs\\opencode.exe`
    const geminiProxy = `${nvmRoot}\\.nodejs\\gemini.exe`
    const nodeProxy = `${nvmRoot}\\.nodejs\\node.exe`
    const npmProxy = `${nvmRoot}\\.nodejs\\npm.exe`
    let openCodeVersion = '2.6.4'
    const runs: Array<{ program: string; args: string[] }> = []

    const nvmFs = makeWinNvmFs(
      {
        [`${nvmRoot}\\proxy.exe`]: 'MZ',
        [`${nvmRoot}\\.shim\\node.exe`]: 'MZ',
        [`${nvmRoot}\\.shim\\npm.exe`]: 'MZ',
        [`${nvmRoot}\\.shim\\opencode.exe`]: 'MZ',
        [`${nvmRoot}\\.shim\\gemini.exe`]: 'MZ',
        [`${v24}\\node.exe`]: 'MZ',
        [`${v24}\\opencode.cmd`]:
          '@ECHO off\r\nSET dp0=%~dp0\r\n"%dp0%\\node_modules\\@opencode\\cli\\bin\\opencode.exe" %*\r\n',
        [`${v24}\\node_modules\\@opencode\\cli\\bin\\opencode.exe`]: 'MZ',
        [`${v24}\\gemini.cmd`]:
          '@ECHO off\r\nSET dp0=%~dp0\r\n"%dp0%\\node.exe" "%dp0%\\node_modules\\@google\\gemini-cli\\dist\\index.js" %*\r\n',
        [`${v24}\\node_modules\\@google\\gemini-cli\\dist\\index.js`]: 'console.log(1)\n',
      },
      {
        [`${nvmRoot}\\.nodejs`]: `${nvmRoot}\\.shim`,
      },
    )

    const nodeRuntime = { command: nodeProxy, env: {} }
    const env = new EnvironmentService({
      platform: 'win32',
      nodeRuntime,
      baseEnv: {
        PATH: `${nvmRoot}\\.nodejs`,
        USERPROFILE: home,
        LOCALAPPDATA: localAppData,
      },
      resolve: async ({ baseEnv }) => ({
        env: baseEnv,
        source: 'inherited',
        shell: null,
        durationMs: 0,
        warning: null,
      }),
      probe: async () => ({
        nodeVersion: 'v24.22.2',
        npmPath: npmProxy,
        nodePath: nodeProxy,
      }),
    })

    const agents = new AgentManager({
      catalog: [OPENCODE, GEMINI],
      platform: 'win32',
      nodeRuntime,
      appVersion: '0.0.0-test',
      env,
      diagnostics: new Diagnostics(),
      launcher: {
        launch: () => {
          throw new Error('not launched in this test')
        },
      },
      settings: () =>
        makeSettings({
          agents: {
            opencode: { enabled: true },
            gemini: { enabled: true },
          },
        }),
      reportsDir: path.join(root, 'reports'),
      adaptersDir: root,
      windowsNvmProxy: {
        fs: nvmFs,
        readRegistry: async () => null,
      },
      detect: async (def) => {
        if (def.id === 'opencode') {
          return {
            ...availableBinaryDetection(openCodeProxy),
            cli: { path: openCodeProxy, version: openCodeVersion, variable: null, problem: null },
          }
        }
        return {
          ...availableBinaryDetection(geminiProxy, ['--acp']),
          cli: { path: geminiProxy, version: '0.1.0', variable: null, problem: null },
        }
      },
      fetchLatest: async ({ package: pkg }) => ({
        adapterVersion: pkg === '@opencode/cli' ? '2.6.5' : '0.2.0',
        cliVersion: null,
      }),
      runProgram: async (run) => {
        runs.push({ program: run.program, args: [...run.args] })
        openCodeVersion = '2.6.5'
        return {
          code: 0,
          signal: null,
          output: new TextRing(1024),
          stdout: 'updated\n',
          timedOut: false,
          aborted: false,
        }
      },
      status: () => {},
      processes: () => {},
      authCommands: () => {},
    })

    try {
      await agents.list()
      expect(agents.status('opencode').cli?.method).toBe('npm')
      expect(agents.status('gemini').cli?.method).toBe('npm')

      await agents.checkUpdates()
      await vi.waitFor(() => {
        expect(agents.status('opencode').cli?.update).toEqual({
          version: '2.6.5',
          command: `npm install -g --prefix '${v24}' '@opencode/cli@latest'`,
        })
        expect(agents.status('gemini').cli?.update).toEqual({
          version: '0.2.0',
          command: `npm install -g --prefix '${v24}' '@google/gemini-cli@latest'`,
        })
      })

      await agents.updateCli('opencode')
      expect(runs).toHaveLength(1)
      expect(runs[0]?.program).toBe(npmProxy)
      expect(runs[0]?.args.slice(0, 5)).toEqual([
        'install',
        '-g',
        '--prefix',
        v24,
        '@opencode/cli@latest',
      ])
      expect(agents.status('opencode').cli?.update).toBeNull()
    } finally {
      await agents.stopAll()
    }
  })
})
