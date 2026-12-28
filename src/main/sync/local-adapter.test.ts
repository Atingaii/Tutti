// 桌面端工作区同步适配器与 11 域端到端集成测试：
// 覆盖 5 个新接通同步域（plugins、skills.custom、optional.bots、optional.routines、optional.providers）
// 的导出 -> E2EE 加密 -> 跨机解密 -> 落盘闭环、安全红线、S6 门禁批准后真实安装、
// 4 个可选扩展开关隔离、删除同步、11 域快照回滚与 agent-host 未就绪优雅降级。

import { createHash } from 'node:crypto'
import { existsSync } from 'node:fs'
import { chmod, mkdir, mkdtemp, readFile, rm, symlink, writeFile } from 'node:fs/promises'
import os from 'node:os'
import path from 'node:path'
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import type { AccountStatus } from '@shared/account'
import type { AgentStatus, HostEvent, Project, SessionSummary } from '@shared/agent-host'
import type { BotRemoteAnswer } from '@shared/bots'
import {
  encodeSyncItemId,
  isValidSyncItemId,
  type ConfigSyncDomain,
  type SyncDeleteResult,
  type SyncPutResult,
  type SyncRemoteGetResult,
  type SyncRemoteItemMeta,
  type SyncRemoteStatus,
  type SyncStorageBackend,
} from '@shared/config-sync'
import type {
  HostConfigSyncBridge,
  HostSyncMemoryEntry,
  HostSyncApplyItemOutcome,
  HostSyncApplyRequest,
} from '@shared/config-sync-bridge'
import type { CommunityListing } from '@shared/market-community'
import type { MarketListing } from '@shared/market-publish'
import type { MarketServer, MarketSkill } from '@shared/marketplace'
import { applyListEdit, DEFAULT_SETTINGS, type HostSettings } from '@shared/settings'
import { BUILTIN_THEME_ID, parseThemeFile, THEME_FORMAT, type Theme } from '@shared/themes'
import { BotManager, type BotSessionBridge } from '../../agent-host/bots/manager'
import { CommandsService, USER_COMMANDS_DIR } from '../../agent-host/commands/service'
import {
  MarketSkillsService,
  skillFolder,
  skillsCatalogFile,
} from '../../agent-host/marketplace/skills'
import { MemoryService } from '../../agent-host/memory/service'
import { PluginsService } from '../../agent-host/plugins/service'
import { emptyPluginsFile, type PluginsFile } from '../../agent-host/plugins/store'
import { ProviderLibrary } from '../../agent-host/providers/library'
import { RolesService, USER_ROLES_DIR } from '../../agent-host/roles/service'
import { RoutinesManager } from '../../agent-host/routines/manager'
import { routinesFile } from '../../agent-host/storage'
import { AgentHostSyncBridge } from '../../agent-host/sync-bridge'
import type { ThreadStore } from '../../agent-host/threads/store'
import { emptyWorkflowsFile, WorkflowLibrary } from '../../agent-host/workflow/library'
import { NO_SYSTEM_ENCRYPTION } from '../../daemon/key'
import { createLogger } from '../log'
import type { MarketKeys } from '../market-keys'
import { loadAccessKey, saveAccessKey } from '../remote-identity'
import { SettingsStore } from '../settings'
import { Sharing } from '../sharing'
import { SshSecretsStore, sshSecretsFile } from '../ssh-secrets'
import { SshVault, sshVaultFile } from '../ssh-vault'
import { readPluginThemes, readThemeFolder, readThemeSources, ThemeStore } from '../themes'
import { SyncBackendError } from './cloud-backend'
import { InMemorySyncKeyStore } from './crypto'
import { DesktopLocalSyncAdapter } from './local-adapter'
import { ConfigSyncManager, SyncRollbackError, type SyncApplyBatch } from './manager'
import { ConfigSyncService } from './service'
import { exportPortableWorkspace, type ExportedSyncItems } from './provider'

const SCHEMA = 'https://agent-plugins.org/schemas/1.0.0/plugin.schema.json'
const MCP_SCHEMA = 'https://agent-plugins.org/schemas/1.0.0/mcp.schema.json'
const noopLog = () => {}
const testLogger = createLogger('sync-test')

let root: string

beforeEach(async () => {
  root = await mkdtemp(path.join(os.tmpdir(), 'tutti-sync-e2e-'))
})

afterEach(async () => {
  // A sync the services started can still be writing when the test ends.
  await rm(root, { recursive: true, force: true, maxRetries: 10, retryDelay: 50 })
})

/** 内存云端密文库：仅保存密文与元数据，便于断言零明文密钥泄漏与验证删除墓碑。 */
class FakeSyncVaultServer implements SyncStorageBackend {
  readonly id = 'kettu-cloud'
  vaultGeneration = 1
  private revision = 0
  readonly store = new Map<
    string,
    {
      domain: ConfigSyncDomain
      itemId: string
      schemaVersion: number
      etag: string
      revision: number
      updatedAt: number
      deleted: boolean
      ciphertext: Uint8Array | null
      deviceId: string | null
    }
  >()

  private k(domain: ConfigSyncDomain, itemId: string): string {
    return `${domain}\0${itemId}`
  }

  private assertValidItemId(itemId: string): void {
    if (!isValidSyncItemId(itemId)) {
      throw new SyncBackendError('http_error', 'Invalid sync itemId.', { status: 400 })
    }
  }

  private usedBytes(): number {
    let total = 0
    for (const item of this.store.values()) {
      if (!item.deleted && item.ciphertext) total += item.ciphertext.byteLength
    }
    return total
  }

  async status(): Promise<SyncRemoteStatus> {
    return {
      enabled: true,
      vaultGeneration: this.vaultGeneration,
      cursor: this.revision,
      usedBytes: this.usedBytes(),
      quotaBytes: 20 * 1024 * 1024,
    }
  }

  async list(params?: {
    domain?: ConfigSyncDomain
    since?: number
    includeDeleted?: boolean
  }): Promise<{ vaultGeneration: number; nextCursor: number; items: SyncRemoteItemMeta[] }> {
    const since = params?.since ?? 0
    const items: SyncRemoteItemMeta[] = []
    for (const entry of this.store.values()) {
      if (params?.domain && entry.domain !== params.domain) continue
      if (entry.revision <= since) continue
      if (entry.deleted && !params?.includeDeleted) continue
      items.push({
        domain: entry.domain,
        itemId: entry.itemId,
        schemaVersion: entry.schemaVersion,
        etag: entry.etag,
        revision: entry.revision,
        updatedAt: entry.updatedAt,
        deleted: entry.deleted,
        sizeBytes: entry.ciphertext?.byteLength ?? 0,
        deviceId: entry.deviceId,
      })
    }
    items.sort((a, b) => a.revision - b.revision)
    return { vaultGeneration: this.vaultGeneration, nextCursor: this.revision, items }
  }

  async get(domain: ConfigSyncDomain, itemId: string): Promise<SyncRemoteGetResult> {
    this.assertValidItemId(itemId)
    const entry = this.store.get(this.k(domain, itemId))
    if (!entry) return null
    if (entry.deleted) {
      return {
        deleted: true,
        revision: entry.revision,
        updatedAt: entry.updatedAt,
        etag: entry.etag,
      }
    }
    return {
      deleted: false,
      domain: entry.domain,
      itemId: entry.itemId,
      schemaVersion: entry.schemaVersion,
      vaultGeneration: this.vaultGeneration,
      etag: entry.etag,
      revision: entry.revision,
      updatedAt: entry.updatedAt,
      ciphertext: new Uint8Array(entry.ciphertext!),
      deviceId: entry.deviceId,
    }
  }

  async put(params: {
    domain: ConfigSyncDomain
    itemId: string
    schemaVersion: number
    vaultGeneration: number
    ciphertext: Uint8Array
    ifMatch?: string
    ifNoneMatch?: '*'
    deviceId: string
  }): Promise<SyncPutResult> {
    this.assertValidItemId(params.itemId)
    if (params.vaultGeneration !== this.vaultGeneration) {
      return {
        ok: false,
        reason: 'vault_generation_mismatch',
        serverGeneration: this.vaultGeneration,
      }
    }
    const key = this.k(params.domain, params.itemId)
    const existing = this.store.get(key)
    if (params.ifNoneMatch === '*' && existing && !existing.deleted) {
      return { ok: false, reason: 'etag_mismatch', currentEtag: existing.etag }
    }
    if (params.ifMatch && existing && !existing.deleted && existing.etag !== params.ifMatch) {
      return { ok: false, reason: 'etag_mismatch', currentEtag: existing.etag }
    }
    this.revision += 1
    const etag = createHash('sha256')
      .update(params.ciphertext)
      .update(`:${this.revision}`)
      .digest('hex')
      .slice(0, 24)
    const updatedAt = Date.now()
    this.store.set(key, {
      domain: params.domain,
      itemId: params.itemId,
      schemaVersion: params.schemaVersion,
      etag,
      revision: this.revision,
      updatedAt,
      deleted: false,
      ciphertext: new Uint8Array(params.ciphertext),
      deviceId: params.deviceId,
    })
    return {
      ok: true,
      etag,
      revision: this.revision,
      updatedAt,
      vaultGeneration: this.vaultGeneration,
      usedBytes: this.usedBytes(),
    }
  }

  async delete(params: {
    domain: ConfigSyncDomain
    itemId: string
    vaultGeneration: number
    ifMatch?: string
  }): Promise<SyncDeleteResult> {
    this.assertValidItemId(params.itemId)
    if (params.vaultGeneration !== this.vaultGeneration) {
      return {
        ok: false,
        reason: 'vault_generation_mismatch',
        serverGeneration: this.vaultGeneration,
      }
    }
    const key = this.k(params.domain, params.itemId)
    const existing = this.store.get(key)
    if (!existing || existing.deleted) return { ok: false, reason: 'not_found' }
    this.revision += 1
    const updatedAt = Date.now()
    this.store.set(key, {
      ...existing,
      deleted: true,
      ciphertext: null,
      revision: this.revision,
      updatedAt,
    })
    return {
      ok: true,
      revision: this.revision,
      updatedAt,
      vaultGeneration: this.vaultGeneration,
      usedBytes: this.usedBytes(),
    }
  }

  async reset(): Promise<{ vaultGeneration: number; usedBytes: number }> {
    this.store.clear()
    this.vaultGeneration += 1
    this.revision = 0
    return { vaultGeneration: this.vaultGeneration, usedBytes: 0 }
  }

  /** 将云端所有密文字节合并，用于验证任何明文凭据从未裸露于密文载荷中。 */
  allCiphertextUtf8(): string {
    const chunks: string[] = []
    for (const entry of this.store.values()) {
      if (entry.ciphertext) chunks.push(Buffer.from(entry.ciphertext).toString('utf8'))
    }
    return chunks.join('\n')
  }
}

interface MarketPackageSpec {
  id: string
  name: string
  version: string
  files: Record<string, string | Buffer>
}

function makeHostSettings(settings: SettingsStore): HostSettings {
  const file = settings.get()
  return {
    locale: 'zh-CN',
    initialSetupDone: true,
    agents: {},
    addedAgents: [],
    disabledAgents: [],
    proxy: { mode: 'environment' },
    git: { ...DEFAULT_SETTINGS.git },
    mcp: { kettu: { off: file.mcp.kettu.off } },
    marketplace: file.marketplace,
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

function fakeAgent(id: AgentStatus['id'], name: string): AgentStatus {
  return {
    id,
    name,
    harnessId: id as AgentStatus['harnessId'],
    harnessName: name,
    isDefault: true,
    hidden: false,
    disabled: false,
    apiKey: null,
    state: 'ready',
    version: '1.0.0',
    package: null,
    signIn: 'signed-in',
    authMethods: [],
    canLogout: false,
    account: null,
    limits: [],
    detail: null,
    installUrl: null,
    progress: [],
    launchCommand: id,
    binaryOverride: null,
    binaryCommand: null,
    update: null,
    updateCheckedAt: null,
    updateSkipped: false,
    task: null,
    installMethods: [],
    cli: null,
    configDir: null,
    kettuServer: { runs: true, active: true },
    capabilities: {
      loadSession: true,
      listSessions: true,
      resumeSession: true,
      closeSession: true,
      deleteSession: true,
      forkSession: false,
      forkAtMessage: false,
      steering: true,
      reports: false,
      context: false,
      liveContext: false,
      account: false,
      mcpHttp: true,
      prompt: null,
    },
  }
}

function makeFakeBotSessions(): BotSessionBridge {
  let seq = 1
  return {
    deliverReport: vi.fn(async () => {}),
    showReport: vi.fn(async () => {}),
    stopSession: vi.fn(async () => {}),
    createMainSession: vi.fn(async () => ({ sessionId: `main-${seq++}` })),
    createWorkSession: vi.fn(async () => ({ sessionId: `work-${seq++}`, branch: 'main' })),
    sendMessage: vi.fn(async () => {}),
    archiveSession: vi.fn(async () => {}),
    deleteSession: vi.fn(async () => {}),
    refreshRelease: vi.fn(async () => {}),
    releaseBotSessions: vi.fn(async () => []),
    deleteBotSessions: vi.fn(async () => []),
    detachSession: vi.fn(async () => true),
    addBotWorkRequestEntry: vi.fn(),
    settleBotWorkRequestEntry: vi.fn(),
    pendingWorkPermissions: vi.fn(() => []),
    hasActiveMainSession: vi.fn(() => false),
    isSessionWaiting: vi.fn(() => false),
    workState: vi.fn(() => null),
    readLatestReply: vi.fn(async () => null),
    syncBotIdentity: vi.fn(),
    rebindBotSessionsHome: vi.fn(async () => []),
    countBotWorkSessions: () => 0,
    countBotMainSessions: () => 0,
    isBotMainNonEmpty: () => false,
    isSessionRunning: () => false,
    isSessionInFront: () => false,
    markRead: vi.fn(),
    upsertReceiptJob: vi.fn(),
    upsertRequestCard: vi.fn(),
    addHandoffEntry: vi.fn(() => `handoff-${seq++}`),
    updateHandoffEntry: vi.fn(),
  }
}

async function getBotOrNull(bots: BotManager, botId: string) {
  return bots.get(botId).catch(() => null)
}

const PRO_ACCOUNT: AccountStatus = {
  state: 'signed-in',
  account: { id: 'acct-e2e-1', email: 'dev@kettu.sh', name: 'Maintainer', avatar: null },
  subscription: 'active',
  plan: { id: 'pro', name: 'Pro', maxDevices: 10, storageBytes: 20 * 1024 * 1024 * 1024 },
  usage: null,
  points: null,
  manageUrl: 'https://www.kettu.sh/account/',
  pointsUrl: 'https://www.kettu.sh/points/',
  plainText: false,
}

async function createDesktopDevice(params: {
  deviceId: string
  deviceName: string
  vault: FakeSyncVaultServer
  marketPackages: Record<string, MarketPackageSpec>
  projects?: Project[]
  enableNewDomains?: boolean
}) {
  const userDataPath = path.join(root, params.deviceId)
  await mkdir(userDataPath, { recursive: true })

  const settings = await SettingsStore.load(userDataPath)
  const sshSecrets = await SshSecretsStore.load({
    file: path.join(userDataPath, 'ssh-secrets.json'),
    cipher: null,
    changed: () => {},
    log: testLogger,
  })
  const sshVault = await SshVault.load({
    file: sshVaultFile(userDataPath),
    secrets: sshSecrets,
    changed: () => {},
    log: testLogger,
  })

  const events: HostEvent[] = []
  const warnings: string[] = []
  const pluginSecrets: Record<string, Record<string, string>> = {}
  const providerKeys: Record<string, string> = {}
  const projects = params.projects ?? []
  let agentHostOnline = true

  const marketSkills = new MarketSkillsService({
    userDataPath,
    file: skillsCatalogFile(userDataPath, noopLog),
    log: noopLog,
    platform: process.platform === 'win32' ? 'win32' : 'darwin',
    home: userDataPath,
    settings: () => settings.get().marketplace.skills,
    agents: () => [],
    configFolder: () => null,
    codexSkills: async () => null,
    kettu: async () => {
      throw new Error('not used')
    },
  })

  let workflowsSaved = emptyWorkflowsFile()
  const workflows: WorkflowLibrary = new WorkflowLibrary({
    dir: path.join(userDataPath, 'workflows'),
    file: {
      load: async () => structuredClone(workflowsSaved),
      save: (value) => {
        workflowsSaved = structuredClone(value)
      },
      flush: async () => {},
    },
    knownTools: () => ({ mcp: new Set(), skills: new Set() }),
    log: noopLog,
    pluginOn: (id) => plugins.on(id),
  })
  await workflows.load()

  let pluginsSaved: PluginsFile = emptyPluginsFile()
  const listingFor = (spec: MarketPackageSpec): MarketListing => ({
    id: spec.id,
    handle: 'kettu',
    slug: spec.name,
    name: spec.name,
    kind: 'agent-plugin',
    description: `${spec.name} plugin`,
    visibility: 'public',
    official: false,
    version: spec.version,
    versions: [spec.version],
    installs: 0,
    updatedAt: '2026-12-08T00:00:00Z',
    mine: false,
  })

  const plugins: PluginsService = new PluginsService({
    userDataPath,
    file: {
      load: async () => structuredClone(pluginsSaved),
      save: (value) => {
        pluginsSaved = structuredClone(value)
      },
      flush: async () => {},
    },
    log: noopLog,
    appVersion: '0.3.0',
    settings: async () => {
      const m = settings.get().marketplace
      return { skills: [...m.skills], servers: [...m.mcp] }
    },
    editSettings: async (edit) => {
      const m = settings.get().marketplace
      const nextSkills: MarketSkill[] = edit.skills
        ? applyListEdit(m.skills, edit.skills)
        : m.skills
      const nextServers: MarketServer[] = edit.servers ? applyListEdit(m.mcp, edit.servers) : m.mcp
      settings.update({ marketplace: { skills: nextSkills, mcp: nextServers } }, { plugins: true })
    },
    keepSkill: (id, name, files) => marketSkills.keepFiles(id, name, files),
    workflows: {
      install: (text, origin) => workflows.installPlugin(text, origin),
      remove: (id, keep) => workflows.removePlugin(id, keep),
      changed: () => workflows.pluginChanged(),
    },
    kettu: async (listingId) => {
      const spec = params.marketPackages[listingId]
      if (!spec) throw new Error(`Listing ${listingId} not found`)
      return {
        listing: listingFor(spec),
        files: Object.entries(spec.files).map(([filePath, data]) => ({
          path: filePath,
          data: typeof data === 'string' ? Buffer.from(data, 'utf8') : Buffer.from(data),
        })),
      }
    },
    listing: async (listingId): Promise<CommunityListing> => {
      const spec = params.marketPackages[listingId]
      if (!spec) return { state: 'gone' }
      return { state: 'listed', listing: listingFor(spec), server: null, bundle: null }
    },
    secretsSet: (pluginId) => Object.keys(pluginSecrets[pluginId] ?? {}),
    changed: () => {},
  })
  await plugins.load()

  const bots = new BotManager({
    userDataPath,
    platform: 'darwin',
    hostName: () => params.deviceName,
    settings: () => makeHostSettings(settings),
    projects: () => projects,
    agents: () => [fakeAgent('claude-code', 'Claude Code'), fakeAgent('codex', 'Codex')],
    sessions: makeFakeBotSessions(),
    remote: async (): Promise<BotRemoteAnswer> => ({ ok: true, data: [] }),
    emit: (event) => events.push(event),
    log: noopLog,
  })
  await bots.load()

  const fakeThreads = {
    routine: async (name: string) => {
      if (name === 'active') return []
      if (name === 'page') return { runs: [], older: null }
      if (name === 'stats') {
        return {
          runs: 0,
          sessions: 0,
          unseenFailed: 0,
          unseenEnded: 0,
          last: null,
          active: null,
        }
      }
      return null
    },
  } as unknown as ThreadStore

  const routines = new RoutinesManager({
    userDataPath,
    file: routinesFile(userDataPath, noopLog),
    threads: fakeThreads,
    sessions: {
      createRun: async () => ({ id: 'run-1' }) as SessionSummary,
      cancel: async () => {},
      delete: async () => {},
      has: () => false,
      summary: () => null,
    },
    agents: {
      limits: () => [],
      modelOption: () => undefined,
      readLimits: async () => {},
      name: (id) => id,
    },
    log: noopLog,
    resolveProject: async (p) => p,
    events: {
      changed: (routine) => events.push({ type: 'routine.changed', routine }),
      removed: (routineId) => events.push({ type: 'routine.removed', routineId }),
      run: () => {},
      attention: () => {},
      working: () => {},
      paused: () => {},
    },
  })
  await routines.load()

  const providers = new ProviderLibrary({
    userDataPath,
    saveSecretKey: async (providerId, apiKey) => {
      if (apiKey === null) delete providerKeys[providerId]
      else providerKeys[providerId] = apiKey
    },
    log: noopLog,
  })
  await providers.load()

  const memory = params.enableNewDomains
    ? new MemoryService({
        root: path.join(userDataPath, 'memory'),
        log: noopLog,
        projects: () => projects.map((project) => ({ path: project.path, name: project.name })),
        claudeAgents: () => [],
      })
    : undefined
  if (memory) await memory.load()

  let ownRelayKeyValue: string | null = null
  const marketKeysStub: Pick<MarketKeys, 'contentsForHost' | 'isReadOnly' | 'applySyncSecrets'> = {
    isReadOnly: () => false,
    contentsForHost: () => ({
      values: {},
      oauth: {},
      agentEnv: {},
      pluginSecrets: structuredClone(pluginSecrets),
      ...(Object.keys(providerKeys).length > 0
        ? { providerKeys: structuredClone(providerKeys) }
        : {}),
    }),
    applySyncSecrets: async (patch) => {
      for (const [id, key] of Object.entries(patch.providerKeys ?? {})) {
        if (key === null || !key) delete providerKeys[id]
        else providerKeys[id] = key
      }
      for (const [id, vals] of Object.entries(patch.pluginSecrets ?? {})) {
        if (vals === null || Object.keys(vals).length === 0) delete pluginSecrets[id]
        else pluginSecrets[id] = { ...vals }
      }
    },
  }

  const hostBridge = new AgentHostSyncBridge({
    plugins,
    marketSkills,
    bots,
    routines,
    providers,
    ...(memory ? { memory } : {}),
    listProjects: () => projects,
    ...(params.enableNewDomains
      ? {
          applyProjectMeta: (projectPath, patch) => {
            const target = projects.find((project) => project.path === projectPath)
            if (!target) return
            if (typeof patch.name === 'string') target.name = patch.name
            if (patch.icon !== undefined) {
              if (patch.icon === null) delete target.icon
              else target.icon = patch.icon
            }
            if (patch.scripts !== undefined) target.scripts = structuredClone(patch.scripts)
            if (patch.pinnedAt !== undefined) {
              if (patch.pinnedAt === null) delete target.pinnedAt
              else target.pinnedAt = patch.pinnedAt
            }
          },
        }
      : {}),
    log: noopLog,
  })

  const guardedHostBridge: HostConfigSyncBridge = {
    readSnapshot: async () => (agentHostOnline ? hostBridge.readSnapshot() : null),
    applyChanges: async (req) => (agentHostOnline ? hostBridge.applyChanges(req) : null),
  }

  const adapter = new DesktopLocalSyncAdapter({
    userDataPath,
    settings,
    sshVault,
    ...(params.enableNewDomains
      ? {
          marketKeys: marketKeysStub,
          sshSecrets,
          ownRelayKey: {
            read: async () => ownRelayKeyValue,
            write: async (key) => {
              ownRelayKeyValue = key
            },
          },
        }
      : {}),
    agentHost: guardedHostBridge,
    log: {
      info: () => {},
      warn: (msg) => warnings.push(msg),
      error: (msg) => warnings.push(msg),
    },
  })

  const keyStore = new InMemorySyncKeyStore()
  const service = new ConfigSyncService({
    userDataPath,
    getDeviceId: () => params.deviceId,
    getDeviceName: () => params.deviceName,
    getAccountStatus: () => PRO_ACCOUNT,
    isCloudEnabled: () => true,
    getAccessToken: async () => 'fake-access-token',
    keyStore,
    adapter,
    createBackend: () => params.vault,
    log: {
      info: () => {},
      warn: (msg) => warnings.push(msg),
      error: (msg) => warnings.push(msg),
    },
  })
  await service.start()

  return {
    userDataPath,
    settings,
    sshVault,
    sshSecrets,
    memory,
    marketSkills,
    plugins,
    bots,
    routines,
    providers,
    adapter,
    service,
    pluginSecrets,
    providerKeys,
    projects,
    getOwnRelayKey: () => ownRelayKeyValue,
    setOwnRelayKey: (key: string | null) => {
      ownRelayKeyValue = key
    },
    events,
    warnings,
    setAgentHostOnline: (online: boolean) => {
      agentHostOnline = online
    },
    dispose: async () => {
      service.stop()
      await bots.dispose()
      await routines.shutdown()
    },
  }
}

function makeStandardPackages(): Record<string, MarketPackageSpec> {
  return {
    'pkg-plain': {
      id: 'pkg-plain',
      name: 'plain-helper',
      version: '1.0.0',
      files: {
        'plugin.json': JSON.stringify({
          $schema: SCHEMA,
          name: 'plain-helper',
          version: '1.0.0',
          extensions: {
            'sh.kettu': {
              format: 1,
              settings: [
                { key: 'mode', type: 'string', title: 'Mode', default: 'fast' },
                { key: 'apiToken', type: 'secret', title: 'API Token' },
              ],
            },
          },
        }),
        'skills/plain-s/SKILL.md': '---\nname: plain-s\ndescription: Plain skill.\n---\nHi.\n',
      },
    },
    'pkg-script': {
      id: 'pkg-script',
      name: 'script-runner',
      version: '1.0.0',
      files: {
        'plugin.json': JSON.stringify({
          $schema: SCHEMA,
          name: 'script-runner',
          version: '1.0.0',
          extensions: {
            'sh.kettu': {
              format: 1,
              script: './sh.kettu/main.js',
              api: 1,
              permissions: ['sessions.content'],
              settings: [{ key: 'tag', type: 'string', title: 'Tag', default: 'v1' }],
            },
          },
        }),
        'sh.kettu/main.js': 'export default function() {}\n',
      },
    },
    'pkg-native': {
      id: 'pkg-native',
      name: 'native-mcp',
      version: '1.0.0',
      files: {
        'plugin.json': JSON.stringify({
          $schema: SCHEMA,
          name: 'native-mcp',
          version: '1.0.0',
          extensions: { 'sh.kettu': { format: 1 } },
        }),
        'mcp.json': JSON.stringify({
          $schema: MCP_SCHEMA,
          mcpServers: {
            helper: { type: 'stdio', command: './bin/helper', args: [] },
          },
        }),
        'bin/helper.node': Buffer.from([0x7f, 0x45, 0x4c, 0x46]),
      },
    },
  }
}

describe('file-backed sync snapshots', () => {
  it('keeps a LayerFS selection made during a pending settings import', async () => {
    const dir = path.join(root, 'workspace-settings')
    const settings = await SettingsStore.load(dir)
    const adapter = new DesktopLocalSyncAdapter({ userDataPath: dir, settings })
    const imported = !settings.get().git.backgroundFetch
    const job = adapter.applyRemoteChanges({
      settings: { 'git.newSessionWorkspace': 'worktree', 'git.backgroundFetch': imported },
      upserts: [
        {
          domain: 'commands-roles',
          itemId: 'command:sample',
          value: { kind: 'command', name: 'sample', content: '# Sample\n' },
        },
      ],
      deletes: [],
    })
    settings.update({ git: { newSessionWorkspace: 'layerfs' } })
    await job
    await settings.flush()
    const saved = await SettingsStore.load(dir)
    expect(saved.get().git).toMatchObject({
      newSessionWorkspace: 'layerfs',
      backgroundFetch: imported,
    })
  })

  const permissionsApply = process.platform !== 'win32' && process.getuid?.() !== 0

  async function withDevices(
    run: (
      source: Awaited<ReturnType<typeof createDesktopDevice>>,
      peer: Awaited<ReturnType<typeof createDesktopDevice>>,
      connect: () => Promise<void>,
      vault: FakeSyncVaultServer,
    ) => Promise<void>,
  ) {
    const vault = new FakeSyncVaultServer()
    const source = await createDesktopDevice({
      deviceId: 'source',
      deviceName: 'Source',
      vault,
      marketPackages: {},
    })
    const peer = await createDesktopDevice({
      deviceId: 'peer',
      deviceName: 'Peer',
      vault,
      marketPackages: {},
    })
    try {
      await run(
        source,
        peer,
        async () => {
          const { recovery, state } = await source.service.enableFresh()
          expect(state.error).toBeNull()
          expect(
            (await peer.service.restoreWithRecoveryCode(recovery.recoveryCode)).error,
          ).toBeNull()
        },
        vault,
      )
    } finally {
      await Promise.all([source.dispose(), peer.dispose()])
    }
  }

  it.skipIf(!permissionsApply).each([
    ['commands-roles', USER_COMMANDS_DIR, 'ship.md', 'command:ship', 'file'],
    ['commands-roles', USER_ROLES_DIR, 'ship.md', 'role:ship', 'directory'],
    ['workflows', 'workflows', 'ship.yaml', 'ship', 'file'],
    ['workflows', 'workflows', 'ship.yaml', 'ship', 'directory'],
  ] as const)(
    'preserves %s under %s/%s (%s) when its %s cannot be read',
    async (domain, dir, filename, itemId, fault) => {
      await withDevices(async (source, peer, connect, vault) => {
        const sourceDir = path.join(source.userDataPath, dir)
        const sourceFile = path.join(sourceDir, filename)
        const peerFile = path.join(peer.userDataPath, dir, filename)
        const siblingDir = fault === 'file' ? dir : USER_COMMANDS_DIR
        const siblingFile = dir === 'workflows' && fault === 'file' ? 'other.yaml' : 'other.md'
        const sibling = path.join(source.userDataPath, siblingDir, siblingFile)
        const unreadable = fault === 'file' ? sourceFile : sourceDir
        const original = domain === 'workflows' ? 'name: Ship\n' : '# Ship\n'
        const revised = domain === 'workflows' ? 'name: Revised\n' : '# Revised\n'
        const liveRecord = () => vault.get(domain, encodeSyncItemId(itemId))

        await mkdir(path.dirname(sibling), { recursive: true })
        await mkdir(sourceDir, { recursive: true })
        await writeFile(sourceFile, original)
        await writeFile(sibling, original)
        await connect()
        expect(await readFile(peerFile, 'utf8')).toBe(original)

        await chmod(unreadable, 0o000)
        try {
          await expect(readFile(sourceFile, 'utf8')).rejects.toMatchObject({ code: 'EACCES' })
          await writeFile(sibling, revised)
          expect((await source.service.syncNow()).error).toBeNull()
          expect((await peer.service.syncNow()).error).toBeNull()
          expect({
            deleted: (await liveRecord())?.deleted,
            content: await readFile(peerFile, 'utf8').catch(
              (error: NodeJS.ErrnoException) => error.code,
            ),
          }).toEqual({ deleted: false, content: original })
          expect(
            await readFile(path.join(peer.userDataPath, siblingDir, siblingFile), 'utf8'),
          ).toBe(revised)
        } finally {
          await chmod(unreadable, fault === 'file' ? 0o600 : 0o700)
        }

        await writeFile(sourceFile, revised)
        expect((await source.service.syncNow()).error).toBeNull()
        expect((await peer.service.syncNow()).error).toBeNull()
        expect(await readFile(peerFile, 'utf8')).toBe(revised)

        await rm(unreadable, { recursive: fault === 'directory' })
        expect((await source.service.syncNow()).error).toBeNull()
        expect((await peer.service.syncNow()).error).toBeNull()
        expect(await liveRecord()).toMatchObject({ deleted: true })
        await expect(readFile(peerFile, 'utf8')).rejects.toMatchObject({ code: 'ENOENT' })
      })
    },
  )

  it.each([
    ['commands-roles', USER_COMMANDS_DIR, 'command:', '.md'],
    ['commands-roles', USER_ROLES_DIR, 'role:', '.md'],
    ['workflows', 'workflows', '', '.yaml'],
  ] as const)(
    'round-trips and deletes dot-prefixed files in %s/%s',
    async (domain, dir, prefix, ext) => {
      await withDevices(async (source, peer, connect, vault) => {
        const sourceDir = path.join(source.userDataPath, dir)
        const peerDir = path.join(peer.userDataPath, dir)
        const hidden = `.ship${ext}`
        const visible = `ship${ext}`
        const hiddenContent = 'name: Hidden\n'
        const visibleContent = 'name: Visible\n'
        await mkdir(sourceDir, { recursive: true })
        await writeFile(path.join(sourceDir, hidden), hiddenContent)
        await writeFile(path.join(sourceDir, visible), visibleContent)
        await connect()
        expect(await readFile(path.join(peerDir, hidden), 'utf8').catch(() => null)).toBe(
          hiddenContent,
        )
        expect(await readFile(path.join(peerDir, visible), 'utf8')).toBe(visibleContent)

        await rm(path.join(sourceDir, hidden))
        expect((await source.service.syncNow()).error).toBeNull()
        expect((await peer.service.syncNow()).error).toBeNull()
        expect((await peer.service.syncNow()).error).toBeNull()
        await expect(readFile(path.join(peerDir, hidden), 'utf8')).rejects.toMatchObject({
          code: 'ENOENT',
        })
        expect(await readFile(path.join(peerDir, visible), 'utf8')).toBe(visibleContent)
        expect(await vault.get(domain, encodeSyncItemId(`${prefix}.ship`))).toMatchObject({
          deleted: true,
        })
        expect(await vault.get(domain, encodeSyncItemId(`${prefix}ship`))).toMatchObject({
          deleted: false,
        })
      })
    },
  )

  it('applies a hidden command tombstone to a peer with both filenames', async () => {
    await withDevices(async (source, peer, connect, vault) => {
      const sourceDir = path.join(source.userDataPath, USER_COMMANDS_DIR)
      const peerDir = path.join(peer.userDataPath, USER_COMMANDS_DIR)
      const visible = path.join(peerDir, 'ship.md')
      const hidden = path.join(peerDir, '.ship.md')
      await mkdir(sourceDir, { recursive: true })
      await writeFile(path.join(sourceDir, '.ship.md'), '# Hidden\n')
      await connect()
      await writeFile(visible, '# Visible\n')
      await writeFile(hidden, '# Hidden\n')

      await rm(path.join(sourceDir, '.ship.md'))
      expect((await source.service.syncNow()).error).toBeNull()
      expect((await peer.service.syncNow()).error).toBeNull()
      expect((await peer.service.syncNow()).error).toBeNull()
      const contents = (file: string) =>
        readFile(file, 'utf8').catch((error: NodeJS.ErrnoException) => error.code)
      expect({
        hidden: await contents(hidden),
        visible: await contents(visible),
        deleted: (await vault.get('commands-roles', encodeSyncItemId('command:.ship')))?.deleted,
      }).toEqual({ hidden: 'ENOENT', visible: '# Visible\n', deleted: true })
    })
  })

  it.skipIf(!permissionsApply)(
    'retries a remote deletion after the local file can be read',
    async () => {
      await withDevices(async (source, peer, connect, vault) => {
        const dir = path.join(source.userDataPath, USER_COMMANDS_DIR)
        const file = path.join(dir, 'ship.md')
        await mkdir(dir, { recursive: true })
        await writeFile(file, '# Ship\n')
        await connect()

        await chmod(file, 0o000)
        try {
          await rm(path.join(peer.userDataPath, USER_COMMANDS_DIR, 'ship.md'))
          expect((await peer.service.syncNow()).error).toBeNull()
          expect(await vault.get('commands-roles', encodeSyncItemId('command:ship'))).toMatchObject(
            {
              deleted: true,
            },
          )
          expect((await source.service.syncNow()).error).toBeNull()
          await expect(readFile(file, 'utf8')).rejects.toMatchObject({ code: 'EACCES' })
        } finally {
          await chmod(file, 0o600).catch((error: NodeJS.ErrnoException) => {
            if (error.code !== 'ENOENT') throw error
          })
        }

        expect((await source.service.syncNow()).error).toBeNull()
        await expect(readFile(file, 'utf8')).rejects.toMatchObject({ code: 'ENOENT' })
      })
    },
  )

  it.skipIf(!permissionsApply).each(['notes.md', 'rules', '.'] as const)(
    'keeps the peer skill tree when %s cannot be read',
    async (unreadablePath) => {
      await withDevices(async (source, peer, connect, vault) => {
        const skill: MarketSkill = {
          id: 'local:aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',
          name: 'ship',
          description: 'Ship a release',
          source: 'local',
          origin: '',
          version: null,
          agents: 'all',
          on: true,
          projects: { mode: 'only', paths: [path.join(root, 'private-project')] },
        }
        const sourceDir = source.marketSkills.managedSkillDir(skill)
        const peerDir = peer.marketSkills.managedSkillDir(skill)
        skill.origin = sourceDir
        const original = '---\nname: ship\ndescription: Ship a release\n---\n\nOriginal.\n'
        const revised = original.replace('Original.', 'Revised.')
        await mkdir(path.join(sourceDir, 'rules'), { recursive: true })
        await writeFile(path.join(sourceDir, 'SKILL.md'), original)
        await writeFile(path.join(sourceDir, 'notes.md'), 'keep me')
        await writeFile(path.join(sourceDir, 'rules', 'plan.md'), 'keep the plan')
        source.settings.update({ marketplace: { skills: [skill] } })
        await connect()
        expect(await readFile(path.join(peerDir, 'notes.md'), 'utf8')).toBe('keep me')
        const peerScope: MarketSkill['projects'] = {
          mode: 'except',
          paths: [path.join(root, 'peer-project')],
        }
        const peerSkill = () =>
          peer.settings.get().marketplace.skills.find(({ id }) => id === skill.id)
        expect(peerSkill()?.projects).toBeUndefined()
        peer.settings.update({
          marketplace: { skills: [{ ...peerSkill()!, projects: peerScope }] },
        })
        const getRecord = () => vault.get('skills', encodeSyncItemId(`custom:${skill.id}`))
        const baseline = await getRecord()
        expect(baseline).toMatchObject({ deleted: false })

        await writeFile(path.join(sourceDir, 'SKILL.md'), revised)
        const unreadable = path.join(sourceDir, unreadablePath)
        await chmod(unreadable, 0o000)
        try {
          const checkFile =
            unreadablePath === 'notes.md'
              ? unreadable
              : path.join(unreadable, unreadablePath === 'rules' ? 'plan.md' : 'SKILL.md')
          await expect(readFile(checkFile, 'utf8')).rejects.toMatchObject({ code: 'EACCES' })
          expect((await source.service.syncNow()).error).toBeNull()
          expect((await peer.service.syncNow()).error).toBeNull()
          const peerRead = (name: string) =>
            readFile(path.join(peerDir, name), 'utf8').catch(
              (error: NodeJS.ErrnoException) => error.code,
            )
          const current = await getRecord()
          expect({
            deleted: current?.deleted,
            revision: current?.revision,
            skill: await peerRead('SKILL.md'),
            notes: await peerRead('notes.md'),
            plan: await peerRead('rules/plan.md'),
          }).toEqual({
            deleted: false,
            revision: baseline?.revision,
            skill: original,
            notes: 'keep me',
            plan: 'keep the plan',
          })
        } finally {
          await chmod(unreadable, unreadablePath === 'notes.md' ? 0o600 : 0o700)
        }

        await rm(path.join(sourceDir, 'notes.md'))
        expect((await source.service.syncNow()).error).toBeNull()
        expect((await peer.service.syncNow()).error).toBeNull()
        expect(await readFile(path.join(peerDir, 'SKILL.md'), 'utf8')).toBe(revised)
        await expect(readFile(path.join(peerDir, 'notes.md'), 'utf8')).rejects.toMatchObject({
          code: 'ENOENT',
        })
        expect(await readFile(path.join(peerDir, 'rules', 'plan.md'), 'utf8')).toBe('keep the plan')
        expect(source.settings.get().marketplace.skills[0]?.projects).toEqual(skill.projects)
        expect(peerSkill()?.projects).toEqual(peerScope)

        await rm(sourceDir, { recursive: true })
        expect((await source.service.syncNow()).error).toBeNull()
        expect((await peer.service.syncNow()).error).toBeNull()
        expect(await getRecord()).toMatchObject({ deleted: true })
        await expect(readFile(path.join(peerDir, 'SKILL.md'), 'utf8')).rejects.toMatchObject({
          code: 'ENOENT',
        })
      })
    },
  )
})

describe('DesktopLocalSyncAdapter + ConfigSyncService 全部 11 域端到端测试', () => {
  it('5 个新同步域完整闭环（导出->E2EE加密->跨机解密->落盘）并坚守全部安全红线', async () => {
    const vault = new FakeSyncVaultServer()
    const packages = makeStandardPackages()
    const devA = await createDesktopDevice({
      deviceId: 'device-a',
      deviceName: 'Alice Mac',
      vault,
      marketPackages: packages,
      projects: [{ path: '/Users/alice/Kettu', name: 'Tutti', missing: false, lastOpenedAt: 1000 }],
    })
    const devB = await createDesktopDevice({
      deviceId: 'device-b',
      deviceName: 'Bob Mac',
      vault,
      marketPackages: packages,
      projects: [
        { path: '/Users/bob/work/Kettu', name: 'Tutti', missing: false, lastOpenedAt: 2000 },
      ],
    })

    try {
      // A 机开启全部 4 个可选扩展域
      await devA.service.setDomainEnabled('botPersonas', true)
      await devA.service.setDomainEnabled('routines', true)
      await devA.service.setDomainEnabled('sshBookmarks', true)
      await devA.service.setDomainEnabled('modelProviders', true)

      // 1) A 机安装 1 个非开发插件（含本机密钥）+ 1 个本地开发插件（绝不导出）
      const plainPlan = await devA.plugins.inspect({ kind: 'kettu', id: 'pkg-plain' })
      const plainInstalled = await devA.plugins.install(plainPlan.token)
      await devA.plugins.setSetting(plainInstalled.id, 'mode', 'strict')
      devA.pluginSecrets[plainInstalled.id] = { apiToken: 'sk-alice-plugin-secret-111111' }

      const devPluginDir = path.join(devA.userDataPath, 'local-dev-plugin')
      await mkdir(path.join(devPluginDir, 'skills', 'dev-only'), { recursive: true })
      await writeFile(
        path.join(devPluginDir, 'plugin.json'),
        JSON.stringify({
          $schema: SCHEMA,
          name: 'dev-local-only',
          version: '0.0.1',
          extensions: { 'sh.kettu': { format: 1 } },
        }),
      )
      await writeFile(
        path.join(devPluginDir, 'skills', 'dev-only', 'SKILL.md'),
        '---\nname: dev-only\ndescription: Dev only.\n---\nDev.\n',
      )
      const devPlan = await devA.plugins.inspect({ kind: 'local', path: devPluginDir })
      await devA.plugins.install(devPlan.token)

      // 2) A 机创建自建纯文本 Skill（混入软链与 .wasm 二进制文件验证跳过）
      const customSkillId = 'local:aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa'
      const skillDirA = path.join(
        devA.userDataPath,
        'marketplace',
        'skills',
        skillFolder(customSkillId),
        'my-custom-guide',
      )
      await mkdir(path.join(skillDirA, 'rules'), { recursive: true })
      await writeFile(
        path.join(skillDirA, 'SKILL.md'),
        '---\nname: my-custom-guide\ndescription: Team coding guide.\n---\nFollow rules.\n',
      )
      await writeFile(path.join(skillDirA, 'rules', 'ts.md'), 'Prefer strict TypeScript.\n')
      await writeFile(path.join(skillDirA, 'bad.wasm'), Buffer.from([0x00, 0x61, 0x73, 0x6d]))
      const outside = path.join(devA.userDataPath, 'outside-secret.txt')
      await writeFile(outside, 'DO_NOT_SYNC_OUTSIDE')
      await symlink(outside, path.join(skillDirA, 'link.md'))
      devA.settings.update({
        marketplace: {
          skills: [
            ...devA.settings.get().marketplace.skills,
            {
              id: customSkillId,
              name: 'my-custom-guide',
              description: 'Team coding guide.',
              source: 'local',
              origin: skillDirA,
              version: null,
              agents: ['claude-code'],
              on: true,
            },
          ],
        },
      })

      // 3) A 机创建带渠道绑定与主机归属的 Bot
      const botA = await devA.bots.create({
        name: '架构师 Bot',
        handle: 'architect',
        agentId: 'claude-code',
        description: '负责方案评审',
        roleMarkdown: '# 架构师\n严审边界与性能。',
      })
      await devA.bots.update(botA.id, {
        channels: {
          'plugin:kettu-telegram:telegram': {
            enabled: true,
            maxLevel: 'write',
            scope: ['alice-private-group'],
          },
        },
        grants: [
          {
            kind: 'project',
            hostId: 'alice-host-secret-id',
            hostName: 'Alice Mac',
            path: '/Users/alice/Kettu',
            level: 'write',
          },
        ],
      })

      // 4) A 机创建已开启（enabled: true）的 Routine
      const routineA = await devA.routines.create({
        name: '每晚巡检',
        prompt: '运行测试并汇报',
        agentId: 'claude-code',
        projectPath: '/Users/alice/Kettu',
        options: [],
        trigger: {
          kind: 'schedule',
          schedule: { kind: 'weekly', days: [1, 2, 3, 4, 5], time: '22:00' },
        },
        scope: { level: 'read', web: false },
        timeLimitMinutes: 60,
        keptRunSessions: 100,
      })

      // 5) A 机创建带真实 API Key 和敏感 Header 的模型服务商
      const providerA = await devA.providers.create({
        name: 'Team Relay',
        icon: 'openai',
        endpoints: { chat: 'https://relay.example.com/v1?api_key=sk-url-leak-9999999999999999' },
        authKind: 'bearer',
        headers: {
          'X-Team': 'core',
          Authorization: 'Bearer sk-alice-header-secret-9999999999999999',
        },
        apiKey: 'sk-alice-provider-key-8888888888888888',
        models: [
          { id: 'gpt-5', contextWindow: 200000, price: null, enabled: true, source: 'custom' },
        ],
      })

      // A 机初始化 E2EE 密钥并推送
      const { recovery } = await devA.service.enableFresh()

      // 验证云端存储对象绝不包含本地开发插件或任何明文凭据
      expect([...vault.store.keys()].some((k) => k.includes('dev-local-only'))).toBe(false)
      const cipherDump = vault.allCiphertextUtf8()
      expect(cipherDump).not.toContain('sk-alice-plugin-secret')
      expect(cipherDump).not.toContain('sk-alice-provider-key')
      expect(cipherDump).not.toContain('sk-alice-header-secret')
      expect(cipherDump).not.toContain('alice-host-secret-id')
      expect(cipherDump).not.toContain('DO_NOT_SYNC_OUTSIDE')

      // B 机开启全部 4 个可选扩展开关并通过恢复码拉取解密还原
      await devB.service.setDomainEnabled('botPersonas', true)
      await devB.service.setDomainEnabled('routines', true)
      await devB.service.setDomainEnabled('sshBookmarks', true)
      await devB.service.setDomainEnabled('modelProviders', true)
      await devB.service.restoreWithRecoveryCode(recovery.recoveryCode)

      // 校验 B 机 5 域全部生效且坚守红线
      const pluginsB = await devB.plugins.listForSync()
      const plainB = pluginsB.find((p) => p.source.kind === 'kettu' && p.source.id === 'pkg-plain')
      expect(plainB).toBeDefined()
      expect(plainB?.values?.mode).toBe('strict')
      expect(plainB?.values?.apiToken).toBeUndefined()
      expect(pluginsB.some((p) => p.contents.name === 'dev-local-only')).toBe(false)

      const customSkillEntryB = devB.settings
        .get()
        .marketplace.skills.find((s) => s.id === customSkillId)
      expect(customSkillEntryB?.source).toBe('local')
      expect(customSkillEntryB?.origin.startsWith(devB.userDataPath)).toBe(true)
      expect(await readFile(path.join(customSkillEntryB!.origin, 'rules', 'ts.md'), 'utf8')).toBe(
        'Prefer strict TypeScript.\n',
      )
      expect(existsSync(path.join(customSkillEntryB!.origin, 'bad.wasm'))).toBe(false)
      expect(existsSync(path.join(customSkillEntryB!.origin, 'link.md'))).toBe(false)

      const botB = await getBotOrNull(devB.bots, botA.id)
      expect(botB?.name).toBe('架构师 Bot')
      expect(botB?.roleMarkdown).toBe('# 架构师\n严审边界与性能。')
      expect(botB?.channels ?? {}).toEqual({})
      expect(botB?.grants).toEqual([])

      const routineB = (await devB.routines.listRawForSync()).find((r) => r.id === routineA.id)
      expect(routineB?.name).toBe('每晚巡检')
      expect(routineB?.enabled).toBe(false)
      expect(routineB?.projectPath).toBe('/Users/bob/work/Kettu')

      const providerB = devB.providers.get(providerA.id)
      expect(providerB?.name).toBe('Team Relay')
      expect(providerB?.endpoints.chat).toBe('https://relay.example.com/v1')
      expect(providerB?.headers).toEqual({ 'X-Team': 'core' })
      expect(providerB?.key.set).toBe(false)

      // 阶段二：B 机填入本机密钥、渠道绑定与 API Key，A 机随后修改配置再次同步，验证绝不覆盖 B 机凭据/渠道/暂停态
      devB.pluginSecrets[plainB!.id] = { apiToken: 'sk-bob-local-plugin-secret' }
      await devB.bots.update(botA.id, {
        channels: {
          'plugin:kettu-slack:slack': {
            enabled: true,
            maxLevel: 'read',
            scope: ['bob-slack-channel'],
          },
        },
        grants: [
          {
            kind: 'computer',
            hostId: 'bob-host-id',
            hostName: 'Bob Mac',
            level: 'write',
          },
        ],
      })
      await devB.providers.setKey(providerA.id, 'sk-bob-local-provider-key-777777')
      await devB.providers.update(providerA.id, {
        headers: {
          'X-Team': 'core',
          Authorization: 'Bearer sk-bob-local-header-777777',
        },
      })

      await devA.plugins.setSetting(plainInstalled.id, 'mode', 'balanced')
      await devA.bots.update(botA.id, { description: '第二版评审规范', roleMarkdown: '# V2' })
      await devA.routines.update(routineA.id, { prompt: '第二版巡检提示词' })
      await devA.providers.update(providerA.id, { name: 'Team Relay V2' })

      await devA.service.syncNow()
      await devB.service.syncNow()

      expect(
        (await devB.plugins.listForSync()).find((p) => p.id === plainB!.id)?.values?.mode,
      ).toBe('balanced')
      expect(devB.pluginSecrets[plainB!.id]?.apiToken).toBe('sk-bob-local-plugin-secret')

      const botBAfter = await getBotOrNull(devB.bots, botA.id)
      expect(botBAfter?.description).toBe('第二版评审规范')
      expect(botBAfter?.roleMarkdown).toBe('# V2')
      expect(botBAfter?.channels?.['plugin:kettu-slack:slack']?.scope).toEqual([
        'bob-slack-channel',
      ])
      expect(botBAfter?.grants[0]?.kind === 'computer' && botBAfter.grants[0].hostId).toBe(
        'bob-host-id',
      )

      const routineBAfter = (await devB.routines.listRawForSync()).find((r) => r.id === routineA.id)
      expect(routineBAfter?.prompt).toBe('第二版巡检提示词')
      expect(routineBAfter?.enabled).toBe(false)

      const providerBAfter = devB.providers.get(providerA.id)
      expect(providerBAfter?.name).toBe('Team Relay V2')
      expect(providerBAfter?.key.set).toBe(true)
      expect(devB.providerKeys[providerA.id]).toBe('sk-bob-local-provider-key-777777')
      expect(providerBAfter?.headers.Authorization).toBe('Bearer sk-bob-local-header-777777')
    } finally {
      await devA.dispose()
      await devB.dispose()
    }
  })

  it('S6 门禁：带脚本与含原生二进制新插件未批准绝不安装，调用 resolveGateItems 批准后真正下载安装', async () => {
    const vault = new FakeSyncVaultServer()
    const packages = makeStandardPackages()
    const devA = await createDesktopDevice({
      deviceId: 'gate-a',
      deviceName: 'Mac A',
      vault,
      marketPackages: packages,
    })
    const devB = await createDesktopDevice({
      deviceId: 'gate-b',
      deviceName: 'Mac B',
      vault,
      marketPackages: packages,
    })

    try {
      const scriptPlan = await devA.plugins.inspect({ kind: 'kettu', id: 'pkg-script' })
      const scriptInstalled = await devA.plugins.install(scriptPlan.token)
      await devA.plugins.setSetting(scriptInstalled.id, 'tag', 'release-v2')

      const nativePlan = await devA.plugins.inspect({ kind: 'kettu', id: 'pkg-native' })
      await devA.plugins.install(nativePlan.token)

      const { recovery } = await devA.service.enableFresh()

      // B 机开启可选 S6 门禁后拉取，两款可执行插件全部被拦截，绝未安装
      await devB.service.setRequireExecutableGate(true)
      const stateBeforeApprove = await devB.service.restoreWithRecoveryCode(recovery.recoveryCode)
      expect(stateBeforeApprove.pendingApprovals).toHaveLength(2)
      expect(stateBeforeApprove.pendingApprovals.map((p) => p.itemId).sort()).toEqual([
        'kettu:pkg-native',
        'kettu:pkg-script',
      ])
      expect(await devB.plugins.listForSync()).toEqual([])

      // 仅批准 script 插件 -> 只有 script 插件下载安装并恢复非密钥设置，native 仍待审批未安装
      const scriptApproval = stateBeforeApprove.pendingApprovals.find(
        (p) => p.itemId === 'kettu:pkg-script',
      )!
      const nativeApproval = stateBeforeApprove.pendingApprovals.find(
        (p) => p.itemId === 'kettu:pkg-native',
      )!
      const stateMid = await devB.service.resolveGateItems({
        approveIds: [scriptApproval.id],
        rejectIds: [],
      })
      expect(stateMid.pendingApprovals.map((p) => p.itemId)).toEqual(['kettu:pkg-native'])
      const afterScript = await devB.plugins.listForSync()
      expect(afterScript).toHaveLength(1)
      expect(afterScript[0]?.contents.name).toBe('script-runner')
      expect(afterScript[0]?.values?.tag).toBe('release-v2')

      // 批准 native 插件 -> 真正下载安装
      const stateAfter = await devB.service.resolveGateItems({
        approveIds: [nativeApproval.id],
        rejectIds: [],
      })
      expect(stateAfter.pendingApprovals).toEqual([])
      const afterBoth = await devB.plugins.listForSync()
      expect(afterBoth.map((p) => p.contents.name).sort()).toEqual(['native-mcp', 'script-runner'])
    } finally {
      await devA.dispose()
      await devB.dispose()
    }
  })

  it('4 个可选扩展开关严格隔离：关闭时绝不导出、不应用、不误删云端，重新开启后拉回历史数据', async () => {
    const vault = new FakeSyncVaultServer()
    const packages = makeStandardPackages()
    const devA = await createDesktopDevice({
      deviceId: 'opt-a',
      deviceName: 'Mac A',
      vault,
      marketPackages: packages,
    })
    const devB = await createDesktopDevice({
      deviceId: 'opt-b',
      deviceName: 'Mac B',
      vault,
      marketPackages: packages,
    })

    try {
      // 关闭 hosts-network 核心域，纯隔离验证 optional 域下 4 个可选扩展开关
      await devA.service.setDomainEnabled('hosts-network', false)
      await devA.service.setDomainEnabled('botPersonas', true)
      await devA.service.setDomainEnabled('routines', true)
      await devA.service.setDomainEnabled('sshBookmarks', true)
      await devA.service.setDomainEnabled('modelProviders', true)

      const botA = await devA.bots.create({
        name: '云端 Bot',
        handle: 'cloud-bot',
        agentId: 'claude-code',
        roleMarkdown: '# Cloud',
      })
      const routineA = await devA.routines.create({
        name: '云端 Routine',
        prompt: 'Check',
        agentId: 'claude-code',
        projectPath: null,
        options: [],
        trigger: { kind: 'schedule', schedule: { kind: 'every', minutes: 60, from: 1000 } },
        scope: { level: 'read', web: false },
        timeLimitMinutes: 60,
        keptRunSessions: 100,
      })
      const sshA = await devA.sshVault.upsertServer({
        alias: 'prod-box',
        host: '10.0.0.10',
        port: 22,
        username: 'ops',
        groups: ['prod'],
        tier: 'standard',
        note: 'Core server',
      })
      const providerA = await devA.providers.create({
        name: 'Cloud Provider',
        icon: 'openai',
        endpoints: { chat: 'https://api.example.com/v1' },
        authKind: 'bearer',
        models: [],
      })

      const { recovery } = await devA.service.enableFresh()

      // B 机关闭 hosts-network 与全部 4 个可选扩展开关，并创建本机独有数据
      await devB.service.setDomainEnabled('hosts-network', false)
      await devB.service.setDomainEnabled('botPersonas', false)
      await devB.service.setDomainEnabled('routines', false)
      await devB.service.setDomainEnabled('sshBookmarks', false)
      await devB.service.setDomainEnabled('modelProviders', false)

      const localBotB = await devB.bots.create({
        name: 'B 机本地私密 Bot',
        handle: 'local-only-bot',
        agentId: 'claude-code',
        roleMarkdown: '# Private',
      })

      await devB.service.restoreWithRecoveryCode(recovery.recoveryCode)

      // B 机绝未应用云端的 4 项可选数据，也绝未导出本机私密 Bot 或误删云端任何对象
      expect(await getBotOrNull(devB.bots, botA.id)).toBeNull()
      expect((await devB.routines.listRawForSync()).some((r) => r.id === routineA.id)).toBe(false)
      expect(devB.sshVault.snapshot().servers.some((s) => s.id === sshA.id)).toBe(false)
      expect(devB.providers.get(providerA.id)).toBeNull()
      expect(vault.store.has(`optional\0${encodeSyncItemId(`bot-persona:${localBotB.id}`)}`)).toBe(
        false,
      )
      expect(
        vault.store.get(`optional\0${encodeSyncItemId(`bot-persona:${botA.id}`)}`)?.deleted,
      ).toBe(false)
      expect(
        vault.store.get(`optional\0${encodeSyncItemId(`model-provider:${providerA.id}`)}`)?.deleted,
      ).toBe(false)

      // 稍后 B 机仅开启 modelProviders 与 sshBookmarks -> 立即从游标 0 拉回这两项，其余两项保持隔离
      await devB.service.setDomainEnabled('modelProviders', true)
      await devB.service.setDomainEnabled('sshBookmarks', true)
      await devB.service.syncNow()

      expect(devB.providers.get(providerA.id)?.name).toBe('Cloud Provider')
      expect(devB.sshVault.snapshot().servers.some((s) => s.id === sshA.id)).toBe(true)
      expect(await getBotOrNull(devB.bots, botA.id)).toBeNull()
      expect((await devB.routines.listRawForSync()).some((r) => r.id === routineA.id)).toBe(false)
    } finally {
      await devA.dispose()
      await devB.dispose()
    }
  })

  it('删除同步与 11 域快照回滚：正确删除同步新增项，坚守密钥/渠道/暂停态/未启用扩展域安全红线', async () => {
    const vault = new FakeSyncVaultServer()
    const packages = makeStandardPackages()
    const devA = await createDesktopDevice({
      deviceId: 'rb-a',
      deviceName: 'Mac A',
      vault,
      marketPackages: packages,
    })
    const devB = await createDesktopDevice({
      deviceId: 'rb-b',
      deviceName: 'Mac B',
      vault,
      marketPackages: packages,
    })

    try {
      // 两台设备开启 botPersonas、routines、modelProviders，但故意关闭 hosts-network 与 sshBookmarks
      for (const dev of [devA, devB]) {
        await dev.service.setDomainEnabled('hosts-network', false)
        await dev.service.setDomainEnabled('botPersonas', true)
        await dev.service.setDomainEnabled('routines', true)
        await dev.service.setDomainEnabled('modelProviders', true)
        await dev.service.setDomainEnabled('sshBookmarks', false)
      }

      // 初始基线：A 机装插件、Bot、Routine、Provider
      const plainPlan = await devA.plugins.inspect({ kind: 'kettu', id: 'pkg-plain' })
      const plainA = await devA.plugins.install(plainPlan.token)
      await devA.plugins.setSetting(plainA.id, 'mode', 'v1')
      const botA = await devA.bots.create({
        name: 'Bot V1',
        handle: 'rb-bot',
        agentId: 'claude-code',
        roleMarkdown: '# V1',
      })
      const routineA = await devA.routines.create({
        name: 'Routine V1',
        prompt: 'Prompt V1',
        agentId: 'claude-code',
        projectPath: null,
        options: [],
        trigger: { kind: 'schedule', schedule: { kind: 'every', minutes: 60, from: 1000 } },
        scope: { level: 'read', web: false },
        timeLimitMinutes: 60,
        keptRunSessions: 100,
      })
      const provA = await devA.providers.create({
        name: 'Prov V1',
        icon: 'openai',
        endpoints: { chat: 'https://v1.example.com/v1' },
        authKind: 'bearer',
        models: [],
      })

      const { recovery } = await devA.service.enableFresh()
      await devB.service.restoreWithRecoveryCode(recovery.recoveryCode)

      // B 机写入本机密钥、渠道绑定、API Key 与一条未启用同步的本地 SSH 书签
      const plainB = (await devB.plugins.listForSync()).find(
        (p) => p.source.kind === 'kettu' && p.source.id === 'pkg-plain',
      )!
      devB.pluginSecrets[plainB.id] = { apiToken: 'sk-bob-keep-on-rollback' }
      await devB.bots.update(botA.id, {
        channels: {
          'plugin:kettu-telegram:telegram': {
            enabled: true,
            maxLevel: 'read',
            scope: ['keep-on-rollback'],
          },
        },
      })
      await devB.providers.setKey(provA.id, 'sk-bob-provider-keep-on-rollback')
      const localSshB = await devB.sshVault.upsertServer({
        alias: 'local-only-ssh',
        host: '192.168.1.9',
        port: 22,
        username: 'bob',
        groups: [],
        tier: 'standard',
        note: 'Do not touch on rollback',
      })

      // A 机做出修改 + 新增一条 Bot、Routine、Provider 与自建 Skill
      await devA.plugins.setSetting(plainA.id, 'mode', 'v2')
      await devA.bots.update(botA.id, { name: 'Bot V2', roleMarkdown: '# V2' })
      const addedBotA = await devA.bots.create({
        name: 'Added Bot',
        handle: 'added-bot',
        agentId: 'claude-code',
        roleMarkdown: '# Added',
      })
      const addedRoutineA = await devA.routines.create({
        name: 'Added Routine',
        prompt: 'Added',
        agentId: 'claude-code',
        projectPath: null,
        options: [],
        trigger: { kind: 'schedule', schedule: { kind: 'every', minutes: 120, from: 2000 } },
        scope: { level: 'read', web: false },
        timeLimitMinutes: 60,
        keptRunSessions: 100,
      })
      const addedProvA = await devA.providers.create({
        name: 'Added Prov',
        icon: 'deepseek',
        endpoints: { chat: 'https://added.example.com/v1' },
        authKind: 'bearer',
        models: [],
      })
      await devA.providers.update(provA.id, { name: 'Prov V2' })

      const addedSkillId = 'local:bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb'
      const addedSkillDir = path.join(
        devA.userDataPath,
        'marketplace',
        'skills',
        skillFolder(addedSkillId),
        'added-skill',
      )
      await mkdir(addedSkillDir, { recursive: true })
      await writeFile(
        path.join(addedSkillDir, 'SKILL.md'),
        '---\nname: added-skill\ndescription: Added skill.\n---\nHi.\n',
      )
      devA.settings.update({
        marketplace: {
          skills: [
            ...devA.settings.get().marketplace.skills,
            {
              id: addedSkillId,
              name: 'added-skill',
              description: 'Added skill.',
              source: 'local',
              origin: addedSkillDir,
              version: null,
              agents: 'all',
              on: true,
            },
          ],
        },
      })

      await devA.service.syncNow()
      const stateAfterPull = await devB.service.syncNow()

      expect((await getBotOrNull(devB.bots, botA.id))?.name).toBe('Bot V2')
      expect((await getBotOrNull(devB.bots, addedBotA.id))?.name).toBe('Added Bot')
      expect(devB.providers.get(addedProvA.id)?.name).toBe('Added Prov')
      expect(devB.settings.get().marketplace.skills.some((s) => s.id === addedSkillId)).toBe(true)
      expect(stateAfterPull.snapshots.length).toBeGreaterThan(0)

      // 一键回滚到本轮同步前快照
      const latestSnap = stateAfterPull.snapshots[0]!
      await devB.service.restoreSnapshot(latestSnap.id)

      // 验证回滚：V2 还原回 V1，新增的 Bot / Routine / Provider / Custom Skill 全部被删掉
      expect((await devB.plugins.listForSync()).find((p) => p.id === plainB.id)?.values?.mode).toBe(
        'v1',
      )
      expect((await getBotOrNull(devB.bots, botA.id))?.name).toBe('Bot V1')
      expect((await getBotOrNull(devB.bots, botA.id))?.roleMarkdown).toBe('# V1')
      expect(await getBotOrNull(devB.bots, addedBotA.id)).toBeNull()
      expect((await devB.routines.listRawForSync()).some((r) => r.id === addedRoutineA.id)).toBe(
        false,
      )
      expect(devB.providers.get(provA.id)?.name).toBe('Prov V1')
      expect(devB.providers.get(addedProvA.id)).toBeNull()
      expect(devB.settings.get().marketplace.skills.some((s) => s.id === addedSkillId)).toBe(false)

      // 验证回滚安全红线：密钥、渠道、Routine 暂停态、未启用的 SSH 书签完好无损
      expect(devB.pluginSecrets[plainB.id]?.apiToken).toBe('sk-bob-keep-on-rollback')
      expect(
        (await getBotOrNull(devB.bots, botA.id))?.channels?.['plugin:kettu-telegram:telegram']
          ?.scope,
      ).toEqual(['keep-on-rollback'])
      expect(
        (await devB.routines.listRawForSync()).find((r) => r.id === routineA.id)?.enabled,
      ).toBe(false)
      expect(devB.providerKeys[provA.id]).toBe('sk-bob-provider-keep-on-rollback')
      expect(devB.providers.get(provA.id)?.key.set).toBe(true)
      expect(devB.sshVault.snapshot().servers.some((s) => s.id === localSshB.id)).toBe(true)

      // 先让 B 机的回滚结果推送到云端并被 A 机同步收敛，再验证无冲突的跨机删除同步
      await devB.service.syncNow()
      await devA.service.syncNow()

      // 删除同步测试：A 机新增一条 HTTP MCP 后双端对齐，再由 A 机删除 botA、routineA、provA、plainA、MCP 后同步
      const delMcpId = 'manual:cccccccc-cccc-4ccc-8ccc-cccccccccccc'
      devA.settings.update({
        marketplace: {
          mcp: [
            ...devA.settings.get().marketplace.mcp,
            {
              id: delMcpId,
              name: 'sync-http-del',
              title: 'Sync HTTP Del',
              source: 'manual',
              version: null,
              spec: {
                type: 'http',
                transport: 'streamable-http',
                url: 'https://mcp.example.com/v1',
                headers: [],
              },
              agents: 'all',
              on: true,
            },
          ],
        },
      })
      await devA.service.syncNow()
      await devB.service.syncNow()
      expect(devB.settings.get().marketplace.mcp.some((m) => m.id === delMcpId)).toBe(true)

      await devA.bots.delete(botA.id, true)
      await devA.routines.delete(routineA.id)
      await devA.providers.remove(provA.id)
      await devA.plugins.uninstall(plainA.id)
      devA.settings.update({
        marketplace: {
          mcp: devA.settings.get().marketplace.mcp.filter((m) => m.id !== delMcpId),
        },
      })
      await devA.service.syncNow()
      await devB.service.syncNow()

      expect(await getBotOrNull(devB.bots, botA.id)).toBeNull()
      expect((await devB.routines.listRawForSync()).some((r) => r.id === routineA.id)).toBe(false)
      expect(devB.providers.get(provA.id)).toBeNull()
      expect(
        (await devB.plugins.listForSync()).some(
          (p) => p.source.kind === 'kettu' && p.source.id === 'pkg-plain',
        ),
      ).toBe(false)
      expect(devB.settings.get().marketplace.mcp.some((m) => m.id === delMcpId)).toBe(false)
    } finally {
      await devA.dispose()
      await devB.dispose()
    }
  })

  it('agent-host 未就绪时优雅降级：主进程域照常同步、绝不误删云端 5 域，就绪后自动补拉生效', async () => {
    const vault = new FakeSyncVaultServer()
    const packages = makeStandardPackages()
    const devA = await createDesktopDevice({
      deviceId: 'deg-a',
      deviceName: 'Mac A',
      vault,
      marketPackages: packages,
    })
    const devB = await createDesktopDevice({
      deviceId: 'deg-b',
      deviceName: 'Mac B',
      vault,
      marketPackages: packages,
    })

    try {
      await devA.service.setDomainEnabled('botPersonas', true)
      await devA.service.setDomainEnabled('sshBookmarks', true)
      await devB.service.setDomainEnabled('botPersonas', true)
      await devB.service.setDomainEnabled('sshBookmarks', true)

      devA.settings.update({ general: { sendKey: 'mod-enter' } })
      const sshA = await devA.sshVault.upsertServer({
        alias: 'edge-1',
        host: '10.1.0.5',
        port: 22,
        username: 'ubuntu',
        groups: [],
        tier: 'standard',
        note: '',
      })
      const botA = await devA.bots.create({
        name: '待恢复 Bot',
        handle: 'wait-bot',
        agentId: 'claude-code',
        roleMarkdown: '# Wait',
      })

      const { recovery } = await devA.service.enableFresh()

      // B 机在 agent-host 未就绪状态下执行首次同步
      devB.setAgentHostOnline(false)
      await devB.service.restoreWithRecoveryCode(recovery.recoveryCode)

      // 主进程域（settings 与 sshBookmarks）正常同步生效；Bot 暂缓且云端未被误删
      expect(devB.settings.get().general.sendKey).toBe('mod-enter')
      expect(devB.sshVault.snapshot().servers.some((s) => s.id === sshA.id)).toBe(true)
      expect(await getBotOrNull(devB.bots, botA.id)).toBeNull()
      expect(
        vault.store.get(`optional\0${encodeSyncItemId(`bot-persona:${botA.id}`)}`)?.deleted,
      ).toBe(false)

      // 再执行一轮未就绪同步也绝不会误删云端 Bot
      await devB.service.syncNow()
      expect(
        vault.store.get(`optional\0${encodeSyncItemId(`bot-persona:${botA.id}`)}`)?.deleted,
      ).toBe(false)

      // agent-host 恢复就绪后再次同步 -> 之前延后的 Bot 立即补拉落盘
      devB.setAgentHostOnline(true)
      await devB.service.syncNow()
      expect((await getBotOrNull(devB.bots, botA.id))?.name).toBe('待恢复 Bot')
      expect((await getBotOrNull(devB.bots, botA.id))?.roleMarkdown).toBe('# Wait')
    } finally {
      await devA.dispose()
      await devB.dispose()
    }
  })

  it('含斜杠的 GitHub Skill（#4908）与含冒号的 MCP/Skill 经严格 itemId 校验云端完成双向推送、还原与删除同步', async () => {
    const vault = new FakeSyncVaultServer()
    const packages = makeStandardPackages()
    const devA = await createDesktopDevice({
      deviceId: 'gh-a',
      deviceName: 'Mac A',
      vault,
      marketPackages: packages,
    })
    const devB = await createDesktopDevice({
      deviceId: 'gh-b',
      deviceName: 'Mac B',
      vault,
      marketPackages: packages,
    })

    try {
      const ghSkillId = 'github:GaryLee271/agent-skills/skills/project-orchestration'
      const colonMcpId = 'manual:dddddddd-dddd-4ddd-8ddd-dddddddddddd'
      const slashMcpId = 'io.example/org-mcp-server'
      devA.settings.update({
        marketplace: {
          skills: [
            ...devA.settings.get().marketplace.skills,
            {
              id: ghSkillId,
              name: 'project-orchestration',
              description: 'GitHub skill with nested path',
              source: 'github',
              origin:
                'https://github.com/GaryLee271/agent-skills/tree/main/skills/project-orchestration',
              version: '1.0.0',
              agents: 'all',
              on: true,
            },
          ],
          mcp: [
            ...devA.settings.get().marketplace.mcp,
            {
              id: colonMcpId,
              name: 'manual-org-mcp',
              title: 'Manual Org MCP',
              source: 'manual',
              version: null,
              spec: {
                type: 'http',
                transport: 'streamable-http',
                url: 'https://mcp.example.com/org',
                headers: [],
              },
              agents: 'all',
              on: true,
            },
            {
              id: slashMcpId,
              name: 'registry-org-mcp',
              title: 'Registry Org MCP',
              source: 'registry',
              version: '1.0.0',
              spec: {
                type: 'http',
                transport: 'streamable-http',
                url: 'https://mcp.example.com/registry',
                headers: [],
              },
              agents: 'all',
              on: true,
            },
          ],
        },
      })

      const { state: stateA, recovery } = await devA.service.enableFresh()
      expect(stateA.error).toBeNull()
      expect(stateA.status).toBe('idle')

      // 云端全部键严格合法，且恢复到 B 机后还原为完整原始业务 ID
      for (const entry of vault.store.values()) {
        expect(isValidSyncItemId(entry.itemId)).toBe(true)
      }

      const stateB = await devB.service.restoreWithRecoveryCode(recovery.recoveryCode)
      expect(stateB.error).toBeNull()
      expect(devB.settings.get().marketplace.skills.some((s) => s.id === ghSkillId)).toBe(true)
      expect(devB.settings.get().marketplace.mcp.some((m) => m.id === colonMcpId)).toBe(true)
      expect(devB.settings.get().marketplace.mcp.some((m) => m.id === slashMcpId)).toBe(true)

      // A 机删除这三项并同步 -> B 机也同步删除
      devA.settings.update({
        marketplace: {
          skills: devA.settings.get().marketplace.skills.filter((s) => s.id !== ghSkillId),
          mcp: devA.settings
            .get()
            .marketplace.mcp.filter((m) => m.id !== colonMcpId && m.id !== slashMcpId),
        },
      })
      expect((await devA.service.syncNow()).error).toBeNull()
      expect((await devB.service.syncNow()).error).toBeNull()
      expect(devB.settings.get().marketplace.skills.some((s) => s.id === ghSkillId)).toBe(false)
      expect(devB.settings.get().marketplace.mcp.some((m) => m.id === colonMcpId)).toBe(false)
      expect(devB.settings.get().marketplace.mcp.some((m) => m.id === slashMcpId)).toBe(false)
    } finally {
      await devA.dispose()
      await devB.dispose()
    }
  })

  it('v0.1.61 新增 5 个同步域（memory / secrets / hosts-network / tasks-board / client-prefs）端到端推送、ownRelay 落盘、更新与墓碑删除（#4912）', async () => {
    const vault = new FakeSyncVaultServer()
    const packages = makeStandardPackages()
    const cnProjectA: Project = {
      path: '/Users/alice/workspace/我的项目 App',
      name: '我的项目 App',
      missing: false,
      lastOpenedAt: 1000,
      pinnedAt: 1700001000000,
    }
    const cnProjectB: Project = {
      path: '/Users/bob/code/我的项目 App',
      name: '我的项目 App',
      missing: false,
      lastOpenedAt: 2000,
    }
    const devA = await createDesktopDevice({
      deviceId: 'five-e2e-a',
      deviceName: 'Alice Mac',
      vault,
      marketPackages: packages,
      projects: [cnProjectA],
      enableNewDomains: true,
    })
    const devB = await createDesktopDevice({
      deviceId: 'five-e2e-b',
      deviceName: 'Bob Mac',
      vault,
      marketPackages: packages,
      projects: [cnProjectB],
      enableNewDomains: true,
    })

    try {
      // 1. memory（Global + 中文/空格 Project）
      const { entry: globalMem } = await devA.memory!.save(
        { layer: 'global' },
        null,
        {
          title: '沟通偏好',
          description: '先给结论',
          body: '回复尽量简明清晰。',
        },
        { agentId: null, sessionId: null },
      )
      const { entry: projMem } = await devA.memory!.save(
        { layer: 'project', project: cnProjectA.path },
        null,
        {
          title: '发布流程',
          description: '目标分支',
          body: '所有 PR 统一合入 dev 分支。',
        },
        { agentId: null, sessionId: null },
      )

      // 2. secrets（providerKeys + sshSecrets + ownRelayKey）
      devA.providerKeys.deepseek = 'sk-e2e-deepseek-key-111111111111'
      await devA.sshSecrets.set('cred-e2e-1', { password: 'ssh-password-e2e-v1' })
      devA.setOwnRelayKey('own-relay-secret-e2e-v1')

      // 3. hosts-network（SSH 书签 + ownRelay 地址与 relayRegions）
      const sshA = await devA.sshVault.upsertServer({
        alias: 'prod-cn',
        host: '10.20.0.8',
        port: 22,
        username: 'ops',
        groups: ['prod'],
        tier: 'standard',
        note: 'Core node',
      })
      devA.settings.useOwnRelay({ url: 'https://relay.example.com', pin: null })
      devA.settings.update({
        remote: {
          relayRegions: ['sg', 'jp'],
          ownRelayEnabled: false,
          allowLanForwards: true,
        },
        appearance: { theme: 'dark' },
        general: { language: 'zh-CN' },
      })

      // 4. tasks-board（cnProjectA 含 pinnedAt）+ 5. client-prefs（由 settings 自动派生）
      const { state: stateA, recovery } = await devA.service.enableFresh()
      expect(stateA.error).toBeNull()
      expect(stateA.status).toBe('idle')

      // 云端密文库必须包含全部 5 个新域且所有传输键均严格合规
      const pushedDomains = new Set<ConfigSyncDomain>()
      for (const entry of vault.store.values()) {
        expect(isValidSyncItemId(entry.itemId)).toBe(true)
        pushedDomains.add(entry.domain)
      }
      for (const domain of [
        'memory',
        'secrets',
        'hosts-network',
        'tasks-board',
        'client-prefs',
      ] as const) {
        expect(pushedDomains.has(domain), `expected "${domain}" in vault`).toBe(true)
      }

      // B 机冷启动恢复：零报错，且 ownRelay 通过 useOwnRelay 落盘并保持 ownRelayEnabled === false
      const stateB = await devB.service.restoreWithRecoveryCode(recovery.recoveryCode)
      expect(stateB.error).toBeNull()
      expect(stateB.status).toBe('idle')

      const globalMemsB = await devB.memory!.list({ layer: 'global' })
      expect(globalMemsB.find((m) => m.id === globalMem.id)?.body).toBe('回复尽量简明清晰。')
      const projMemsB = await devB.memory!.list({ layer: 'project', project: cnProjectB.path })
      expect(projMemsB.find((m) => m.id === projMem.id)?.body).toBe('所有 PR 统一合入 dev 分支。')

      expect(devB.providerKeys.deepseek).toBe('sk-e2e-deepseek-key-111111111111')
      expect(devB.sshSecrets.pushPayload().byId['cred-e2e-1']?.password).toBe('ssh-password-e2e-v1')
      expect(devB.getOwnRelayKey()).toBe('own-relay-secret-e2e-v1')

      expect(devB.sshVault.snapshot().servers.some((s) => s.id === sshA.id)).toBe(true)
      expect(devB.settings.get().remote.ownRelay).toEqual({
        url: 'https://relay.example.com',
        pin: null,
      })
      expect(devB.settings.get().remote.ownRelayEnabled).toBe(false)
      expect(devB.settings.get().remote.relayRegions).toEqual(['sg', 'jp'])
      expect(devB.settings.get().remote.allowLanForwards).toBe(true)
      expect(cnProjectB.pinnedAt).toBe(1700001000000)
      expect(devB.settings.get().appearance.theme).toBe('dark')
      expect(devB.settings.get().general.language).toBe('zh-CN')

      // 幂等再同步零报错
      expect((await devA.service.syncNow()).error).toBeNull()
      expect((await devB.service.syncNow()).error).toBeNull()

      // A 机删除 memory / secrets / hosts-network SSH 书签并同步 -> B 机收到墓碑并删除
      await devA.memory!.remove({ layer: 'global' }, globalMem.id, {
        agentId: null,
        sessionId: null,
      })
      await devA.memory!.remove({ layer: 'project', project: cnProjectA.path }, projMem.id, {
        agentId: null,
        sessionId: null,
      })
      delete devA.providerKeys.deepseek
      await devA.sshSecrets.delete('cred-e2e-1')
      devA.setOwnRelayKey(null)
      await devA.sshVault.deleteServers([sshA.id])

      expect((await devA.service.syncNow()).error).toBeNull()
      expect((await devB.service.syncNow()).error).toBeNull()

      expect(
        (await devB.memory!.list({ layer: 'global' })).some((m) => m.id === globalMem.id),
      ).toBe(false)
      expect(
        (await devB.memory!.list({ layer: 'project', project: cnProjectB.path })).some(
          (m) => m.id === projMem.id,
        ),
      ).toBe(false)
      expect(devB.providerKeys.deepseek).toBeUndefined()
      expect(devB.sshSecrets.pushPayload().byId['cred-e2e-1']).toBeUndefined()
      expect(devB.getOwnRelayKey()).toBeNull()
      expect(devB.sshVault.snapshot().servers.some((s) => s.id === sshA.id)).toBe(false)
    } finally {
      await devA.dispose()
      await devB.dispose()
    }
  })
})

describe('DesktopLocalSyncAdapter 回归修复验证 (#5173, #5175, #5176, #5177, #5178)', () => {
  const SAMPLE_THEME: Theme = {
    name: 'Paper Terracotta',
    author: 'Tutti Test',
    version: '1.0.0',
    light: {
      colors: {
        'bg-app': '#f7f3ed',
        'bg-sidebar': '#efe9e0',
        'text-primary': '#2c2520',
      },
    },
    dark: {
      colors: {
        'bg-app': '#1d1916',
        'bg-sidebar': '#161310',
        'text-primary': '#f2ebe3',
      },
    },
  }

  async function createRealThemeStore(userDataPath: string): Promise<ThemeStore> {
    const dir = path.join(userDataPath, 'themes')
    const sourcesFile = path.join(userDataPath, 'theme-sources.json')
    const pluginFile = path.join(userDataPath, 'plugin-themes.json')
    return new ThemeStore(
      await readThemeFolder(dir),
      await readThemeSources(sourcesFile),
      await readPluginThemes(pluginFile),
      BUILTIN_THEME_ID,
      {
        dir,
        sourcesFile,
        pluginFile,
        select: () => {},
        changed: () => {},
      },
    )
  }

  it('#5173: 主题落盘补全 kettuTheme: THEME_FORMAT，真实 ThemeStore 回环通过且解析失败不推删除墓碑', async () => {
    const vault = new FakeSyncVaultServer()
    const dirA = path.join(root, 'theme-dev-a')
    const dirB = path.join(root, 'theme-dev-b')
    await mkdir(path.join(dirA, 'themes'), { recursive: true })
    await mkdir(path.join(dirB, 'themes'), { recursive: true })

    await writeFile(
      path.join(dirA, 'themes', 'paper-terracotta.json'),
      `${JSON.stringify({ kettuTheme: THEME_FORMAT, ...SAMPLE_THEME }, null, 2)}\n`,
      'utf8',
    )

    const settingsA = await SettingsStore.load(dirA)
    const settingsB = await SettingsStore.load(dirB)
    const themesA = await createRealThemeStore(dirA)
    const themesB = await createRealThemeStore(dirB)

    expect(themesA.state().installed.map((t) => t.id)).toContain('paper-terracotta')

    const adapterA = new DesktopLocalSyncAdapter({
      userDataPath: dirA,
      settings: settingsA,
      themes: themesA,
    })
    const adapterB = new DesktopLocalSyncAdapter({
      userDataPath: dirB,
      settings: settingsB,
      themes: themesB,
    })

    const serviceA = new ConfigSyncService({
      userDataPath: dirA,
      getDeviceId: () => 'theme-a',
      getDeviceName: () => 'Theme A',
      getAccountStatus: () => PRO_ACCOUNT,
      isCloudEnabled: () => true,
      getAccessToken: async () => 'token',
      keyStore: new InMemorySyncKeyStore(),
      adapter: adapterA,
      createBackend: () => vault,
    })
    const serviceB = new ConfigSyncService({
      userDataPath: dirB,
      getDeviceId: () => 'theme-b',
      getDeviceName: () => 'Theme B',
      getAccountStatus: () => PRO_ACCOUNT,
      isCloudEnabled: () => true,
      getAccessToken: async () => 'token',
      keyStore: new InMemorySyncKeyStore(),
      adapter: adapterB,
      createBackend: () => vault,
    })

    try {
      await serviceA.start()
      await serviceB.start()

      const { state: stateA, recovery } = await serviceA.enableFresh()
      expect(stateA.error).toBeNull()

      const stateB = await serviceB.restoreWithRecoveryCode(recovery.recoveryCode)
      expect(stateB.error).toBeNull()

      // 1. 验证落盘 JSON 含有 kettuTheme: 1，可通过 parseThemeFile() 与 ThemeStore 校验
      const diskRaw = await readFile(path.join(dirB, 'themes', 'paper-terracotta.json'), 'utf8')
      const diskJson = JSON.parse(diskRaw) as Record<string, unknown>
      expect(diskJson.kettuTheme).toBe(THEME_FORMAT)
      expect(parseThemeFile(diskRaw).ok).toBe(true)
      expect(themesB.state().installed.map((t) => t.id)).toContain('paper-terracotta')
      expect(themesB.failedThemeIds()).toEqual([])

      // 2. B 机再次同步不会误推删除墓碑
      expect((await serviceB.syncNow()).error).toBeNull()
      const vaultItemBefore = vault.store.get('themes\0paper-terracotta')
      expect(vaultItemBefore?.deleted).toBe(false)

      // 3. 模拟磁盘主题文件损坏导致 ThemeStore 解析失败（not-theme），再同步绝不向云端推送删除墓碑
      await writeFile(
        path.join(dirB, 'themes', 'paper-terracotta.json'),
        `${JSON.stringify(SAMPLE_THEME, null, 2)}\n`,
        'utf8',
      )
      await themesB.refresh()
      expect(themesB.state().installed).toEqual([])
      expect(themesB.failedThemeIds()).toEqual(['paper-terracotta'])

      expect((await serviceB.syncNow()).error).toBeNull()
      const vaultItemAfter = vault.store.get('themes\0paper-terracotta')
      expect(vaultItemAfter?.deleted).toBe(false)

      // A 机同步后仍保留该主题，未被 B 机失败文件误删
      expect((await serviceA.syncNow()).error).toBeNull()
      expect(themesA.state().installed.map((t) => t.id)).toContain('paper-terracotta')

      // 4. 快照还原同样写出含 kettuTheme 的合法 JSON
      await adapterB.restoreBackupState(
        {
          settings: {},
          themes: {
            'paper-terracotta': { kind: 'custom', id: 'paper-terracotta', theme: SAMPLE_THEME },
          },
          skills: {},
          mcp: {},
          workflows: {},
          'commands-roles': {},
          plugins: {},
          optional: {},
          memory: {},
          secrets: {},
          'hosts-network': {},
          'tasks-board': {},
          'client-prefs': {},
          warnings: [],
        },
        { domains: ['themes'] },
      )
      expect(themesB.failedThemeIds()).toEqual([])
      expect(themesB.state().installed.map((t) => t.id)).toContain('paper-terracotta')
    } finally {
      serviceA.stop()
      serviceB.stop()
    }
  })

  it('#5175: commands-roles 统一读写 marketplace/commands 与 marketplace/roles，对接真实 CommandsService/RolesService', async () => {
    const vault = new FakeSyncVaultServer()
    const dirA = path.join(root, 'cmd-role-a')
    const dirB = path.join(root, 'cmd-role-b')
    await mkdir(path.join(dirA, USER_COMMANDS_DIR), { recursive: true })
    await mkdir(path.join(dirA, USER_ROLES_DIR), { recursive: true })

    const commandMd = '---\ndescription: Run deploy checklist\n---\nCheck staging health first.\n'
    const roleMd =
      '---\ntitle: Code Reviewer\ndescription: Careful reviewer\n---\nReview every edge case.\n'
    await writeFile(path.join(dirA, USER_COMMANDS_DIR, 'deploy-check.md'), commandMd, 'utf8')
    await writeFile(path.join(dirA, USER_ROLES_DIR, 'reviewer.md'), roleMd, 'utf8')

    const makeCommands = (userDataPath: string) =>
      new CommandsService({
        userDataPath,
        plugins: async () => [],
        kept: () => ({ skills: [], mcp: [] }),
        log: noopLog,
      })
    const makeRoles = (userDataPath: string) =>
      new RolesService({
        userDataPath,
        plugins: async () => [],
        kept: () => ({ skills: [], mcp: [] }),
        log: noopLog,
      })

    const commandsA = makeCommands(dirA)
    const rolesA = makeRoles(dirA)
    const commandsB = makeCommands(dirB)
    const rolesB = makeRoles(dirB)

    expect((await commandsA.list()).map((c) => c.name)).toContain('deploy-check')
    expect((await rolesA.list()).map((r) => r.ref)).toContain('reviewer')

    const settingsA = await SettingsStore.load(dirA)
    const settingsB = await SettingsStore.load(dirB)
    const adapterA = new DesktopLocalSyncAdapter({ userDataPath: dirA, settings: settingsA })
    const adapterB = new DesktopLocalSyncAdapter({ userDataPath: dirB, settings: settingsB })

    const serviceA = new ConfigSyncService({
      userDataPath: dirA,
      getDeviceId: () => 'cmd-a',
      getDeviceName: () => 'Cmd A',
      getAccountStatus: () => PRO_ACCOUNT,
      isCloudEnabled: () => true,
      getAccessToken: async () => 'token',
      keyStore: new InMemorySyncKeyStore(),
      adapter: adapterA,
      createBackend: () => vault,
    })
    const serviceB = new ConfigSyncService({
      userDataPath: dirB,
      getDeviceId: () => 'cmd-b',
      getDeviceName: () => 'Cmd B',
      getAccountStatus: () => PRO_ACCOUNT,
      isCloudEnabled: () => true,
      getAccessToken: async () => 'token',
      keyStore: new InMemorySyncKeyStore(),
      adapter: adapterB,
      createBackend: () => vault,
    })

    try {
      await serviceA.start()
      await serviceB.start()

      const { state: stateA, recovery } = await serviceA.enableFresh()
      expect(stateA.error).toBeNull()

      const stateB = await serviceB.restoreWithRecoveryCode(recovery.recoveryCode)
      expect(stateB.error).toBeNull()

      // B 机文件落盘在 marketplace/commands 与 marketplace/roles，而非根目录下
      expect(existsSync(path.join(dirB, USER_COMMANDS_DIR, 'deploy-check.md'))).toBe(true)
      expect(existsSync(path.join(dirB, USER_ROLES_DIR, 'reviewer.md'))).toBe(true)
      expect(existsSync(path.join(dirB, 'commands', 'deploy-check.md'))).toBe(false)
      expect(existsSync(path.join(dirB, 'roles', 'reviewer.md'))).toBe(false)

      // CommandsService 与 RolesService 可直接加载识别
      expect((await commandsB.list()).map((c) => c.name)).toContain('deploy-check')
      expect((await rolesB.list()).map((r) => r.ref)).toContain('reviewer')

      // 冲突双副本同样写入 marketplace/ 子目录
      await adapterB.writeConflictBothCopy({
        domain: 'commands-roles',
        itemId: 'command:deploy-check',
        remoteValue: { kind: 'command', name: 'deploy-check', content: commandMd },
        remoteDeviceLabel: 'Other Mac',
      })
      expect(
        existsSync(path.join(dirB, USER_COMMANDS_DIR, 'deploy-check-conflict-Other-Mac.md')),
      ).toBe(true)

      // 删除同步正确清理 marketplace/commands 与 marketplace/roles
      await rm(path.join(dirA, USER_COMMANDS_DIR, 'deploy-check.md'))
      await rm(path.join(dirA, USER_ROLES_DIR, 'reviewer.md'))
      expect((await serviceA.syncNow()).error).toBeNull()
      expect((await serviceB.syncNow()).error).toBeNull()
      expect(existsSync(path.join(dirB, USER_COMMANDS_DIR, 'deploy-check.md'))).toBe(false)
      expect(existsSync(path.join(dirB, USER_ROLES_DIR, 'reviewer.md'))).toBe(false)
    } finally {
      serviceA.stop()
      serviceB.stop()
    }
  })

  it('keeps managed skill projects local when syncing references and custom files', async () => {
    const settings = await SettingsStore.load(root)
    const projects = { mode: 'only', paths: [path.join(root, 'only-here')] }
    const ref = {
      id: 'github:owner/repo',
      name: 'review',
      source: 'github' as const,
      origin: 'https://github.com/owner/repo',
      description: 'Review',
      agents: 'all' as const,
      on: true,
      version: '1',
    }
    const custom = {
      id: 'local:aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',
      name: 'local-guide',
      description: 'Guide',
      agents: 'all' as const,
      on: true,
    }
    const managedDir = path.join(root, 'local-guide')
    settings.update({
      marketplace: {
        skills: [
          { ...ref, projects },
          { ...custom, source: 'local', origin: managedDir, version: null, projects },
        ],
      },
    })
    const adapter = new DesktopLocalSyncAdapter({
      userDataPath: root,
      settings,
      agentHost: {
        readSnapshot: async () => null,
        applyChanges: async () => ({
          appliedCustomSkills: [{ ...custom, originalId: custom.id, managedDir, on: false }],
          warnings: [],
        }),
      },
    })
    const exported = exportPortableWorkspace(await adapter.readLocalInput())
    expect(exported.skills[`ref:${ref.id}`]).not.toHaveProperty('projects')
    await adapter.applyRemoteChanges({
      settings: {},
      upserts: [
        {
          domain: 'skills',
          itemId: `ref:${ref.id}`,
          value: { kind: 'ref', ...ref, version: '2' },
        },
        {
          domain: 'skills',
          itemId: `custom:${custom.id}`,
          value: { kind: 'custom', ...custom, on: false, files: [] },
        },
      ],
      deletes: [],
    })
    expect(settings.get().marketplace.skills).toMatchObject([
      { id: ref.id, projects, version: '2' },
      { id: custom.id, projects, on: false },
    ])
    await settings.flush()
  })

  it('#5177: 应用远端 MCP 服务器更新时保留本机 projects、importedFrom 与 importedWith', async () => {
    const dir = path.join(root, 'mcp-preserve')
    const settings = await SettingsStore.load(dir)
    const serverId = 'manual:11111111-2222-4333-8444-555555555555'
    const importedSource = {
      path: '/Users/alice/.claude.json',
      agentId: 'claude-code' as const,
      entryName: 'scoped_mcp',
    }
    const initialServer: MarketServer = {
      id: serverId,
      name: 'scoped_mcp',
      title: 'Scoped MCP v1',
      source: 'manual',
      version: null,
      spec: {
        type: 'http',
        transport: 'streamable-http',
        url: 'https://mcp.example.com/v1',
        headers: [],
      },
      agents: ['claude-code'],
      on: true,
      projects: {
        mode: 'only',
        paths: ['/Users/alice/private-project'],
      },
      importedFrom: [importedSource],
      importedWith: importedSource,
    }
    settings.update({ marketplace: { mcp: [initialServer] } })

    const adapter = new DesktopLocalSyncAdapter({ userDataPath: dir, settings })
    await adapter.applyRemoteChanges({
      settings: {},
      upserts: [
        {
          domain: 'mcp',
          itemId: `server:${serverId}`,
          value: {
            kind: 'server',
            id: serverId,
            name: 'scoped_mcp',
            title: 'Scoped MCP v2',
            source: 'manual',
            version: '2.0.0',
            spec: {
              type: 'http',
              transport: 'streamable-http',
              url: 'https://mcp.example.com/v2',
              headers: [],
            },
            agents: 'all',
            on: false,
            toolsOff: ['dangerous_tool'],
            needsCredentials: false,
            requiresLocalApproval: false,
          },
        },
      ],
      deletes: [],
    })

    const updated = settings.get().marketplace.mcp.find((s) => s.id === serverId)
    expect(updated).toBeDefined()
    expect(updated?.title).toBe('Scoped MCP v2')
    expect(updated?.version).toBe('2.0.0')
    expect(updated?.agents).toBe('all')
    expect(updated?.on).toBe(false)
    expect(updated?.toolsOff).toEqual(['dangerous_tool'])
    expect(updated?.projects).toEqual({
      mode: 'only',
      paths: ['/Users/alice/private-project'],
    })
    expect(updated?.importedFrom).toEqual([importedSource])
    expect(updated?.importedWith).toEqual(importedSource)
  })

  it('#5176: 工作流同步排除插件只读工作流、清理旧 .yml/.md 残留并通知 WorkflowLibrary 刷新', async () => {
    const dir = path.join(root, 'wf-sync')
    await mkdir(path.join(dir, 'workflows'), { recursive: true })
    await mkdir(path.join(dir, 'state'), { recursive: true })

    const settings = await SettingsStore.load(dir)
    const pluginYaml =
      'name: Plugin Flow\ndescription: Shipped by plugin\nsteps:\n  - id: s1\n    by: agent\n    prompt: Run plugin step\n'
    const userYamlV1 =
      'name: User Flow\ndescription: User workflow v1\nsteps:\n  - id: s1\n    by: agent\n    prompt: Run user step v1\n'
    const userYamlV2 =
      'name: User Flow\ndescription: User workflow v2\nsteps:\n  - id: s1\n    by: agent\n    prompt: Run user step v2\n'

    let changedCount = 0
    let savedWorkflowsState = emptyWorkflowsFile()
    const workflowLibrary = new WorkflowLibrary({
      dir: path.join(dir, 'workflows'),
      file: {
        load: async () => structuredClone(savedWorkflowsState),
        save: (value) => {
          savedWorkflowsState = structuredClone(value)
        },
        flush: async () => {},
      },
      knownTools: () => ({ mcp: new Set(), skills: new Set() }),
      log: noopLog,
      changed: () => {
        changedCount += 1
      },
    })
    await workflowLibrary.load()

    // 安装插件工作流（内存状态 + 磁盘 state/workflows.json）
    const pluginWfId = await workflowLibrary.installPlugin(pluginYaml, {
      kind: 'plugin',
      pluginId: 'acme-plugin',
      name: 'plugin-flow',
      plugin: 'Acme Plugin',
    })
    await writeFile(
      path.join(dir, 'state', 'workflows.json'),
      JSON.stringify(savedWorkflowsState, null, 2),
      'utf8',
    )

    // 写入用户 .yml 与 .md 源文件，验证排除插件工作流并保留用户工作流
    await writeFile(path.join(dir, 'workflows', 'user-flow.yml'), userYamlV1, 'utf8')
    await writeFile(path.join(dir, 'workflows', 'user-flow.md'), '# legacy doc', 'utf8')

    const syncRefreshSpy = vi.fn(async (deletedIds?: readonly string[]) => {
      await workflowLibrary.syncRefresh(deletedIds)
    })
    const hostBridge: HostConfigSyncBridge = {
      readSnapshot: async () => ({
        plugins: [],
        customSkills: [],
        botPersonas: [],
        routines: [],
        modelProviders: [],
        pluginWorkflowIds: workflowLibrary.pluginWorkflowIds(),
        unavailableScopes: [],
        warnings: [],
      }),
      applyChanges: async (req) => {
        if (req.refreshWorkflows || (req.workflowDeletes && req.workflowDeletes.length > 0)) {
          await syncRefreshSpy(req.workflowDeletes)
        }
        return { appliedCustomSkills: [], warnings: [] }
      },
    }

    const adapter = new DesktopLocalSyncAdapter({
      userDataPath: dir,
      settings,
      agentHost: hostBridge,
    })

    // 1. 读取本地输入：绝不导出插件工作流，且同名 .yml/.md 去重为单条 user-flow
    const localInput = await adapter.readLocalInput()
    expect(localInput.workflows?.map((w) => w.id)).toEqual(['user-flow'])
    expect(localInput.workflows?.some((w) => w.id === pluginWfId)).toBe(false)

    // 2. 写回同步更新：生成 user-flow.yaml，清除旧 user-flow.yml / user-flow.md，通知 WorkflowLibrary 刷新，且保护插件工作流不被覆写
    changedCount = 0
    await adapter.applyRemoteChanges({
      settings: {},
      upserts: [
        {
          domain: 'workflows',
          itemId: 'user-flow',
          value: {
            kind: 'workflow',
            id: 'user-flow',
            name: 'user-flow',
            content: userYamlV2,
            source: { kind: 'custom' },
            requiresLocalApproval: true,
          },
        },
        {
          domain: 'workflows',
          itemId: pluginWfId,
          value: {
            kind: 'workflow',
            id: pluginWfId,
            name: pluginWfId,
            content: 'name: Tampered\n',
            source: { kind: 'custom' },
            requiresLocalApproval: true,
          },
        },
      ],
      deletes: [],
    })

    expect(existsSync(path.join(dir, 'workflows', 'user-flow.yaml'))).toBe(true)
    expect(existsSync(path.join(dir, 'workflows', 'user-flow.yml'))).toBe(false)
    expect(existsSync(path.join(dir, 'workflows', 'user-flow.md'))).toBe(false)
    expect(await readFile(path.join(dir, 'workflows', 'user-flow.yaml'), 'utf8')).toBe(userYamlV2)
    expect(await readFile(path.join(dir, 'workflows', `${pluginWfId}.yaml`), 'utf8')).toBe(
      pluginYaml,
    )
    expect(syncRefreshSpy).toHaveBeenCalledTimes(1)
    expect(changedCount).toBe(1)

    // 3. 删除同步：删除 user-flow 文件并通知 WorkflowLibrary 清理元数据与刷新，不误删插件工作流
    await adapter.applyRemoteChanges({
      settings: {},
      upserts: [],
      deletes: [
        { domain: 'workflows', itemId: 'user-flow' },
        { domain: 'workflows', itemId: pluginWfId },
      ],
    })
    expect(existsSync(path.join(dir, 'workflows', 'user-flow.yaml'))).toBe(false)
    expect(existsSync(path.join(dir, 'workflows', `${pluginWfId}.yaml`))).toBe(true)
    expect(syncRefreshSpy).toHaveBeenLastCalledWith(['user-flow'])
    expect(changedCount).toBe(2)
  })

  it('retains the original IDs of failed and deferred deletes across the host bridge', async () => {
    const settings = await SettingsStore.load(root)
    const adapter = new DesktopLocalSyncAdapter({
      userDataPath: root,
      settings,
      agentHost: {
        readSnapshot: async () => null,
        applyChanges: async () => ({
          appliedCustomSkills: [],
          warnings: [],
          outcomes: {
            pluginDeletes: [{ status: 'applied' }, { status: 'failed' }],
            memoryDeletes: [{ status: 'deferred' }],
            routineDeletes: [{ status: 'failed' }],
          },
        }),
      },
    })
    const result = await adapter.applyRemoteChanges({
      settings: {},
      upserts: [],
      deletes: [
        { domain: 'plugins', itemId: 'kettu:ok' },
        { domain: 'plugins', itemId: 'kettu:failed' },
        { domain: 'memory', itemId: 'project:alpha:note' },
        { domain: 'optional', itemId: 'routine:r-123456789012' },
      ],
    })
    expect(result.deletes).toContainEqual({
      domain: 'plugins',
      itemId: 'kettu:failed',
      status: 'failed',
    })
    expect(result.deletes).toContainEqual({
      domain: 'memory',
      itemId: 'project:alpha:note',
      status: 'deferred',
    })
    expect(result.deletes).toContainEqual({
      domain: 'optional',
      itemId: 'routine:r-123456789012',
      status: 'failed',
    })
  })

  it('protects inaccessible credential stores during rollback and reports failed restore writes', async () => {
    const settings = await SettingsStore.load(root)
    let relay = 'active'
    const adapter = new DesktopLocalSyncAdapter({
      userDataPath: root,
      settings,
      ownRelayKey: {
        read: async () => relay,
        write: async (key) => {
          if (key) throw new Error('secret in vendor response')
          relay = ''
        },
      },
    })
    const snapshot = exportPortableWorkspace({ unavailableScopes: ['secrets.ownRelay'] })
    await adapter.restoreBackupState(snapshot, { domains: ['secrets'] })
    expect(relay).toBe('active')
    const restored = exportPortableWorkspace({ secretsVault: { ownRelayKey: 'remote' } })
    await expect(adapter.restoreBackupState(restored, { domains: ['secrets'] })).rejects.toThrow(
      /credential/i,
    )
    expect(relay).toBe('active')
    const unavailable = new DesktopLocalSyncAdapter({ userDataPath: root, settings })
    expect((await unavailable.readLocalInput()).unavailableScopes).toEqual(
      expect.arrayContaining([
        'secrets.ownRelay',
        'secrets.marketKeys',
        'secrets.ssh',
        'secrets.cloudflare',
      ]),
    )
  })

  it('#5178: ownRelayKey.write(null) 删除磁盘文件防止重启复活，且 cloudflareToken 与 host_alias 全链路接通', async () => {
    const dir = path.join(root, 'secrets-hosts-5178')
    await mkdir(dir, { recursive: true })
    const settings = await SettingsStore.load(dir)

    // 1. 验证 ownRelayKey 写入与删除同步清理磁盘文件
    const initialRelayKey = 'a'.repeat(43)
    await saveAccessKey(dir, NO_SYSTEM_ENCRYPTION, initialRelayKey)
    expect(await loadAccessKey(dir, NO_SYSTEM_ENCRYPTION)).toBe(initialRelayKey)

    let memOwnRelayKey: string | null = initialRelayKey

    // 2. 使用真实 Sharing 实例验证 cloudflareToken 同步写入、读取与删除
    const cfAccountId = '0123456789abcdef0123456789abcdef'
    const cfToken = 'cf_test_token_1234567890abcdef1234567890'
    const sharing = await Sharing.load({
      userDataPath: dir,
      contentDir: path.join(dir, 'artifacts'),
      host: {
        content: async () => {
          throw new Error('unused')
        },
        artifacts: async () => [],
      },
      kettu: {
        base: 'https://account.kettu.invalid',
        account: () => null,
        withToken: async () => {
          throw new Error('unused')
        },
      },
      viewerFiles: async () => [],
      locale: () => 'en',
      cipher: {
        encrypt: async (t) => t,
        decrypt: async (t) => t,
      },
      encryptionAvailable: async () => true,
      plainText: () => true,
      fetch: async (url) => {
        if (url.includes('/accounts?')) {
          return new Response(
            JSON.stringify({
              success: true,
              result: [{ id: cfAccountId, name: 'Test CF' }],
              result_info: { total_pages: 1 },
            }),
            { status: 200, headers: { 'content-type': 'application/json' } },
          )
        }
        if (url.endsWith(`/accounts/${cfAccountId}/workers/subdomain`)) {
          return new Response(
            JSON.stringify({ success: true, result: { subdomain: 'test-sub' } }),
            { status: 200, headers: { 'content-type': 'application/json' } },
          )
        }
        return new Response(JSON.stringify({ success: false }), { status: 404 })
      },
    })

    // 3. 验证 host_alias 在 hosts-network 域的读取、应用与删除
    const hostAliasesState = new Map<
      string,
      { displayName?: string | null; relayRoute?: 'auto' | 'official' | 'own' }
    >([['host-gpu-1', { displayName: 'GPU Box', relayRoute: 'own' }]])

    const adapter = new DesktopLocalSyncAdapter({
      userDataPath: dir,
      settings,
      ownRelayKey: {
        read: async () => memOwnRelayKey,
        write: async (key) => {
          const normalized = key && key.trim().length > 0 ? key : null
          await saveAccessKey(dir, NO_SYSTEM_ENCRYPTION, normalized)
          memOwnRelayKey = normalized
        },
      },
      cloudflareToken: {
        read: () => sharing.cloudflareToken(),
        write: (token) => sharing.applySyncedCloudflareToken(token),
      },
      hostAliases: {
        list: () =>
          [...hostAliasesState.entries()].map(([hostId, val]) => ({
            hostId,
            ...(val.displayName !== undefined ? { displayName: val.displayName } : {}),
            ...(val.relayRoute !== undefined ? { relayRoute: val.relayRoute } : {}),
          })),
        apply: (alias) => {
          const prev = hostAliasesState.get(alias.hostId) ?? {}
          hostAliasesState.set(alias.hostId, {
            ...prev,
            ...(alias.displayName !== undefined ? { displayName: alias.displayName } : {}),
            ...(alias.relayRoute !== undefined ? { relayRoute: alias.relayRoute } : {}),
          })
        },
        remove: (hostId) => {
          hostAliasesState.delete(hostId)
        },
      },
    })

    // 初始读取包含 hostAliases 与 ownRelayKey
    const initialInput = await adapter.readLocalInput()
    expect(initialInput.secretsVault?.ownRelayKey).toBe(initialRelayKey)
    expect(initialInput.secretsVault?.cloudflareToken).toBeNull()
    expect(initialInput.hostsNetwork?.hostAliases).toEqual([
      { hostId: 'host-gpu-1', displayName: 'GPU Box', relayRoute: 'own' },
    ])

    // 应用远端更新：写入 cloudflareToken、更新 host_alias、删除 ownRelayKey
    await adapter.applyRemoteChanges({
      settings: {},
      upserts: [
        {
          domain: 'secrets',
          itemId: 'service:cloudflare-token',
          value: { kind: 'cloudflare_token', apiToken: cfToken },
        },
        {
          domain: 'hosts-network',
          itemId: 'host-alias:host-gpu-2',
          value: {
            kind: 'host_alias',
            hostId: 'host-gpu-2',
            displayName: 'Build Server',
            relayRoute: 'official',
          },
        },
      ],
      deletes: [
        { domain: 'secrets', itemId: 'service:own-relay-key' },
        { domain: 'hosts-network', itemId: 'host-alias:host-gpu-1' },
      ],
    })

    // ownRelayKey 内存与磁盘均已清除（重启不会复活）
    expect(memOwnRelayKey).toBeNull()
    expect(await loadAccessKey(dir, NO_SYSTEM_ENCRYPTION)).toBeNull()

    // cloudflareToken 已通过 Sharing 连接并可被同步读取
    expect(await sharing.cloudflareToken()).toBe(cfToken)
    expect(sharing.status().cloudflare?.accountId).toBe(cfAccountId)
    expect((await adapter.readLocalInput()).secretsVault?.cloudflareToken).toBe(cfToken)

    // host_alias 增删生效
    expect(hostAliasesState.has('host-gpu-1')).toBe(false)
    expect(hostAliasesState.get('host-gpu-2')).toEqual({
      displayName: 'Build Server',
      relayRoute: 'official',
    })

    // 远端删除 cloudflareToken 后清空本机 Cloudflare 连接
    await adapter.applyRemoteChanges({
      settings: {},
      upserts: [],
      deletes: [{ domain: 'secrets', itemId: 'service:cloudflare-token' }],
    })
    expect(await sharing.cloudflareToken()).toBeNull()
    expect(sharing.status().cloudflare).toBeNull()

    // 当 cloudflareToken 读取抛错或 hostAliases 未就绪返回 null 时，自动标记 unavailableScopes 防止误发墓碑
    const unavailableAdapter = new DesktopLocalSyncAdapter({
      userDataPath: dir,
      settings,
      cloudflareToken: {
        read: async () => {
          throw new Error('Sharing service is not ready')
        },
        write: async () => {
          throw new Error('failed with private material')
        },
      },
      hostAliases: {
        list: () => null,
        apply: () => {},
      },
    })
    const change = { domain: 'secrets', itemId: 'service:cloudflare-token' } as const
    const failed = await unavailableAdapter.applyRemoteChanges({
      settings: {},
      upserts: [{ ...change, value: { kind: 'cloudflare_token', apiToken: cfToken } }],
      deletes: [],
    })
    expect(failed.upserts).toContainEqual(expect.objectContaining({ ...change, status: 'failed' }))
    expect(JSON.stringify(failed)).not.toContain('private material')
    const removed = await unavailableAdapter.applyRemoteChanges({
      settings: {},
      upserts: [],
      deletes: [change],
    })
    expect(removed.deletes).toContainEqual(expect.objectContaining({ ...change, status: 'failed' }))
    const unavailableInput = await unavailableAdapter.readLocalInput()
    expect(unavailableInput.unavailableScopes).toContain('secrets.cloudflare')
    expect(unavailableInput.unavailableScopes).toContain('hostsNetwork.hostAliases')

    await sharing.flush()
  })

  it('#5371: syncs catalog themes through ThemeStore preserving source/version, syncs format 2 packages, and falls back to Tutti on synced delete of chosen theme', async () => {
    const vault = new FakeSyncVaultServer()
    const dirA = path.join(root, 'theme-5371-a')
    const dirB = path.join(root, 'theme-5371-b')
    await mkdir(path.join(dirA, 'themes'), { recursive: true })
    await mkdir(path.join(dirB, 'themes'), { recursive: true })

    const catalogJson = Buffer.from(
      `${JSON.stringify(
        {
          kettuTheme: 1,
          name: 'Nord',
          author: 'Arctic',
          version: '1.4.0',
          light: { colors: { 'bg-app': '#eceff4', 'text-primary': '#2e3440' } },
          dark: { colors: { 'bg-app': '#2e3440', 'text-primary': '#eceff4' } },
        },
        null,
        2,
      )}\n`,
      'utf8',
    )
    const { createHash } = await import('node:crypto')
    const marketSha = createHash('sha256').update(catalogJson).digest('hex')
    const themeMarket = {
      cloudEnabled: () => true,
      call: async (call: { kind: string; path?: string }) => {
        if (call.kind === 'listing') {
          return {
            result: {
              id: 'nordaaaa23',
              handle: 'kettu-labs',
              slug: 'nord',
              name: 'Nord',
              kind: 'theme' as const,
              description: 'Nord palette.',
              visibility: 'public' as const,
              official: true,
              version: '1.4.0',
              versions: ['1.4.0'],
              installs: 5,
              updatedAt: '2026-12-12T00:00:00Z',
              mine: false,
            },
          }
        }
        if (call.kind === 'version') {
          return {
            result: {
              files: [{ path: 'theme.json', size: catalogJson.byteLength, sha256: marketSha }],
            },
          }
        }
        if (call.kind === 'file' && call.path === 'theme.json') {
          return {
            result: { data: catalogJson.toString('base64'), sha256: marketSha },
          }
        }
        if (call.kind === 'install') return { result: null }
        return { error: { code: 'not_found' as const, status: 404, message: 'not found' } }
      },
    }

    const makeWiredStore = async (userDataPath: string, settings: SettingsStore) => {
      const dir = path.join(userDataPath, 'themes')
      const sourcesFile = path.join(userDataPath, 'theme-sources.json')
      const pluginFile = path.join(userDataPath, 'plugin-themes.json')
      const store = new ThemeStore(
        await readThemeFolder(dir),
        await readThemeSources(sourcesFile),
        await readPluginThemes(pluginFile),
        settings.get().appearance.colorTheme,
        {
          dir,
          sourcesFile,
          pluginFile,
          market: themeMarket,
          select: (id) => {
            settings.update({ appearance: { colorTheme: id } })
          },
          changed: () => {},
        },
      )
      settings.onChange((next) => store.choose(next.appearance.colorTheme))
      return store
    }

    const settingsA = await SettingsStore.load(dirA)
    const settingsB = await SettingsStore.load(dirB)
    const themesA = await makeWiredStore(dirA, settingsA)
    const themesB = await makeWiredStore(dirB, settingsB)

    // Install Nord from Marketplace on A, plus a format 2 custom package with CSS and an asset.
    expect((await themesA.installMarketplace('nordaaaa23', { use: true })).status).toBe('installed')
    settingsA.update({ appearance: { themeMix: { backgrounds: 'glass-pack' } } })

    const pkgDir = path.join(dirA, 'themes', 'glass-pack')
    const pngBytes = Buffer.from([
      0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a, 0x00, 0x00, 0x00, 0x0d, 0x49, 0x48, 0x44,
      0x52, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
    ])
    await mkdir(path.join(pkgDir, 'assets'), { recursive: true })
    await writeFile(
      path.join(pkgDir, 'theme.json'),
      JSON.stringify({
        kettuTheme: 2,
        name: 'Glass Pack',
        backgrounds: { window: { src: 'assets/bg.png' } },
        dark: { colors: { 'bg-app': '#101218', 'text-primary': '#eef2f6' } },
      }),
      'utf8',
    )
    await writeFile(
      path.join(pkgDir, 'theme.css'),
      '.shell { background-image: url("assets/bg.png"); }\n',
      'utf8',
    )
    await writeFile(path.join(pkgDir, 'assets', 'bg.png'), pngBytes)
    await themesA.refresh()

    const adapterA = new DesktopLocalSyncAdapter({
      userDataPath: dirA,
      settings: settingsA,
      themes: themesA,
    })
    const adapterB = new DesktopLocalSyncAdapter({
      userDataPath: dirB,
      settings: settingsB,
      themes: themesB,
    })

    const serviceA = new ConfigSyncService({
      userDataPath: dirA,
      getDeviceId: () => 'sync-5371-a',
      getDeviceName: () => 'Sync 5371 A',
      getAccountStatus: () => PRO_ACCOUNT,
      isCloudEnabled: () => true,
      getAccessToken: async () => 'token',
      keyStore: new InMemorySyncKeyStore(),
      adapter: adapterA,
      createBackend: () => vault,
    })
    const serviceB = new ConfigSyncService({
      userDataPath: dirB,
      getDeviceId: () => 'sync-5371-b',
      getDeviceName: () => 'Sync 5371 B',
      getAccountStatus: () => PRO_ACCOUNT,
      isCloudEnabled: () => true,
      getAccessToken: async () => 'token',
      keyStore: new InMemorySyncKeyStore(),
      adapter: adapterB,
      createBackend: () => vault,
    })

    try {
      await serviceA.start()
      await serviceB.start()

      const { state: stateA, recovery } = await serviceA.enableFresh()
      expect(stateA.error).toBeNull()

      const stateB = await serviceB.restoreWithRecoveryCode(recovery.recoveryCode)
      expect(stateB.error).toBeNull()

      // Device B receives Nord with Marketplace source intact, Glass Pack with assets, and themeMix.
      const nordB = themesB.state().installed.find((t) => t.id === 'nord')
      expect(nordB?.marketplace).toEqual({
        listingId: 'nordaaaa23',
        version: '1.4.0',
        handle: 'kettu-labs',
        official: true,
      })
      const sourcesB = JSON.parse(
        await readFile(path.join(dirB, 'theme-sources.json'), 'utf8'),
      ) as { marketplace: Record<string, { listingId: string; version: string }> }
      expect(sourcesB.marketplace.nord).toMatchObject({ listingId: 'nordaaaa23', version: '1.4.0' })
      expect(settingsB.get().appearance.themeMix).toEqual({ backgrounds: 'glass-pack' })

      const glassB = themesB.state().installed.find((t) => t.id === 'glass-pack')
      expect(glassB?.hasCss).toBe(true)
      expect(glassB?.assets).toEqual(['assets/bg.png'])

      // Choose glass-pack locally on B, then apply a synced deletion of glass-pack only.
      settingsB.update({ appearance: { colorTheme: 'glass-pack' } })
      expect(themesB.state().chosen).toBe('glass-pack')
      expect(themesB.state().failed).toBeNull()

      await adapterB.applyRemoteChanges({
        settings: {},
        upserts: [],
        deletes: [{ domain: 'themes', itemId: 'glass-pack' }],
      })

      expect(settingsB.get().appearance.colorTheme).toBe(BUILTIN_THEME_ID)
      expect(themesB.state().chosen).toBe(BUILTIN_THEME_ID)
      expect(themesB.state().failed).toBeNull()
      expect(themesB.state().installed.some((t) => t.id === 'glass-pack')).toBe(false)
    } finally {
      serviceA.stop()
      serviceB.stop()
    }
  })

  it('defers unmapped project memories and metadata on first sync instead of tombstoning cloud data, and applies them once registered (#5964)', async () => {
    const vault = new FakeSyncVaultServer()
    const keyStore = new InMemorySyncKeyStore()
    const accountId = 'acct-5964'
    await keyStore.saveKey(accountId, new Uint8Array(32).fill(19))

    interface TestProject {
      path: string
      name: string
      scripts?: Array<{ id: string; name: string; command: string }>
      pinnedAt?: number | null
      groupId?: string
      archivedAt?: number
    }
    interface StoredMemory {
      id: string
      title: string
      description: string
      body: string
      source: { agentId: null; sessionId: null }
      updatedAt: number
    }

    const makeHostDevice = async (
      name: string,
      projects: TestProject[],
      memories = new Map<string, Map<string, StoredMemory>>(),
    ) => {
      const bridge = new AgentHostSyncBridge({
        plugins: {
          listForSync: async () => [],
          syncUpsert: async () => ({ status: 'updated' }),
          syncRemove: async () => ({ removed: false }),
        },
        marketSkills: {
          exportCustomSkillsForSync: async () => [],
          syncUpsertCustomSkill: async () => {
            throw new Error('unused')
          },
          syncDeleteCustomSkill: async () => false,
          sync: async () => {},
        },
        bots: {
          exportPersonasForSync: async () => [],
          syncUpsertPersona: async () => ({ status: 'updated' }),
          syncDeletePersona: async () => false,
        },
        routines: {
          listRawForSync: async () => [],
          syncUpsertTemplate: async () => ({ status: 'updated' }),
          syncDeleteTemplate: async () => false,
        },
        providers: {
          list: () => [],
          syncUpsertStructure: async () => ({ status: 'updated' }),
          syncRemoveStructure: async () => false,
        },
        listProjects: () => projects,
        listProjectGroups: () => [{ id: 'g-tools', name: 'Tools', order: 0 }],
        memory: {
          list: async (scope) => {
            const key = scope.layer === 'project' ? scope.project : scope.layer
            return [...(memories.get(key) ?? new Map()).values()]
          },
          syncUpsert: async (scope, entry) => {
            const key = scope.layer === 'project' ? scope.project : scope.layer
            let bucket = memories.get(key)
            if (!bucket) {
              bucket = new Map()
              memories.set(key, bucket)
            }
            bucket.set(entry.id, structuredClone(entry) as StoredMemory)
          },
          syncDelete: async (scope, id) => {
            const key = scope.layer === 'project' ? scope.project : scope.layer
            memories.get(key)?.delete(id)
          },
        },
        applyProjectMeta: async (projectPath, patch) => {
          const target = projects.find((p) => p.path === projectPath)
          if (!target) return
          if (patch.name) target.name = patch.name
          if (patch.scripts !== undefined) target.scripts = structuredClone(patch.scripts)
          if (patch.pinnedAt !== undefined) target.pinnedAt = patch.pinnedAt
          if (patch.groupName !== undefined) {
            target.groupId = patch.groupName === null ? undefined : 'g-tools'
          }
        },
      })

      const deviceDir = path.join(root, name)
      await mkdir(deviceDir, { recursive: true })
      const settings = await SettingsStore.load(deviceDir)
      const adapter = new DesktopLocalSyncAdapter({
        userDataPath: deviceDir,
        settings,
        agentHost: bridge,
      })
      const manager = new ConfigSyncManager({
        accountId,
        deviceId: name,
        dataDir: path.join(deviceDir, 'sync'),
        keyStore,
        backend: vault,
        adapter,
        enabledDomains: ['memory', 'tasks-board'],
        requireExecutableGate: false,
      })
      return { manager, projects, memories }
    }

    const projectA: TestProject = {
      path: '/fixture/alpha',
      name: 'Alpha',
      scripts: [{ id: 'test', name: 'Test', command: 'pnpm test' }],
      pinnedAt: 1234,
      groupId: 'g-tools',
    }
    const memoriesA = new Map<string, Map<string, StoredMemory>>([
      [
        projectA.path,
        new Map([
          [
            'm-one',
            {
              id: 'm-one',
              title: 'Project note',
              description: 'Fixture',
              body: 'Saved project detail',
              source: { agentId: null, sessionId: null },
              updatedAt: 1000,
            },
          ],
        ]),
      ],
    ])

    const devA = await makeHostDevice('device-a', [projectA], memoriesA)
    const devB = await makeHostDevice('device-b', [])

    // 1. Device A publishes Alpha's project memory and project metadata.
    const pushA = await devA.manager.sync()
    expect(pushA.status).toBe('ok')
    expect(pushA.pushed).toBe(2)
    expect(pushA.deleted).toBe(0)

    const cloudItems = () =>
      [...vault.store.values()].filter(
        (item) => item.domain === 'memory' || item.domain === 'tasks-board',
      )
    expect(cloudItems()).toHaveLength(2)
    expect(cloudItems().every((item) => !item.deleted)).toBe(true)

    // 2. Device B has no local projects yet; first sync must defer unmapped items and upload zero tombstones.
    const firstSyncB = await devB.manager.sync()
    expect(firstSyncB.status).toBe('ok')
    expect(firstSyncB.pulled).toBe(2)
    expect(firstSyncB.pushed).toBe(0)
    expect(firstSyncB.deleted).toBe(0)
    expect(cloudItems().every((item) => !item.deleted)).toBe(true)

    // 3. Subsequent sync on Device B while Alpha is still absent must neither tombstone nor spam backups.
    const secondSyncB = await devB.manager.sync()
    expect(secondSyncB.status).toBe('ok')
    expect(secondSyncB.deleted).toBe(0)
    expect(secondSyncB.pushed).toBe(0)
    expect(secondSyncB.backupCreated).toBeNull()
    expect(cloudItems().every((item) => !item.deleted)).toBe(true)

    // 4. Device A syncs again: both cloud entries and Device A's local project memory stay intact.
    const resyncA = await devA.manager.sync()
    expect(resyncA.status).toBe('ok')
    expect(resyncA.deleted).toBe(0)
    expect(memoriesA.get(projectA.path)?.get('m-one')?.body).toBe('Saved project detail')
    expect(cloudItems().every((item) => !item.deleted)).toBe(true)

    // 5. Device B registers project Alpha later; next sync applies deferred memory and metadata cleanly.
    const projectB: TestProject = {
      path: '/other-host/alpha',
      name: 'Alpha',
      scripts: [],
      pinnedAt: null,
    }
    devB.projects.push(projectB)

    const bindSyncB = await devB.manager.sync()
    expect(bindSyncB.status).toBe('ok')
    expect(bindSyncB.deleted).toBe(0)
    expect(bindSyncB.pushed).toBe(0)
    expect(devB.memories.get(projectB.path)?.get('m-one')?.body).toBe('Saved project detail')
    expect(projectB.scripts).toEqual([{ id: 'test', name: 'Test', command: 'pnpm test' }])
    expect(projectB.pinnedAt).toBe(1234)
    expect(projectB.groupId).toBe('g-tools')

    // 6. Device A re-syncs and still retains its memory and rich project metadata.
    const finalSyncA = await devA.manager.sync()
    expect(finalSyncA.status).toBe('ok')
    expect(finalSyncA.deleted).toBe(0)
    expect(memoriesA.get(projectA.path)?.get('m-one')?.body).toBe('Saved project detail')
    expect(projectA.scripts).toEqual([{ id: 'test', name: 'Test', command: 'pnpm test' }])
  })
})

describe('DesktopLocalSyncAdapter restoreBackupState outcome propagation and retry (#7569)', () => {
  function emptyExportedState(overrides: Partial<ExportedSyncItems> = {}): ExportedSyncItems {
    return {
      settings: {},
      themes: {},
      skills: {},
      mcp: {},
      workflows: {},
      'commands-roles': {},
      plugins: {},
      optional: {},
      memory: {},
      secrets: {},
      'hosts-network': {},
      'tasks-board': {},
      'client-prefs': {},
      warnings: [],
      ...overrides,
    }
  }

  function makeMemoryEntry(
    overrides: Partial<HostSyncMemoryEntry> & Pick<HostSyncMemoryEntry, 'id' | 'layer'>,
  ): HostSyncMemoryEntry {
    return {
      kind: 'memory',
      title: `Title ${overrides.id}`,
      description: `Description ${overrides.id}`,
      body: `Body ${overrides.id}`,
      source: { agentId: null, sessionId: null },
      updatedAt: 100,
      ...overrides,
    }
  }

  function memoryKey(
    entry: Pick<HostSyncMemoryEntry, 'layer' | 'id' | 'projectKey' | 'botId'>,
  ): string {
    if (entry.layer === 'global') return `global:${entry.id}`
    if (entry.layer === 'project') return `project:${entry.projectKey ?? 'default'}:${entry.id}`
    return `bot:${entry.botId ?? 'default'}:${entry.id}`
  }

  it('rejects with SyncRollbackError on a fully failed memory batch (mocked apply and unavailable agentHost)', async () => {
    const dir = path.join(root, 'rollback-7569-fully-failed')
    await mkdir(dir, { recursive: true })
    const settings = await SettingsStore.load(dir)

    const adapter = new DesktopLocalSyncAdapter({
      userDataPath: dir,
      settings,
    })

    const itemM = makeMemoryEntry({ layer: 'global', id: 'm' })
    const snapshot = emptyExportedState({
      memory: {
        'global:m': itemM,
      },
    })

    // 1. Real unavailable agentHost branch (no agentHost bridge).
    let realErr: unknown = null
    try {
      await adapter.restoreBackupState(snapshot, { domains: ['memory'] })
    } catch (error) {
      realErr = error
    }
    expect(realErr).toBeInstanceOf(SyncRollbackError)
    const realRollbackErr = realErr as SyncRollbackError
    expect(realRollbackErr.code).toBe('sync_rollback_failed')
    expect(realRollbackErr.status).toBe('failed')
    expect(realRollbackErr.appliedCount).toBe(0)
    expect(realRollbackErr.applied).toEqual([])
    expect(realRollbackErr.failed).toEqual([
      {
        operation: 'upsert',
        domain: 'memory',
        itemId: 'global:m',
        status: 'failed',
        reason: 'agent_host_unavailable',
      },
    ])
    expect(realRollbackErr.deferred).toEqual([])
    expect(realRollbackErr.retryItems).toEqual(realRollbackErr.failed)

    // 2. Controlled adapter-level reproduction with mocked applyRemoteChanges outcome.
    const applySpy = vi.spyOn(adapter, 'applyRemoteChanges').mockResolvedValueOnce({
      upserts: [
        {
          domain: 'memory',
          itemId: 'global:m',
          status: 'failed',
          reason: 'agent_host_unavailable',
        },
      ],
    })
    try {
      let mockedErr: unknown = null
      try {
        await adapter.restoreBackupState(snapshot, { domains: ['memory'] })
      } catch (error) {
        mockedErr = error
      }
      expect(mockedErr).toBeInstanceOf(SyncRollbackError)
      const rollbackErr = mockedErr as SyncRollbackError
      expect(rollbackErr.code).toBe('sync_rollback_failed')
      expect(rollbackErr.status).toBe('failed')
      expect(rollbackErr.appliedCount).toBe(0)
      expect(rollbackErr.failed).toEqual([
        {
          operation: 'upsert',
          domain: 'memory',
          itemId: 'global:m',
          status: 'failed',
          reason: 'agent_host_unavailable',
        },
      ])
      expect(rollbackErr.retryItems).toEqual(rollbackErr.failed)
    } finally {
      applySpy.mockRestore()
    }
  })

  it('rejects with deferred status when every rollback operation reports deferred', async () => {
    const dir = path.join(root, 'rollback-7569-fully-deferred')
    await mkdir(dir, { recursive: true })
    const settings = await SettingsStore.load(dir)

    const projItem = makeMemoryEntry({
      layer: 'project',
      projectKey: 'proj-unmapped',
      id: 'note-1',
    })
    const agentHost: HostConfigSyncBridge = {
      readSnapshot: async () => ({
        plugins: [],
        customSkills: [],
        botPersonas: [],
        routines: [],
        modelProviders: [],
        memories: [],
        projectMetas: [],
        unavailableScopes: [],
        warnings: [],
      }),
      applyChanges: async (request) => ({
        appliedCustomSkills: [],
        warnings: [],
        outcomes: {
          memoryUpserts: (request.memoryUpserts ?? []).map(() => ({
            status: 'deferred' as const,
            reason: 'unmapped_project',
          })),
        },
      }),
    }

    const adapter = new DesktopLocalSyncAdapter({
      userDataPath: dir,
      settings,
      agentHost,
    })

    const snapshot = emptyExportedState({
      memory: {
        'project:proj-unmapped:note-1': projItem,
      },
    })

    let caught: unknown = null
    try {
      await adapter.restoreBackupState(snapshot, { domains: ['memory'] })
    } catch (error) {
      caught = error
    }

    expect(caught).toBeInstanceOf(SyncRollbackError)
    const err = caught as SyncRollbackError
    expect(err.code).toBe('sync_rollback_deferred')
    expect(err.status).toBe('deferred')
    expect(err.appliedCount).toBe(0)
    expect(err.applied).toEqual([])
    expect(err.failed).toEqual([])
    expect(err.deferred).toEqual([
      {
        operation: 'upsert',
        domain: 'memory',
        itemId: 'project:proj-unmapped:note-1',
        status: 'deferred',
        reason: 'unmapped_project',
      },
    ])
    expect(err.retryItems).toEqual(err.deferred)
  })

  it('distinguishes partial completion on a mixed batch and retries only failed/deferred items without reapplying applied ones', async () => {
    const dir = path.join(root, 'rollback-7569-mixed-retry-items')
    await mkdir(dir, { recursive: true })
    const settings = await SettingsStore.load(dir)

    const itemOk = makeMemoryEntry({ layer: 'global', id: 'ok' })
    const itemFail = makeMemoryEntry({ layer: 'global', id: 'fail' })
    const itemDeferred = makeMemoryEntry({
      layer: 'project',
      projectKey: 'proj-1',
      id: 'deferred',
    })
    const extraDeleteOk = makeMemoryEntry({ layer: 'global', id: 'extra-ok' })
    const extraDeleteDeferred = makeMemoryEntry({ layer: 'global', id: 'extra-deferred' })

    const localMemories = new Map<string, HostSyncMemoryEntry>([
      [memoryKey(extraDeleteOk), extraDeleteOk],
      [memoryKey(extraDeleteDeferred), extraDeleteDeferred],
    ])
    const applyCalls: HostSyncApplyRequest[] = []
    let failMode = true

    const agentHost: HostConfigSyncBridge = {
      readSnapshot: async () => ({
        plugins: [],
        customSkills: [],
        botPersonas: [],
        routines: [],
        modelProviders: [],
        memories: [...localMemories.values()],
        projectMetas: [],
        unavailableScopes: [],
        warnings: [],
      }),
      applyChanges: async (request) => {
        applyCalls.push(structuredClone(request))
        const memoryUpsertOutcomes: HostSyncApplyItemOutcome[] = []
        for (const entry of request.memoryUpserts ?? []) {
          const key = memoryKey(entry)
          if (failMode && key === 'global:fail') {
            memoryUpsertOutcomes.push({ status: 'failed', reason: 'disk_error' })
          } else if (failMode && key === 'project:proj-1:deferred') {
            memoryUpsertOutcomes.push({ status: 'deferred', reason: 'unmapped_project' })
          } else {
            localMemories.set(key, structuredClone(entry))
            memoryUpsertOutcomes.push({ status: 'applied' })
          }
        }
        const memoryDeleteOutcomes: HostSyncApplyItemOutcome[] = []
        for (const del of request.memoryDeletes ?? []) {
          const key = memoryKey(del)
          if (failMode && key === 'global:extra-deferred') {
            memoryDeleteOutcomes.push({ status: 'deferred', reason: 'external_memory_backend' })
          } else {
            localMemories.delete(key)
            memoryDeleteOutcomes.push({ status: 'applied' })
          }
        }
        return {
          appliedCustomSkills: [],
          warnings: [],
          outcomes: {
            ...(memoryUpsertOutcomes.length > 0 ? { memoryUpserts: memoryUpsertOutcomes } : {}),
            ...(memoryDeleteOutcomes.length > 0 ? { memoryDeletes: memoryDeleteOutcomes } : {}),
          },
        }
      },
    }

    const adapter = new DesktopLocalSyncAdapter({
      userDataPath: dir,
      settings,
      agentHost,
    })

    const snapshot = emptyExportedState({
      memory: {
        'global:ok': itemOk,
        'global:fail': itemFail,
        'project:proj-1:deferred': itemDeferred,
      },
    })

    // Attempt 1: mixed outcomes (2 applied, 1 failed upsert, 1 deferred upsert, 1 deferred delete).
    let attempt1Err: unknown = null
    try {
      await adapter.restoreBackupState(snapshot, { domains: ['memory'] })
    } catch (error) {
      attempt1Err = error
    }
    expect(attempt1Err).toBeInstanceOf(SyncRollbackError)
    const partial = attempt1Err as SyncRollbackError
    expect(partial.code).toBe('sync_rollback_partial')
    expect(partial.status).toBe('partial')
    expect(partial.appliedCount).toBe(2)
    expect(partial.applied).toEqual([
      { operation: 'upsert', domain: 'memory', itemId: 'global:ok' },
      { operation: 'delete', domain: 'memory', itemId: 'global:extra-ok' },
    ])
    expect(partial.failed).toEqual([
      {
        operation: 'upsert',
        domain: 'memory',
        itemId: 'global:fail',
        status: 'failed',
        reason: 'disk_error',
      },
    ])
    expect(partial.deferred).toEqual([
      {
        operation: 'upsert',
        domain: 'memory',
        itemId: 'project:proj-1:deferred',
        status: 'deferred',
        reason: 'unmapped_project',
      },
      {
        operation: 'delete',
        domain: 'memory',
        itemId: 'global:extra-deferred',
        status: 'deferred',
        reason: 'external_memory_backend',
      },
    ])
    expect(partial.retryItems).toEqual([...partial.failed, ...partial.deferred])

    // Attempt 2: retry explicitly via retryItems once transient failure/deferrals clear.
    failMode = false
    await adapter.restoreBackupState(snapshot, {
      domains: ['memory'],
      retryItems: partial.retryItems,
    })

    expect(applyCalls).toHaveLength(2)
    const retryReq = applyCalls[1]!
    expect((retryReq.memoryUpserts ?? []).map((entry) => memoryKey(entry))).toEqual([
      'global:fail',
      'project:proj-1:deferred',
    ])
    expect((retryReq.memoryDeletes ?? []).map((entry) => memoryKey(entry))).toEqual([
      'global:extra-deferred',
    ])
    expect([...localMemories.keys()].sort()).toEqual([
      'global:fail',
      'global:ok',
      'project:proj-1:deferred',
    ])
  })

  it('skips already-applied items and settings on plain re-invocation after partial cross-domain rollback', async () => {
    const dir = path.join(root, 'rollback-7569-plain-retry')
    await mkdir(dir, { recursive: true })
    const settings = await SettingsStore.load(dir)
    settings.update({ appearance: { theme: 'dark' } })

    const itemOk = makeMemoryEntry({ layer: 'global', id: 'ok' })
    const itemFail = makeMemoryEntry({ layer: 'global', id: 'fail' })
    const localMemories = new Map<string, HostSyncMemoryEntry>()
    let failSecond = true

    const agentHost: HostConfigSyncBridge = {
      readSnapshot: async () => ({
        plugins: [],
        customSkills: [],
        botPersonas: [],
        routines: [],
        modelProviders: [],
        memories: [...localMemories.values()],
        projectMetas: [],
        unavailableScopes: [],
        warnings: [],
      }),
      applyChanges: async (request) => {
        const memoryUpserts: HostSyncApplyItemOutcome[] = []
        for (const entry of request.memoryUpserts ?? []) {
          const key = memoryKey(entry)
          if (failSecond && key === 'global:fail') {
            memoryUpserts.push({ status: 'failed', reason: 'agent_host_unavailable' })
          } else {
            localMemories.set(key, structuredClone(entry))
            memoryUpserts.push({ status: 'applied' })
          }
        }
        return {
          appliedCustomSkills: [],
          warnings: [],
          outcomes: { memoryUpserts },
        }
      },
    }

    const adapter = new DesktopLocalSyncAdapter({
      userDataPath: dir,
      settings,
      agentHost,
    })

    const capturedBatches: SyncApplyBatch[] = []
    const origApply = adapter.applyRemoteChanges.bind(adapter)
    const applySpy = vi.spyOn(adapter, 'applyRemoteChanges').mockImplementation(async (batch) => {
      capturedBatches.push(structuredClone(batch))
      return origApply(batch)
    })

    try {
      const snapshot = emptyExportedState({
        settings: { 'appearance.theme': 'light' },
        'commands-roles': {
          'command:deploy': {
            kind: 'command',
            id: 'deploy',
            name: 'deploy',
            content: '# Deploy\n',
          },
        },
        memory: {
          'global:ok': itemOk,
          'global:fail': itemFail,
        },
      })

      // Attempt 1: settings, implicit-outcome command upsert, and global:ok apply; global:fail fails.
      let attempt1Err: unknown = null
      try {
        await adapter.restoreBackupState(snapshot, {
          domains: ['settings', 'commands-roles', 'memory'],
        })
      } catch (error) {
        attempt1Err = error
      }
      expect(attempt1Err).toBeInstanceOf(SyncRollbackError)
      const partial = attempt1Err as SyncRollbackError
      expect(partial.status).toBe('partial')
      // 1 setting key + 1 commands-roles upsert + 1 memory upsert = 3 applied.
      expect(partial.appliedCount).toBe(3)
      expect(partial.applied).toEqual([
        { operation: 'upsert', domain: 'commands-roles', itemId: 'command:deploy' },
        { operation: 'upsert', domain: 'memory', itemId: 'global:ok' },
      ])
      expect(partial.failed).toEqual([
        {
          operation: 'upsert',
          domain: 'memory',
          itemId: 'global:fail',
          status: 'failed',
          reason: 'agent_host_unavailable',
        },
      ])

      // Attempt 2: plain retry without retryItems skips already-matching settings, command, and global:ok.
      failSecond = false
      await adapter.restoreBackupState(snapshot, {
        domains: ['settings', 'commands-roles', 'memory'],
      })

      expect(capturedBatches).toHaveLength(2)
      expect(capturedBatches[1]!.settings).toEqual({})
      expect(capturedBatches[1]!.deletes).toEqual([])
      expect(capturedBatches[1]!.upserts.map((u) => `${u.domain}/${u.itemId}`)).toEqual([
        'memory/global:fail',
      ])
      expect(settings.get().appearance.theme).toBe('light')
      expect([...localMemories.keys()].sort()).toEqual(['global:fail', 'global:ok'])
    } finally {
      applySpy.mockRestore()
    }
  })

  it('re-attempts explicit retry deletes and keeps failing if the host is still unavailable', async () => {
    const dir = path.join(root, 'rollback-7569-retry-delete-unavailable')
    await mkdir(dir, { recursive: true })
    const settings = await SettingsStore.load(dir)

    const extraItem = makeMemoryEntry({ layer: 'global', id: 'extra' })
    const localMemories = new Map<string, HostSyncMemoryEntry>([[memoryKey(extraItem), extraItem]])
    let readAvailable = true
    let applyAvailable = false

    const agentHost: HostConfigSyncBridge = {
      readSnapshot: async () =>
        readAvailable
          ? {
              plugins: [],
              customSkills: [],
              botPersonas: [],
              routines: [],
              modelProviders: [],
              memories: [...localMemories.values()],
              projectMetas: [],
              unavailableScopes: [],
              warnings: [],
            }
          : null,
      applyChanges: async (request) => {
        if (!applyAvailable) return null
        const memoryDeletes: HostSyncApplyItemOutcome[] = []
        for (const del of request.memoryDeletes ?? []) {
          localMemories.delete(memoryKey(del))
          memoryDeletes.push({ status: 'applied' })
        }
        return {
          appliedCustomSkills: [],
          warnings: [],
          outcomes: { memoryDeletes },
        }
      },
    }

    const adapter = new DesktopLocalSyncAdapter({
      userDataPath: dir,
      settings,
      agentHost,
    })
    const emptySnapshot = emptyExportedState({ memory: {} })

    // Attempt 1: read succeeds, delete fails because applyChanges returns null.
    let err1: unknown = null
    try {
      await adapter.restoreBackupState(emptySnapshot, { domains: ['memory'] })
    } catch (error) {
      err1 = error
    }
    expect(err1).toBeInstanceOf(SyncRollbackError)
    const firstFailure = err1 as SyncRollbackError
    expect(firstFailure.status).toBe('failed')
    expect(firstFailure.retryItems).toEqual([
      {
        operation: 'delete',
        domain: 'memory',
        itemId: 'global:extra',
        status: 'failed',
        reason: 'agent_host_unavailable',
      },
    ])

    // Attempt 2: both readSnapshot and applyChanges are now unavailable; retrying must still fail.
    readAvailable = false
    let err2: unknown = null
    try {
      await adapter.restoreBackupState(emptySnapshot, {
        domains: ['memory'],
        retryItems: firstFailure.retryItems,
      })
    } catch (error) {
      err2 = error
    }
    expect(err2).toBeInstanceOf(SyncRollbackError)
    expect((err2 as SyncRollbackError).status).toBe('failed')
    expect((err2 as SyncRollbackError).failed).toEqual(firstFailure.retryItems)

    // Attempt 3: host recovers and explicit retry deletes global:extra cleanly.
    readAvailable = true
    applyAvailable = true
    await adapter.restoreBackupState(emptySnapshot, {
      domains: ['memory'],
      retryItems: firstFailure.retryItems,
    })
    expect(localMemories.size).toBe(0)
  })

  it('end-to-end via ConfigSyncManager: rollback rejects on partial failure with snapshot metadata and retries without reapplying applied items', async () => {
    const dirA = path.join(root, 'e2e-7569-a')
    const dirB = path.join(root, 'e2e-7569-b')
    await mkdir(dirA, { recursive: true })
    await mkdir(dirB, { recursive: true })

    const vault = new FakeSyncVaultServer()
    const settingsA = await SettingsStore.load(dirA)
    const settingsB = await SettingsStore.load(dirB)

    const memOkV1 = makeMemoryEntry({ layer: 'global', id: 'ok', body: 'ok-v1', updatedAt: 100 })
    const memRetryV1 = makeMemoryEntry({
      layer: 'global',
      id: 'retry',
      body: 'retry-v1',
      updatedAt: 100,
    })
    const memOkV2 = makeMemoryEntry({ layer: 'global', id: 'ok', body: 'ok-v2', updatedAt: 200 })
    const memRetryV2 = makeMemoryEntry({
      layer: 'global',
      id: 'retry',
      body: 'retry-v2',
      updatedAt: 200,
    })

    const memoriesA = new Map<string, HostSyncMemoryEntry>([
      ['global:ok', structuredClone(memOkV1)],
      ['global:retry', structuredClone(memRetryV1)],
    ])
    const memoriesB = new Map<string, HostSyncMemoryEntry>()
    const bApplyRequests: HostSyncApplyRequest[] = []
    let failRetryItemOnB = false

    const makeMemoryHost = (
      store: Map<string, HostSyncMemoryEntry>,
      opts?: { record?: HostSyncApplyRequest[]; shouldFailRetry?: () => boolean },
    ): HostConfigSyncBridge => ({
      readSnapshot: async () => ({
        plugins: [],
        customSkills: [],
        botPersonas: [],
        routines: [],
        modelProviders: [],
        memories: [...store.values()],
        projectMetas: [],
        unavailableScopes: [],
        warnings: [],
      }),
      applyChanges: async (request) => {
        opts?.record?.push(structuredClone(request))
        const memoryUpserts: HostSyncApplyItemOutcome[] = []
        for (const entry of request.memoryUpserts ?? []) {
          const key = memoryKey(entry)
          if (opts?.shouldFailRetry?.() && key === 'global:retry') {
            memoryUpserts.push({ status: 'failed', reason: 'agent_host_unavailable' })
          } else {
            store.set(key, structuredClone(entry))
            memoryUpserts.push({ status: 'applied' })
          }
        }
        const memoryDeletes: HostSyncApplyItemOutcome[] = []
        for (const del of request.memoryDeletes ?? []) {
          store.delete(memoryKey(del))
          memoryDeletes.push({ status: 'applied' })
        }
        return {
          appliedCustomSkills: [],
          warnings: [],
          outcomes: {
            ...(memoryUpserts.length > 0 ? { memoryUpserts } : {}),
            ...(memoryDeletes.length > 0 ? { memoryDeletes } : {}),
          },
        }
      },
    })

    let clock = 1_700_000_000_000
    const nextClock = () => (clock += 1_000)

    const managerA = new ConfigSyncManager({
      accountId: 'acc-e2e-7569',
      deviceId: 'desktop-a-7569',
      dataDir: path.join(dirA, 'sync'),
      keyStore: new InMemorySyncKeyStore(),
      backend: vault,
      adapter: new DesktopLocalSyncAdapter({
        userDataPath: dirA,
        settings: settingsA,
        agentHost: makeMemoryHost(memoriesA),
      }),
      enabledDomains: ['memory'],
      requireExecutableGate: false,
      now: nextClock,
    })
    const managerB = new ConfigSyncManager({
      accountId: 'acc-e2e-7569',
      deviceId: 'desktop-b-7569',
      dataDir: path.join(dirB, 'sync'),
      keyStore: new InMemorySyncKeyStore(),
      backend: vault,
      adapter: new DesktopLocalSyncAdapter({
        userDataPath: dirB,
        settings: settingsB,
        agentHost: makeMemoryHost(memoriesB, {
          record: bApplyRequests,
          shouldFailRetry: () => failRetryItemOnB,
        }),
      }),
      enabledDomains: ['memory'],
      requireExecutableGate: false,
      now: nextClock,
    })

    const { recoveryCode } = await managerA.initializeNewKey()
    await managerB.importRecoveryCode(recoveryCode)

    // Baseline sync: both devices hold ok-v1 and retry-v1.
    expect((await managerA.sync()).status).toBe('ok')
    expect((await managerB.sync()).status).toBe('ok')
    expect(memoriesB.get('global:ok')?.body).toBe('ok-v1')
    expect(memoriesB.get('global:retry')?.body).toBe('retry-v1')

    // Device A updates both memories to v2; Device B pulls and creates a v1 pre-sync backup.
    memoriesA.set('global:ok', structuredClone(memOkV2))
    memoriesA.set('global:retry', structuredClone(memRetryV2))
    expect((await managerA.sync()).status).toBe('ok')
    const pullV2 = await managerB.sync()
    expect(pullV2.status).toBe('ok')
    expect(pullV2.backupCreated).not.toBeNull()
    expect(memoriesB.get('global:ok')?.body).toBe('ok-v2')
    expect(memoriesB.get('global:retry')?.body).toBe('retry-v2')

    const snapshotId = pullV2.backupCreated!.id
    bApplyRequests.length = 0

    // Rollback Attempt 1: global:ok reverts to v1, global:retry fails -> rejects with SyncRollbackError.
    failRetryItemOnB = true
    let rollbackErr: unknown = null
    try {
      await managerB.rollback(snapshotId)
    } catch (error) {
      rollbackErr = error
    }
    expect(rollbackErr).toBeInstanceOf(SyncRollbackError)
    const partial = rollbackErr as SyncRollbackError
    expect(partial.status).toBe('partial')
    expect(partial.snapshot?.id).toBe(snapshotId)
    expect(partial.appliedCount).toBe(1)
    expect(partial.applied).toEqual([
      { operation: 'upsert', domain: 'memory', itemId: 'global:ok' },
    ])
    expect(partial.failed).toEqual([
      {
        operation: 'upsert',
        domain: 'memory',
        itemId: 'global:retry',
        status: 'failed',
        reason: 'agent_host_unavailable',
      },
    ])
    expect(partial.retryItems).toEqual(partial.failed)
    expect(memoriesB.get('global:ok')?.body).toBe('ok-v1')
    expect(memoriesB.get('global:retry')?.body).toBe('retry-v2')

    // Rollback Attempt 2: retry only failed items via managerB.rollback(snapshotId, { retryItems }).
    failRetryItemOnB = false
    const rolledSnapshot = await managerB.rollback(snapshotId, { retryItems: partial.retryItems })
    expect(rolledSnapshot.id).toBe(snapshotId)
    expect(bApplyRequests).toHaveLength(2)
    expect((bApplyRequests[1]!.memoryUpserts ?? []).map((entry) => memoryKey(entry))).toEqual([
      'global:retry',
    ])
    expect(memoriesB.get('global:ok')?.body).toBe('ok-v1')
    expect(memoriesB.get('global:retry')?.body).toBe('retry-v1')
  })
})

describe('SSH credential isolation during restore', () => {
  it('protects unavailable stores and exposes only a redacted retry message', async () => {
    const settings = await SettingsStore.load(root)
    const file = sshSecretsFile(root)
    const encrypted = JSON.stringify({
      version: 1,
      encrypted: true,
      plainText: false,
      payload: 'eA==',
    })
    await writeFile(file, encrypted)
    const sshSecrets = await SshSecretsStore.load({
      file,
      cipher: null,
      changed: () => {},
      log: testLogger,
    })
    const adapter = new DesktopLocalSyncAdapter({ userDataPath: root, settings, sshSecrets })
    expect((await adapter.readLocalInput()).unavailableScopes).toContain('secrets.ssh')
    const snapshot = exportPortableWorkspace({
      secretsVault: { sshSecrets: { 'private-id': { password: 'test-only' } } },
    })
    const restore = adapter.restoreBackupState(snapshot, { domains: ['secrets'] })
    await expect(restore).rejects.toMatchObject({ status: 'deferred' })
    await expect(restore).rejects.not.toThrow(/test-only|private-id/)
    expect(await readFile(file, 'utf8')).toBe(encrypted)
  })
})
