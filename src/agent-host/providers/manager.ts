import { buildAcpProviderLaunch } from './acp-launch'
import { createPrivateRun, privateRunsFolder } from './private-run'
import { prepareAcpProvider } from './acp-provider'
import { ProviderBridge } from './bridge'
import { validateBaseUrl, validateSecretToken, sanitizeCustomHeaders } from './backup'
import { buildProviderAuthHeaders, inferenceEndpointUrl } from './probe'
import { proxyFetch } from '../proxy-fetch'
// 协调按智能体维度的纯静态模型服务商绑定、终端配置直写（自动加密备份）、只读配置发现与导入、
// OpenCode 进程级 `OPENCODE_CONFIG_CONTENT` 注入镜像，以及会话静态直连启动参数装配。

import os from 'node:os'
import path from 'node:path'
import type {
  AgentDefaultProviderChoice,
  AgentProviderBinding,
  AgentProviderBindingUpdateInput,
  AgentProviderSelectionInput,
  AgentProvidersConfig,
  DiscoveredConfigProvider,
  ProviderModelsRenamed,
} from '@shared/agent-providers'
import {
  buildProviderEffortOption,
  decodeProviderModelChoice,
  isCustomAcpHarness,
  usesPrivateAcp,
  renamedModelId,
  resolveProviderRoute,
  supportsModelProviders,
} from '@shared/agent-providers'
import type { Platform } from '@shared/platform'
import type { ModelProvider, ProviderProtocol } from '@shared/providers'
import type { AgentId, HarnessId } from '@shared/thread'
import { ProtocolConversionError, type ProtocolBridgeSupervisor } from '../bridge'
import type { SealedConfigBackups, SealedConfigBackupSummary } from '../config-backup'
import { AgentRequestError } from '../connection'
import { getEnv, type Env } from '../find-command'
import type { ModelPick } from '../outline-titles'
import {
  buildOpenCodeProviderEntry,
  buildSessionProviderLaunch,
  clearTerminalProviderConfig,
  discoverConfigProviders,
  inspectClaudeNativeEndpoint,
  inspectCodexManagedProvider,
  mergeOpenCodeConfigContent,
  resolveBindingContextWindow,
  resolveRequiredProviderRoute,
  scanDiscoveredProvidersWithSecrets,
  writeTerminalProviderConfig,
  type ClaudeNativeEndpointInfo,
  type SessionProviderLaunchSpec,
  type TerminalConfigContext,
} from './adapters'
import { managedProviderKey, validateModelId } from './backup'
import { geminiProviderHome } from './gemini-home'
import type { ProviderLibraryPort } from './port'

export interface AgentContextResolver {
  harnessOf(agentId: AgentId): HarnessId | null
  nameOf(agentId: AgentId): string
  envOf(agentId: AgentId): Env
  configDirOf(agentId: AgentId): string | null
  listAgentIds(): AgentId[]
}

export interface AgentProvidersPersistence {
  read(agentId: AgentId): AgentProvidersConfig
  write(agentId: AgentId, config: AgentProvidersConfig): Promise<void>
  readAll(): Partial<Record<AgentId, AgentProvidersConfig>>
}

export interface AgentProviderManagerDeps {
  agents: AgentContextResolver
  persistence: AgentProvidersPersistence
  platform: Platform
  home?: string
  port: ProviderLibraryPort
  backups: SealedConfigBackups
  /** Optional local protocol conversion supervisor; started only when a session needs conversion. */
  bridge?: ProtocolBridgeSupervisor
  /** Kettu's folder for the homes a harness on a provider runs with instead of the user's. */
  harnessHomes?: string
  log?: (level: 'info' | 'warn' | 'error', message: string) => void
  onChange?: (agentId: AgentId, config: AgentProvidersConfig) => void
  /** 当 OpenCode 智能体所需的 `OPENCODE_CONFIG_CONTENT` 镜像发生变化时通知宿主刷新进程环境。 */
  onOpenCodeEnvChanged?: (agentId: AgentId) => void | Promise<void>
  /** Notifies the host when a managed terminal config file (e.g. Codex config.toml) is written or cleared. */
  onTerminalConfigChanged?: (agentId: AgentId, cleared: boolean) => void | Promise<void>
}

/** Resolved session launch parameters (direct upstream or via a per-process protocol bridge lease). */
export interface PreparedSessionProviderLaunch {
  launch: SessionProviderLaunchSpec
  providerId: string
  protocol: ProviderProtocol
  model: string
  converted: boolean
}

interface OpenCodeCachedEntry {
  providerKey: string
  config: Record<string, unknown>
}

interface OpenCodeSessionProviderState {
  activeModel?: string
  dynamicModels: Set<string>
}

function sortRecordKeys<T>(record: Readonly<Record<string, T>>): Record<string, T> {
  const sorted: Record<string, T> = {}
  for (const key of Object.keys(record).sort()) {
    sorted[key] = record[key]!
  }
  return sorted
}

function canonicalizeOpenCodeEntry(entry: OpenCodeCachedEntry): OpenCodeCachedEntry {
  const models =
    typeof entry.config.models === 'object' && entry.config.models !== null
      ? sortRecordKeys(entry.config.models as Record<string, unknown>)
      : entry.config.models
  return {
    providerKey: entry.providerKey,
    config: {
      ...entry.config,
      models,
    },
  }
}

function sortOpenCodeEntries(entries: readonly OpenCodeCachedEntry[]): OpenCodeCachedEntry[] {
  return [...entries].sort((a, b) =>
    a.providerKey < b.providerKey ? -1 : a.providerKey > b.providerKey ? 1 : 0,
  )
}

export class AgentProviderManager {
  private readonly localBridge = new ProviderBridge()
  health() {
    return this.localBridge.health()
  }
  clearHealth() {
    this.localBridge.clearHealth()
  }
  private port: ProviderLibraryPort
  private unsubProviders: (() => void) | null = null
  private readonly changeListeners = new Set<
    (agentId: AgentId, config: AgentProvidersConfig) => void
  >()
  /** 按 OpenCode AgentId 缓存同步的 `OPENCODE_CONFIG_CONTENT` provider 列表，供同步 launchEnv 使用。 */
  private readonly openCodeCache = new Map<AgentId, OpenCodeCachedEntry[]>()
  /** 记录每个 OpenCode AgentId 上一次缓存的序列化摘要，用于检测真实变化。 */
  private readonly openCodeDigest = new Map<AgentId, string>()
  /** Tracks session-selected models per OpenCode agent and provider so refreshes keep verified routes and dynamic models. */
  private readonly openCodeSessionState = new Map<
    AgentId,
    Map<string, OpenCodeSessionProviderState>
  >()
  /** Serializes OpenCode cache refreshes and session upserts per agent to avoid stale overwrites. */
  private readonly openCodeCacheSync = new Map<AgentId, Promise<void>>()

  constructor(private readonly deps: AgentProviderManagerDeps) {
    this.port = deps.port
    this.attachPortListeners()
  }

  /** 替换底层的服务商库端口并重挂变更监听。 */
  setPort(port: ProviderLibraryPort): void {
    this.localBridge.revoke()
    this.unsubProviders?.()
    this.port = port
    this.attachPortListeners()
  }

  /** 订阅某智能体模型服务商绑定/默认选择的变更，返回取消订阅函数。 */
  onChange(listener: (agentId: AgentId, config: AgentProvidersConfig) => void): () => void {
    this.changeListeners.add(listener)
    return () => {
      this.changeListeners.delete(listener)
    }
  }

  dispose(): void {
    this.localBridge.dispose()
    this.unsubProviders?.()
    this.unsubProviders = null
    this.changeListeners.clear()
  }

  private attachPortListeners(): void {
    this.unsubProviders =
      this.port.onProvidersChanged?.(() => {
        void this.refreshOpenCodeCache(true).catch((error: unknown) => {
          this.deps.log?.('warn', `刷新 OpenCode 服务商注入配置失败: ${(error as Error).message}`)
        })
      }) ?? null
  }

  private terminalContext(agentId: AgentId): TerminalConfigContext {
    const harnessId = this.deps.agents.harnessOf(agentId)
    if (!harnessId || !supportsModelProviders(harnessId)) {
      throw new Error(`Model providers are not supported for agent ${agentId}`)
    }
    return {
      agentId,
      harnessId,
      env: this.deps.agents.envOf(agentId),
      platform: this.deps.platform,
      home: this.deps.home,
      configDir: this.deps.agents.configDirOf(agentId),
    }
  }

  getConfig(agentId: AgentId): AgentProvidersConfig {
    return this.deps.persistence.read(agentId)
  }

  /** 检查指定智能体的 Claude Code 原生 settings/环境是否指向非官方端点或配置了 `apiKeyHelper`。 */
  inspectClaudeNativeEndpoint(agentId: AgentId): ClaudeNativeEndpointInfo {
    if (this.deps.agents.harnessOf(agentId) !== 'claude-code') {
      return { customBaseUrl: false, hasApiKeyHelper: false }
    }
    return inspectClaudeNativeEndpoint(this.terminalContext(agentId))
  }

  /** Returns the active Kettu-managed `kettu_*` `model_provider` key in Codex `config.toml`, or null. */
  inspectCodexManagedProvider(agentId: AgentId): string | null {
    if (this.deps.agents.harnessOf(agentId) !== 'codex') return null
    return inspectCodexManagedProvider(this.terminalContext(agentId))
  }

  /**
   * Resolves a Kettu-managed provider matching a Codex `model_provider` key (`kettu_<slug>`),
   * preferring bindings configured on `agentId` before searching the full provider store.
   */
  async findProviderByCodexKey(
    agentId: AgentId,
    modelProviderKey: string,
  ): Promise<{ provider: ModelProvider; binding: AgentProviderBinding | null } | null> {
    const target = modelProviderKey.trim().toLowerCase()
    if (!target.startsWith('kettu_')) return null
    const config = this.getConfig(agentId)
    for (const binding of config.bindings) {
      if (managedProviderKey(binding.providerId) !== target) continue
      const provider = await this.port.getProvider(binding.providerId).catch(() => null)
      if (provider) return { provider, binding }
    }
    const all = await this.port.listProviders().catch(() => [])
    for (const provider of all) {
      if (managedProviderKey(provider.id) === target) {
        return { provider, binding: null }
      }
    }
    return null
  }

  getProvider(providerId: string): Promise<ModelProvider | null> {
    return this.port.getProvider(providerId).catch(() => null)
  }

  async renameProviderModels(change: ProviderModelsRenamed): Promise<void> {
    for (const [agentId, providers] of this.openCodeSessionState) {
      if (!providers.has(change.providerId)) continue
      await this.runOpenCodeCacheTask(agentId, async () => {
        const state = providers.get(change.providerId)
        if (!state) return
        if (state.activeModel) state.activeModel = renamedModelId(state.activeModel, change)
        state.dynamicModels = new Set(
          [...state.dynamicModels].map((id) => renamedModelId(id, change)),
        )
      })
    }
    for (const agentId of Object.keys(this.deps.persistence.readAll()) as AgentId[]) {
      await this.runConfigMutation(agentId, async () => {
        const current = this.getConfig(agentId)
        const next = structuredClone(current)
        let changed = false
        for (const binding of next.bindings) {
          if (binding.providerId !== change.providerId) continue
          for (const key of ['mainModel', 'fastModel', 'subagentModel'] as const) {
            const id = binding[key]
            if (!id || !Object.hasOwn(change.models, id)) continue
            binding[key] = change.models[id]!
            changed = true
          }
        }
        const choice = next.defaultSelection
        if (
          choice?.kind === 'provider' &&
          choice.providerId === change.providerId &&
          choice.model
        ) {
          const model = renamedModelId(choice.model, change)
          if (model !== choice.model) {
            choice.model = model
            changed = true
          }
        }
        if (changed) await this.saveConfig(agentId, next)
      })
    }
  }

  private async saveConfig(agentId: AgentId, next: AgentProvidersConfig): Promise<void> {
    await this.deps.persistence.write(agentId, next)
    if (this.deps.agents.harnessOf(agentId) === 'opencode') {
      await this.refreshOpenCodeCacheForAgent(agentId, true)
    }
    this.deps.onChange?.(agentId, next)
    for (const listener of this.changeListeners) {
      listener(agentId, next)
    }
  }

  /**
   * 为启动中的智能体进程附加服务商环境（当前用于将绑定给 OpenCode 的 Tutti 服务商
   * 无损合并至 `OPENCODE_CONFIG_CONTENT`，与技能目录注入和平共存）。
   */
  launchEnv(agentId: AgentId, env: Env): Env {
    if (this.deps.agents.harnessOf(agentId) !== 'opencode') return env
    const entries = this.openCodeCache.get(agentId)
    if (!entries || entries.length === 0) return env
    return {
      ...env,
      OPENCODE_CONFIG_CONTENT: mergeOpenCodeConfigContent(env.OPENCODE_CONFIG_CONTENT, entries),
    }
  }

  /** 启动完成或服务商库变动后全量刷新所有 OpenCode 智能体的注入镜像。 */
  async refreshOpenCodeCache(notify = false): Promise<void> {
    for (const agentId of this.deps.agents.listAgentIds()) {
      if (this.deps.agents.harnessOf(agentId) !== 'opencode') continue
      await this.refreshOpenCodeCacheForAgent(agentId, notify)
    }
  }

  private runOpenCodeCacheTask(agentId: AgentId, task: () => Promise<void>): Promise<void> {
    const previous = this.openCodeCacheSync.get(agentId) ?? Promise.resolve()
    const run = previous
      .catch(() => {})
      .then(task)
      .finally(() => {
        if (this.openCodeCacheSync.get(agentId) === run) {
          this.openCodeCacheSync.delete(agentId)
        }
      })
    this.openCodeCacheSync.set(agentId, run)
    return run
  }

  private recordOpenCodeSessionModel(agentId: AgentId, providerId: string, model: string): void {
    const trimmed = model.trim()
    let byProvider = this.openCodeSessionState.get(agentId)
    if (!byProvider) {
      byProvider = new Map()
      this.openCodeSessionState.set(agentId, byProvider)
    }
    let state = byProvider.get(providerId)
    if (!state) {
      state = { dynamicModels: new Set() }
      byProvider.set(providerId, state)
    }
    if (trimmed) {
      state.activeModel = trimmed
      state.dynamicModels.add(trimmed)
    }
  }

  private clearOpenCodeSessionProvider(agentId: AgentId, providerId: string): void {
    const byProvider = this.openCodeSessionState.get(agentId)
    if (!byProvider) return
    byProvider.delete(providerId)
    if (byProvider.size === 0) {
      this.openCodeSessionState.delete(agentId)
    }
  }

  private resolveBindingDefaultModel(
    provider: ModelProvider,
    binding: Pick<AgentProviderBinding, 'mainModel'>,
  ): string {
    return (
      binding.mainModel?.trim() ||
      provider.models.find((m) => m.enabled && !m.missingUpstream)?.id ||
      provider.models.find((m) => !m.missingUpstream)?.id ||
      provider.models[0]?.id ||
      ''
    )
  }
  private clearOpenCodeSessionActiveModel(agentId: AgentId, providerId: string): void {
    const state = this.openCodeSessionState.get(agentId)?.get(providerId)
    if (state) {
      state.activeModel = undefined
    }
  }

  private resolveOpenCodeDirectRoute(
    provider: ModelProvider,
    binding: AgentProviderBinding,
    preferredModel?: string,
    defaultSelectionModel?: string,
  ): { model: string; protocol: ProviderProtocol; baseUrl: string } | null {
    const tried = new Set<string>()
    const attempt = (
      modelId: string | null | undefined,
    ): { model: string; protocol: ProviderProtocol; baseUrl: string } | null => {
      const trimmed = modelId?.trim() ?? ''
      if (!trimmed || tried.has(trimmed)) return null
      tried.add(trimmed)
      const modelMeta = provider.models.find((m) => m.id === trimmed) ?? null
      let route: ReturnType<typeof resolveRequiredProviderRoute>
      try {
        route = resolveRequiredProviderRoute('opencode', provider, binding, modelMeta)
      } catch {
        return null
      }
      if (route.kind !== 'direct') return null
      const baseUrl = provider.endpoints[route.protocol]
      if (!baseUrl) return null
      return { model: trimmed, protocol: route.protocol, baseUrl }
    }

    const fromPreferred = attempt(preferredModel)
    if (fromPreferred) return fromPreferred

    const fromDefaultSelection = attempt(defaultSelectionModel)
    if (fromDefaultSelection) return fromDefaultSelection

    const fromBinding = attempt(this.resolveBindingDefaultModel(provider, binding))
    if (fromBinding) return fromBinding

    const orderedModels = [
      ...provider.models.filter((m) => m.enabled && !m.missingUpstream),
      ...provider.models.filter((m) => !m.enabled && !m.missingUpstream),
      ...provider.models.filter((m) => m.missingUpstream),
    ]
    for (const model of orderedModels) {
      const hit = attempt(model.id)
      if (hit) return hit
    }

    return null
  }

  private async buildRefreshedOpenCodeEntry(
    provider: ModelProvider,
    binding: AgentProviderBinding,
    sessionState?: OpenCodeSessionProviderState,
    defaultSelectionModel?: string,
  ): Promise<OpenCodeCachedEntry | null> {
    const resolved = this.resolveOpenCodeDirectRoute(
      provider,
      binding,
      sessionState?.activeModel,
      defaultSelectionModel,
    )
    if (!resolved) return null
    const apiKey = await this.port.readProviderKey(provider.id).catch(() => null)
    if (!provider.isLocal && provider.authKind !== 'none' && !apiKey) return null
    try {
      const built = buildOpenCodeProviderEntry({
        provider,
        binding,
        protocol: resolved.protocol,
        baseUrl: resolved.baseUrl,
        apiKey,
        model: resolved.model,
      })
      const builtModels =
        typeof built.config.models === 'object' && built.config.models !== null
          ? { ...(built.config.models as Record<string, unknown>) }
          : {}
      const extraModels = new Set<string>()
      const bindingMainModel = binding.mainModel?.trim()
      if (bindingMainModel) extraModels.add(bindingMainModel)
      if (sessionState) {
        for (const modelId of sessionState.dynamicModels) {
          extraModels.add(modelId)
        }
      }
      for (const modelId of extraModels) {
        let validId: string
        try {
          validId = validateModelId(modelId)
        } catch {
          continue
        }
        if (builtModels[validId]) continue
        const contextWindow = resolveBindingContextWindow(provider, binding, validId)
        builtModels[validId] = {
          name: validId,
          ...(contextWindow ? { limit: { context: contextWindow } } : {}),
        }
      }
      return canonicalizeOpenCodeEntry({
        providerKey: built.providerKey,
        config: {
          ...built.config,
          models: builtModels,
        },
      })
    } catch {
      // Ignore individual invalid entries so other healthy providers on the agent keep working.
      return null
    }
  }

  private refreshOpenCodeCacheForAgent(agentId: AgentId, notify: boolean): Promise<void> {
    return this.runOpenCodeCacheTask(agentId, () =>
      this.runRefreshOpenCodeCacheForAgent(agentId, notify),
    )
  }

  private async runRefreshOpenCodeCacheForAgent(agentId: AgentId, notify: boolean): Promise<void> {
    const config = this.getConfig(agentId)
    const sessionByProvider = this.openCodeSessionState.get(agentId)
    const entries: OpenCodeCachedEntry[] = []
    const handledProviderIds = new Set<string>()

    for (const binding of config.bindings) {
      handledProviderIds.add(binding.providerId)
      const provider = await this.port.getProvider(binding.providerId).catch(() => null)
      if (!provider) continue
      const defaultSelectionModel =
        config.defaultSelection?.kind === 'provider' &&
        config.defaultSelection.providerId === binding.providerId
          ? config.defaultSelection.model?.trim() || undefined
          : undefined
      const entry = await this.buildRefreshedOpenCodeEntry(
        provider,
        binding,
        sessionByProvider?.get(binding.providerId),
        defaultSelectionModel,
      )
      if (entry) entries.push(entry)
    }

    if (sessionByProvider) {
      for (const [providerId, sessionState] of [...sessionByProvider.entries()]) {
        if (handledProviderIds.has(providerId)) continue
        const provider = await this.port.getProvider(providerId).catch(() => null)
        if (!provider) {
          this.clearOpenCodeSessionProvider(agentId, providerId)
          continue
        }
        const syntheticBinding: AgentProviderBinding = {
          providerId,
          mainModel: sessionState.activeModel ?? '',
        }
        const entry = await this.buildRefreshedOpenCodeEntry(
          provider,
          syntheticBinding,
          sessionState,
        )
        if (entry) entries.push(entry)
      }
    }

    const sortedEntries = sortOpenCodeEntries(entries)
    const digest = JSON.stringify(sortedEntries)
    const prev = this.openCodeDigest.get(agentId)
    this.openCodeCache.set(agentId, sortedEntries)
    this.openCodeDigest.set(agentId, digest)
    if (notify && prev !== undefined && prev !== digest) {
      await this.deps.onOpenCodeEnvChanged?.(agentId)
    }
  }

  /**
   * Upserts a single managed OpenCode provider entry into `openCodeCache` and notifies
   * `onOpenCodeEnvChanged` whenever the serialized config digest changes so the host restarts
   * any stale OpenCode server with the updated `OPENCODE_CONFIG_CONTENT`.
   */
  private upsertOpenCodeEntry(
    agentId: AgentId,
    entry: OpenCodeCachedEntry,
    session?: { providerId: string; model: string },
  ): Promise<void> {
    return this.runOpenCodeCacheTask(agentId, async () => {
      if (session) {
        this.recordOpenCodeSessionModel(agentId, session.providerId, session.model)
      }
      await this.applyUpsertOpenCodeEntry(agentId, entry)
    })
  }

  private async applyUpsertOpenCodeEntry(
    agentId: AgentId,
    entry: OpenCodeCachedEntry,
  ): Promise<void> {
    const currentEntries = this.openCodeCache.get(agentId) ?? []
    const existingIdx = currentEntries.findIndex((e) => e.providerKey === entry.providerKey)
    let nextEntry = canonicalizeOpenCodeEntry(entry)
    if (existingIdx >= 0) {
      const existing = currentEntries[existingIdx]!
      const existingModels =
        typeof existing.config.models === 'object' && existing.config.models !== null
          ? (existing.config.models as Record<string, unknown>)
          : {}
      const incomingModels =
        typeof entry.config.models === 'object' && entry.config.models !== null
          ? (entry.config.models as Record<string, unknown>)
          : {}
      nextEntry = canonicalizeOpenCodeEntry({
        providerKey: entry.providerKey,
        config: {
          ...existing.config,
          ...entry.config,
          models: { ...existingModels, ...incomingModels },
        },
      })
    }
    const nextEntries = sortOpenCodeEntries(
      existingIdx >= 0
        ? currentEntries.map((e, i) => (i === existingIdx ? nextEntry : e))
        : [...currentEntries, nextEntry],
    )
    const digest = JSON.stringify(nextEntries)
    const prev = this.openCodeDigest.get(agentId)
    this.openCodeCache.set(agentId, nextEntries)
    this.openCodeDigest.set(agentId, digest)
    if (prev !== digest) {
      await this.deps.onOpenCodeEnvChanged?.(agentId)
    }
  }

  /**
   * Ensures `openCodeCache` contains an up-to-date `OPENCODE_CONFIG_CONTENT` entry for the given
   * session provider before `agents.ensureReady(agentId)` spawns or reuses the OpenCode server.
   */
  async ensureOpenCodeProviderCached(
    agentId: AgentId,
    selected: { providerId: string; model?: string } | null | undefined,
  ): Promise<void> {
    if (!selected || this.deps.agents.harnessOf(agentId) !== 'opencode') return
    await this.runOpenCodeCacheTask(agentId, async () => {
      try {
        const provider = await this.port.getProvider(selected.providerId)
        if (!provider) return
        const config = this.getConfig(agentId)
        const binding: AgentProviderBinding = config.bindings.find(
          (b) => b.providerId === selected.providerId,
        ) ?? {
          providerId: selected.providerId,
          mainModel: selected.model ?? '',
        }
        const explicitModel = selected.model?.trim() ?? ''
        let resolvedModel: string
        let protocol: ProviderProtocol
        let endpoint: string
        if (explicitModel) {
          const modelMeta = provider.models.find((m) => m.id === explicitModel) ?? null
          const route = resolveRequiredProviderRoute('opencode', provider, binding, modelMeta)
          if (route.kind !== 'direct') return
          const url = provider.endpoints[route.protocol]
          if (!url) return
          resolvedModel = explicitModel
          protocol = route.protocol
          endpoint = url
        } else {
          const defaultSelectionModel =
            config.defaultSelection?.kind === 'provider' &&
            config.defaultSelection.providerId === binding.providerId
              ? config.defaultSelection.model?.trim() || undefined
              : undefined
          const resolved = this.resolveOpenCodeDirectRoute(
            provider,
            binding,
            undefined,
            defaultSelectionModel,
          )
          if (!resolved) return
          resolvedModel = resolved.model
          protocol = resolved.protocol
          endpoint = resolved.baseUrl
        }
        const apiKey = await this.port.readProviderKey(provider.id)
        if (!provider.isLocal && provider.authKind !== 'none' && !apiKey) return
        const built = buildOpenCodeProviderEntry({
          provider,
          binding,
          protocol,
          baseUrl: endpoint,
          apiKey,
          model: resolvedModel,
        })
        this.recordOpenCodeSessionModel(agentId, provider.id, resolvedModel)
        await this.applyUpsertOpenCodeEntry(agentId, {
          providerKey: built.providerKey,
          config: built.config,
        })
      } catch {
        // Any invalid or missing provider error will be surfaced by prepareSessionLaunch.
      }
    })
  }

  private readonly configMutations = new Map<AgentId, Promise<void>>()
  private runConfigMutation<T>(agentId: AgentId, task: () => Promise<T>): Promise<T> {
    const previous = this.configMutations.get(agentId) ?? Promise.resolve()
    const run = previous.then(task, task)
    const tracked = run
      .then(
        () => {},
        () => {},
      )
      .finally(() => {
        if (this.configMutations.get(agentId) === tracked) {
          this.configMutations.delete(agentId)
        }
      })
    this.configMutations.set(agentId, tracked)
    return run
  }

  /**
   * 替换智能体绑定的服务商集合；既有绑定保留模型与终端配置，被移出的服务商自动清理终端配置。
   */
  setSelectedProviders(
    agentId: AgentId,
    selections: readonly AgentProviderSelectionInput[],
  ): Promise<AgentProvidersConfig> {
    return this.runConfigMutation(agentId, () =>
      this.applySetSelectedProviders(agentId, selections),
    )
  }

  private async applySetSelectedProviders(
    agentId: AgentId,
    selections: readonly AgentProviderSelectionInput[],
  ): Promise<AgentProvidersConfig> {
    const ctx = this.terminalContext(agentId)
    const current = this.getConfig(agentId)
    const byId = new Map(current.bindings.map((b) => [b.providerId, b]))
    const nextIds = new Set(selections.map((s) => s.providerId))

    const removedProviderIds: string[] = []
    for (const removed of current.bindings) {
      if (nextIds.has(removed.providerId)) continue
      removedProviderIds.push(removed.providerId)
      await this.disableTerminalForBinding(ctx, removed)
    }

    const nextBindings: AgentProviderBinding[] = []
    const mainModelChangedIds: string[] = []
    for (const sel of selections) {
      const provider = await this.port.getProvider(sel.providerId)
      if (!provider) continue
      // Verify the provider is reachable directly or via protocol conversion for this harness.
      const routeWithConvert = resolveRequiredProviderRoute(ctx.harnessId, provider, {
        convert: true,
      })
      const prev = byId.get(sel.providerId)
      if (routeWithConvert.kind !== 'direct' && prev?.terminal?.enabled) {
        await this.disableTerminalForBinding(ctx, prev)
      }
      const fallbackModel =
        provider.models.find((m) => m.enabled)?.id ?? provider.models[0]?.id ?? ''
      const mainModel = sel.mainModel?.trim() || prev?.mainModel || fallbackModel
      if (sel.mainModel !== undefined && mainModel !== (prev?.mainModel ?? '')) {
        mainModelChangedIds.push(sel.providerId)
      }
      const nextConvert = sel.convert !== undefined ? sel.convert : prev?.convert
      nextBindings.push({
        providerId: sel.providerId,
        ...(mainModel ? { mainModel } : {}),
        ...(sel.fastModel !== undefined
          ? { fastModel: sel.fastModel }
          : prev?.fastModel !== undefined
            ? { fastModel: prev.fastModel }
            : {}),
        ...(sel.subagentModel !== undefined
          ? { subagentModel: sel.subagentModel }
          : prev?.subagentModel !== undefined
            ? { subagentModel: prev.subagentModel }
            : {}),
        ...(sel.contextWindow !== undefined
          ? { contextWindow: sel.contextWindow }
          : prev?.contextWindow !== undefined
            ? { contextWindow: prev.contextWindow }
            : {}),
        ...(prev?.terminal && routeWithConvert.kind === 'direct'
          ? { terminal: prev.terminal }
          : {}),
        ...(typeof nextConvert === 'boolean' ? { convert: nextConvert } : {}),
      })
    }

    let defaultSelection = current.defaultSelection ?? null
    if (defaultSelection?.kind === 'provider') {
      const defaultProviderId = defaultSelection.providerId
      if (!nextIds.has(defaultProviderId)) {
        defaultSelection = null
      } else {
        const matchedSel = selections.find((s) => s.providerId === defaultProviderId)
        if (matchedSel && matchedSel.mainModel !== undefined) {
          const updatedMain = nextBindings.find(
            (b) => b.providerId === defaultProviderId,
          )?.mainModel
          defaultSelection = updatedMain
            ? { kind: 'provider', providerId: defaultProviderId, model: updatedMain }
            : { kind: 'provider', providerId: defaultProviderId }
        }
      }
    }

    if (current.officialDisabled && !defaultSelection && nextBindings[0])
      defaultSelection = { kind: 'provider', providerId: nextBindings[0].providerId }
    const next: AgentProvidersConfig = {
      ...(current.officialDisabled && nextBindings.length ? { officialDisabled: true } : {}),
      bindings: nextBindings,
      ...(defaultSelection ? { defaultSelection } : {}),
    }
    if (this.deps.agents.harnessOf(agentId) === 'opencode') {
      await this.runOpenCodeCacheTask(agentId, async () => {
        for (const prev of current.bindings) {
          const found = next.bindings.find((b) => b.providerId === prev.providerId)
          if (!found) this.clearOpenCodeSessionProvider(agentId, prev.providerId)
          else if (found.mainModel !== prev.mainModel)
            this.clearOpenCodeSessionActiveModel(agentId, prev.providerId)
        }
      })
    }
    await this.saveConfig(agentId, next)
    return next
  }

  /** Updates a single provider binding's model roles, context window, terminal write, and conversion toggle. */
  updateBinding(
    agentId: AgentId,
    input: AgentProviderBindingUpdateInput,
  ): Promise<AgentProvidersConfig> {
    return this.runConfigMutation(agentId, () => this.applyUpdateBinding(agentId, input))
  }

  private async applyUpdateBinding(
    agentId: AgentId,
    input: AgentProviderBindingUpdateInput,
  ): Promise<AgentProvidersConfig> {
    const ctx = this.terminalContext(agentId)
    const provider = await this.port.getProvider(input.providerId)
    if (!provider) throw new Error(`Unknown provider: ${input.providerId}`)
    resolveRequiredProviderRoute(ctx.harnessId, provider, { convert: true })

    const current = this.getConfig(agentId)
    const existing = current.bindings.find((b) => b.providerId === input.providerId)
    let nextTerminal = existing?.terminal
    const nextConvert = input.convert !== undefined ? input.convert : existing?.convert

    const fallbackModel = provider.models.find((m) => m.enabled)?.id ?? provider.models[0]?.id ?? ''
    const resolvedMainModel =
      input.mainModel !== undefined ? input.mainModel.trim() : existing?.mainModel || fallbackModel

    const updatedBase: AgentProviderBinding = {
      providerId: input.providerId,
      ...(resolvedMainModel ? { mainModel: resolvedMainModel } : {}),
      fastModel:
        input.fastModel !== undefined
          ? input.fastModel?.trim() || null
          : (existing?.fastModel ?? null),
      subagentModel:
        input.subagentModel !== undefined
          ? input.subagentModel?.trim() || null
          : (existing?.subagentModel ?? null),
      contextWindow:
        input.contextWindow !== undefined
          ? typeof input.contextWindow === 'number' && input.contextWindow > 0
            ? input.contextWindow
            : null
          : (existing?.contextWindow ?? null),
      ...(typeof nextConvert === 'boolean' ? { convert: nextConvert } : {}),
    }

    const effectiveRoute = resolveProviderRoute(ctx.harnessId, provider, updatedBase)

    if (input.terminal) {
      if (input.terminal.enabled) {
        if (effectiveRoute.kind !== 'direct') {
          throw new Error('Converted providers cannot be written to terminal configuration')
        }
        // Only one provider binding per agent may own top-level terminal config keys at a time.
        for (const other of current.bindings) {
          if (other.providerId !== input.providerId && other.terminal?.enabled) {
            await this.disableTerminalForBinding(ctx, other)
          }
        }
        nextTerminal = await this.enableTerminalForBinding(
          ctx,
          provider,
          updatedBase,
          effectiveRoute.protocol,
          existing?.terminal,
        )
      } else if (existing?.terminal?.enabled) {
        await this.disableTerminalForBinding(ctx, existing)
        nextTerminal = {
          enabled: false,
          backedUp: existing.terminal.backedUp,
        }
      } else {
        nextTerminal = {
          enabled: false,
          backedUp: existing?.terminal?.backedUp,
        }
      }
    } else if (effectiveRoute.kind !== 'direct' && existing?.terminal?.enabled) {
      await this.disableTerminalForBinding(ctx, existing)
      nextTerminal = {
        enabled: false,
        backedUp: existing.terminal.backedUp,
      }
    }

    const nextBinding: AgentProviderBinding = {
      ...updatedBase,
      ...(nextTerminal ? { terminal: nextTerminal } : {}),
    }

    const others = current.bindings.map((b) => {
      if (b.providerId === input.providerId) return nextBinding
      if (input.terminal?.enabled && b.terminal?.enabled) {
        return {
          ...b,
          terminal: { ...b.terminal, enabled: false },
        }
      }
      return b
    })
    const bindings = existing ? others : [...others, nextBinding]
    let defaultSelection = current.defaultSelection
    if (
      defaultSelection?.kind === 'provider' &&
      defaultSelection.providerId === input.providerId &&
      input.mainModel !== undefined
    ) {
      defaultSelection = resolvedMainModel
        ? { kind: 'provider', providerId: defaultSelection.providerId, model: resolvedMainModel }
        : { kind: 'provider', providerId: defaultSelection.providerId }
    }
    const next: AgentProvidersConfig = {
      ...(current.officialDisabled ? { officialDisabled: true } : {}),
      bindings,
      ...(defaultSelection ? { defaultSelection } : {}),
    }
    if (this.deps.agents.harnessOf(agentId) === 'opencode') {
      await this.runOpenCodeCacheTask(agentId, async () => {
        for (const prev of current.bindings) {
          const found = next.bindings.find((b) => b.providerId === prev.providerId)
          if (!found) this.clearOpenCodeSessionProvider(agentId, prev.providerId)
          else if (found.mainModel !== prev.mainModel)
            this.clearOpenCodeSessionActiveModel(agentId, prev.providerId)
        }
      })
    }
    await this.saveConfig(agentId, next)
    return next
  }

  /** 断开智能体与某个服务商的绑定并清理 Tutti 曾写入的终端配置项。 */
  disconnectProvider(agentId: AgentId, providerId: string): Promise<AgentProvidersConfig> {
    return this.runConfigMutation(agentId, () => this.applyDisconnectProvider(agentId, providerId))
  }
  private async applyDisconnectProvider(
    agentId: AgentId,
    providerId: string,
  ): Promise<AgentProvidersConfig> {
    const current = this.getConfig(agentId)
    if (
      this.deps.agents.harnessOf(agentId) === 'opencode' &&
      !current.bindings.some((b) => b.providerId === providerId)
    )
      await this.runOpenCodeCacheTask(agentId, async () => {
        this.clearOpenCodeSessionProvider(agentId, providerId)
      })
    return this.applySetSelectedProviders(
      agentId,
      current.bindings.filter((b) => b.providerId !== providerId),
    )
  }

  /** 设置智能体新建会话的默认来源（官方账号或某个已绑定的服务商与模型）。 */
  setDefaultSelection(
    agentId: AgentId,
    choice: AgentDefaultProviderChoice | null,
    officialDisabled?: boolean,
  ): Promise<AgentProvidersConfig> {
    return this.runConfigMutation(agentId, () =>
      this.applySetDefaultSelection(agentId, choice, officialDisabled),
    )
  }

  private async applySetDefaultSelection(
    agentId: AgentId,
    choice: AgentDefaultProviderChoice | null,
    officialDisabled?: boolean,
  ): Promise<AgentProvidersConfig> {
    const current = this.getConfig(agentId)
    if (choice?.kind === 'provider') {
      if (!current.bindings.some((b) => b.providerId === choice.providerId)) {
        throw new Error(`Provider ${choice.providerId} is not selected for ${agentId}`)
      }
    }
    const disabled = officialDisabled ?? current.officialDisabled
    if (disabled && choice?.kind !== 'provider') throw new Error('Select a bound model API first.')
    const next: AgentProvidersConfig = {
      ...(disabled ? { officialDisabled: true } : {}),
      bindings: current.bindings,
      ...(choice ? { defaultSelection: choice } : {}),
    }
    await this.saveConfig(agentId, next)
    return next
  }

  /** 列出从指定智能体配置文件中只读发现的第三方服务商或本机反代。 */
  async discoverForAgent(agentId: AgentId): Promise<DiscoveredConfigProvider[]> {
    const harnessId = this.deps.agents.harnessOf(agentId)
    if (!harnessId || !supportsModelProviders(harnessId)) return []
    const [presets, existingProviders] = await Promise.all([
      this.port.listPresets().catch(() => []),
      this.port.listProviders().catch(() => []),
    ])
    const found = await discoverConfigProviders({
      ...this.terminalContext(agentId),
      presets,
      existingProviders,
    })
    const boundIds = new Set(this.getConfig(agentId).bindings.map((b) => b.providerId))
    return found.filter((item) => !item.matchedProviderId || !boundIds.has(item.matchedProviderId))
  }

  /** 只读扫描所有支持模型服务商的智能体配置目录并按文件与地址去重。 */
  async discoverAll(): Promise<DiscoveredConfigProvider[]> {
    const [presets, existingProviders] = await Promise.all([
      this.port.listPresets().catch(() => []),
      this.port.listProviders().catch(() => []),
    ])
    const results: DiscoveredConfigProvider[] = []
    const seen = new Set<string>()
    for (const agentId of this.deps.agents.listAgentIds()) {
      const harnessId = this.deps.agents.harnessOf(agentId)
      if (!harnessId || !supportsModelProviders(harnessId)) continue
      const boundIds = new Set(this.getConfig(agentId).bindings.map((b) => b.providerId))
      const found = await discoverConfigProviders({
        ...this.terminalContext(agentId),
        presets,
        existingProviders,
      }).catch(() => [])
      for (const item of found) {
        if (item.matchedProviderId && boundIds.has(item.matchedProviderId)) continue
        const dedupKey = `${item.sourceFile}\0${item.protocol}\0${item.baseUrl}`
        if (seen.has(dedupKey)) continue
        seen.add(dedupKey)
        results.push(item)
      }
    }
    return results
  }

  /** 列出某智能体的终端配置加密备份列表（按时间倒序）。 */
  listTerminalBackups(agentId: AgentId): Promise<SealedConfigBackupSummary[]> {
    return this.deps.backups.list(agentId)
  }

  /** 从指定加密备份恢复智能体的终端配置文件。 */
  restoreTerminalBackup(agentId: AgentId, backupId: string): Promise<void> {
    return this.deps.backups.restore(agentId, backupId)
  }

  /**
   * 将只读发现的配置条目导入到 Tutti 服务商库（并默认绑定至该智能体）。
   * 绝不修改或删除用户的原始配置文件，同时完整保留本机反代的令牌、authKind 与 headers。
   */
  async importDiscoveredProvider(params: {
    agentId: AgentId
    discoveredId: string
    name: string
    bindAgent?: boolean
  }): Promise<{ provider: ModelProvider; config: AgentProvidersConfig }> {
    const ctx = this.terminalContext(params.agentId)
    const [presets, existingProviders] = await Promise.all([
      this.port.listPresets().catch(() => []),
      this.port.listProviders().catch(() => []),
    ])
    const found = (
      await scanDiscoveredProvidersWithSecrets({
        ...ctx,
        presets,
        existingProviders,
      })
    ).find((entry) => entry.discovered.id === params.discoveredId)
    if (!found) {
      throw new Error('The discovered provider entry is no longer present in the config file')
    }

    const { discovered, key } = found
    let provider: ModelProvider
    if (discovered.matchedProviderId) {
      const existing = await this.port.getProvider(discovered.matchedProviderId)
      if (!existing) throw new Error('Matched provider no longer exists')
      provider = existing
    } else {
      provider = await this.port.importProvider({
        name: params.name.trim() || discovered.matchedPresetName || discovered.hostLabel,
        ...(discovered.matchedPresetId ? { presetId: discovered.matchedPresetId } : {}),
        endpoints: { [discovered.protocol]: discovered.baseUrl },
        ...(key ? { key } : {}),
        authKind: discovered.authKind,
        ...(discovered.headers && Object.keys(discovered.headers).length > 0
          ? { headers: discovered.headers }
          : {}),
        ...(discovered.model
          ? {
              models: [
                {
                  id: discovered.model,
                  name: discovered.model,
                  ...(discovered.contextWindow ? { contextWindow: discovered.contextWindow } : {}),
                },
                ...(discovered.fastModel && discovered.fastModel !== discovered.model
                  ? [{ id: discovered.fastModel, name: discovered.fastModel }]
                  : []),
              ],
            }
          : {}),
      })
    }

    let config = this.getConfig(params.agentId)
    if (params.bindAgent !== false) {
      config = await this.runConfigMutation(params.agentId, async () => {
        const current = this.getConfig(params.agentId)
        if (current.bindings.some((b) => b.providerId === provider.id)) {
          return current
        }
        const mainModel = discovered.model ?? provider.models[0]?.id ?? ''
        return this.applySetSelectedProviders(params.agentId, [
          ...current.bindings,
          {
            providerId: provider.id,
            mainModel,
            ...(discovered.fastModel ? { fastModel: discovered.fastModel } : {}),
            ...(discovered.subagentModel ? { subagentModel: discovered.subagentModel } : {}),
            ...(discovered.contextWindow ? { contextWindow: discovered.contextWindow } : {}),
          },
        ])
      })
    }

    return { provider, config }
  }

  /**
   * Builds per-session launch configuration for a selected model provider:
   * - Direct connection (unchanged) when the agent and provider share a protocol;
   * - On-demand local protocol conversion with a per-process session token lease when protocols
   *   differ and conversion is enabled on the binding.
   */
  async prepareSessionLaunch(params: {
    sessionId?: string
    agentId: AgentId
    providerId: string
    model: string
    /** Approved assignments cannot follow another account or a replacement model. */
    requireBoundModel?: boolean
    /** Whether the session's folder is trusted (false applies folder hold on Gemini CLI 0.68+). */
    projectTrusted?: boolean
  }): Promise<PreparedSessionProviderLaunch> {
    const harnessId = this.deps.agents.harnessOf(params.agentId)
    if (!harnessId || !supportsModelProviders(harnessId)) {
      throw new Error(`Model providers are not supported for ${params.agentId}`)
    }
    const provider = await this.port.getProvider(params.providerId)
    if (!provider) throw new Error(`Provider ${params.providerId} not found`)

    const config = this.getConfig(params.agentId)
    const bound = config.bindings.find((b) => b.providerId === params.providerId)
    if (
      params.requireBoundModel &&
      (!bound ||
        !params.model ||
        !provider.models.some((m) => m.id === params.model && m.enabled && !m.missingUpstream))
    ) {
      throw new Error('The approved model API or model is no longer available.')
    }
    const binding: AgentProviderBinding = bound ?? {
      providerId: params.providerId,
      mainModel: params.model,
    }
    const resolvedModel =
      params.model ||
      binding.mainModel ||
      provider.models.find((m) => m.enabled)?.id ||
      provider.models[0]?.id ||
      ''
    const modelMeta = provider.models.find((m) => m.id === resolvedModel) ?? null
    const route = resolveRequiredProviderRoute(harnessId, provider, binding, modelMeta)

    if (route.kind === 'direct') {
      const protocol = route.protocol
      const endpoint = provider.endpoints[protocol]
      if (!endpoint) {
        throw new Error(`${provider.name} has no ${protocol} endpoint`)
      }
      const apiKey = await this.port.readProviderKey(provider.id)
      if (!provider.isLocal && provider.authKind !== 'none' && !apiKey) {
        throw new Error(`No API key is stored for ${provider.name}`)
      }

      if (usesPrivateAcp(harnessId)) {
        if (!this.deps.harnessHomes) throw new Error('No isolated provider home')
        const profile = buildAcpProviderLaunch({
          harnessId,
          protocol,
          baseUrl: validateBaseUrl(endpoint),
          token: apiKey === null ? null : validateSecretToken(apiKey),
          model: resolvedModel,
          headers: sanitizeCustomHeaders(provider.headers),
          modelIds: provider.models.filter((m) => m.enabled && !m.missingUpstream).map((m) => m.id),
          maxOutputTokens: modelMeta?.maxOutputTokens ?? null,
          contextWindow: modelMeta?.contextWindow ?? null,
          authKind: provider.authKind,
          user: {
            ...this.terminalContext(params.agentId),
            home: this.deps.home ?? os.homedir(),
            platform: this.deps.platform,
            configDir: this.deps.agents.configDirOf(params.agentId),
          },
        })
        if (!profile) throw new Error('Unsupported provider profile')
        const run = await createPrivateRun(privateRunsFolder(this.deps.harnessHomes), {
          files: profile.files ?? {},
          env: profile.env,
          args: profile.args ?? [],
          argsBefore: profile.argsBefore,
          mirrors: profile.mirrors,
          checks: profile.checks,
        })
        const launch: SessionProviderLaunchSpec = {
          env: run.env,
          args: run.args,
          argsBefore: run.argsBefore,
          acpModel: profile.acpModel,
          bridgeLease: {
            token: '',
            upstreamProtocol: protocol,
            release: () => {
              void run
                .remove()
                .catch(() => this.deps.log?.('warn', 'Unable to remove private provider files'))
            },
          },
        }
        return { launch, providerId: provider.id, protocol, model: resolvedModel, converted: false }
      }
      if (isCustomAcpHarness(harnessId)) {
        if (!this.deps.harnessHomes || protocol !== 'chat')
          throw new Error('No isolated provider home')
        const launch = await prepareAcpProvider({
          root: this.deps.harnessHomes,
          harness: harnessId,
          agentId: params.agentId,
          session: params.sessionId,
          provider,
          model: resolvedModel,
          endpoint,
          apiKey,
          bridge: this.localBridge,
          fetch: proxyFetch(() => this.deps.agents.envOf(params.agentId), this.deps.platform),
        })
        return { launch, providerId: provider.id, protocol, model: resolvedModel, converted: false }
      }
      if (harnessId === 'deepseek' && (protocol === 'chat' || protocol === 'responses')) {
        const effort = buildProviderEffortOption(harnessId, modelMeta ?? { id: resolvedModel })
        if (effort) {
          // dsh's native effort picker only controls its own routes. Use the same isolated
          // request boundary as ACP so a remote provider sees the requested level.
          const launch = buildSessionProviderLaunch({
            harnessId,
            provider,
            binding,
            protocol,
            model: resolvedModel,
            baseUrl: endpoint,
            apiKey,
          })
          const spec = launch.dshProvider!
          const endpointUrl = new URL(validateBaseUrl(endpoint))
          const base = endpointUrl.pathname === '/' ? endpointUrl.origin + '/v1' : endpointUrl.href
          const lease = await this.localBridge.direct({
            agentId: params.agentId,
            providerId: provider.id,
            model: resolvedModel,
            protocol,
            effort,
            url: inferenceEndpointUrl(base, protocol),
            headers: buildProviderAuthHeaders(
              protocol,
              provider.authKind,
              apiKey,
              sanitizeCustomHeaders(provider.headers),
            ),
            fetch: proxyFetch(() => this.deps.agents.envOf(params.agentId), this.deps.platform),
          })
          launch.dshProvider = {
            ...spec,
            apiKey: lease.apiKey,
            authKind: 'bearer',
            headers: undefined,
            baseUrl: lease.baseUrl,
          }
          launch.bridgeLease = {
            token: lease.apiKey,
            upstreamProtocol: protocol,
            release: lease.release,
          }
          launch.providerEffort = effort
          return {
            launch,
            providerId: provider.id,
            protocol,
            model: resolvedModel,
            converted: false,
          }
        }
      }
      const launch = await this.withHarnessHome(
        params.agentId,
        harnessId,
        buildSessionProviderLaunch({
          harnessId,
          provider,
          binding,
          protocol,
          model: resolvedModel,
          baseUrl: endpoint,
          apiKey,
        }),
        params.projectTrusted,
      )

      // Refresh cached OpenCode provider mirror and notify host if OPENCODE_CONFIG_CONTENT changed.
      if (harnessId === 'opencode' && launch.opencodeProviderEntry) {
        await this.upsertOpenCodeEntry(
          params.agentId,
          {
            providerKey: launch.opencodeProviderEntry.providerKey,
            config: launch.opencodeProviderEntry.config,
          },
          { providerId: params.providerId, model: resolvedModel },
        )
      }

      return {
        launch,
        providerId: params.providerId,
        protocol,
        model: resolvedModel,
        converted: false,
      }
    }

    const upstreamEndpoint = provider.endpoints[route.upstreamProtocol]
    if (!upstreamEndpoint) {
      throw new Error(`${provider.name} has no ${route.upstreamProtocol} endpoint`)
    }
    const apiKey = await this.port.readProviderKey(provider.id)
    if (!provider.isLocal && provider.authKind !== 'none' && !apiKey) {
      throw new Error(`No API key is stored for ${provider.name}`)
    }
    if (!this.deps.bridge && route.agentProtocol !== 'chat') {
      const protocol = route.upstreamProtocol
      const local = await this.localBridge.route({
        agentId: params.agentId,
        providerId: provider.id,
        from: route.agentProtocol,
        to: protocol,
        url:
          protocol === 'gemini'
            ? validateBaseUrl(upstreamEndpoint)
            : inferenceEndpointUrl(validateBaseUrl(upstreamEndpoint), protocol),
        headers: buildProviderAuthHeaders(
          protocol,
          provider.authKind,
          apiKey ? validateSecretToken(apiKey) : null,
          sanitizeCustomHeaders(provider.headers),
        ),
        fetch: proxyFetch(() => this.deps.agents.envOf(params.agentId), this.deps.platform),
      })
      const launch = await this.withHarnessHome(
        params.agentId,
        harnessId,
        buildSessionProviderLaunch({
          harnessId,
          provider: { ...provider, headers: {}, authKind: 'bearer' },
          binding,
          protocol: route.agentProtocol,
          model: resolvedModel,
          baseUrl: local.baseUrl,
          apiKey: local.apiKey,
        }),
        params.projectTrusted,
      )
      return { launch, providerId: provider.id, protocol, model: resolvedModel, converted: true }
    }
    if (!this.deps.bridge) {
      throw new ProtocolConversionError('Protocol conversion sidecar is unavailable on this host', {
        stage: 'startup',
      })
    }

    const lease = await this.deps.bridge.acquireLease({
      agentId: params.agentId,
      upstreamUrl: upstreamEndpoint,
      agentProtocol: route.agentProtocol,
      upstreamProtocol: route.upstreamProtocol,
      authKind: provider.authKind,
      apiKey,
      headers: provider.headers,
    })

    const bridgeBaseUrl =
      route.agentProtocol === 'responses'
        ? `${lease.origin}/v1`
        : route.agentProtocol === 'gemini'
          ? `${lease.origin}/v1beta`
          : lease.origin
    // Agent talks to the local sidecar with its per-process bearer token; the real key and
    // upstream custom headers stay inside the sidecar's memory.
    const bridgeProviderView: ModelProvider = {
      ...provider,
      authKind: 'bearer',
      headers: {},
    }
    let launch: SessionProviderLaunchSpec
    try {
      launch = await this.withHarnessHome(
        params.agentId,
        harnessId,
        buildSessionProviderLaunch({
          harnessId,
          provider: bridgeProviderView,
          binding,
          protocol: route.agentProtocol,
          model: resolvedModel,
          baseUrl: bridgeBaseUrl,
          apiKey: lease.token,
        }),
        params.projectTrusted,
      )
    } catch (error) {
      lease.release()
      throw error
    }

    if (harnessId === 'opencode' && launch.opencodeProviderEntry) {
      await this.upsertOpenCodeEntry(
        params.agentId,
        {
          providerKey: launch.opencodeProviderEntry.providerKey,
          config: launch.opencodeProviderEntry.config,
        },
        { providerId: params.providerId, model: resolvedModel },
      )
    }

    return {
      launch: {
        ...launch,
        bridgeLease: {
          token: lease.token,
          upstreamProtocol: route.upstreamProtocol,
          release: () => lease.release(),
        },
      },
      providerId: params.providerId,
      protocol: route.upstreamProtocol,
      model: resolvedModel,
      converted: true,
    }
  }

  /**
   * Resolves a per-session provider launch spec for a hidden lightweight task (auto-titles,
   * outline summaries, branch names, report/commit/PR drafts, thought translations) when the
   * chosen agent runs through a Kettu-managed model provider.
   *
   * Returns `undefined` when the task should use the agent's native/official account.
   */
  async prepareLightTaskLaunch(params: {
    agentId: AgentId
    model: ModelPick
    preferredProvider?: { providerId: string; model?: string | null } | null
    /** True when the agent is known to lack native/official sign-in (e.g. account.kind === 'none'). */
    missingOfficialSignIn?: boolean
  }): Promise<SessionProviderLaunchSpec | undefined> {
    const harnessId = this.deps.agents.harnessOf(params.agentId)
    if (!harnessId || !supportsModelProviders(harnessId)) return undefined
    const cfg = this.getConfig(params.agentId)
    const findBinding = (providerId: string): AgentProviderBinding | undefined =>
      cfg.bindings.find((b) => b.providerId === providerId)
    const launchFor = async (
      providerId: string,
      model: string,
    ): Promise<SessionProviderLaunchSpec | undefined> => {
      const provider = await this.port.getProvider(providerId).catch(() => null)
      if (!provider) return undefined
      const prepared = await this.prepareSessionLaunch({
        agentId: params.agentId,
        providerId,
        model,
      })
      return prepared.launch
    }

    if (params.model.pinned) {
      const raw = params.model.model?.trim() ?? ''
      const decoded = decodeProviderModelChoice(raw)
      if (decoded) {
        return launchFor(decoded.providerId, decoded.modelId)
      }
      if (raw === '') return undefined
      if (cfg.defaultSelection?.kind === 'provider') {
        const provider = await this.port
          .getProvider(cfg.defaultSelection.providerId)
          .catch(() => null)
        if (
          provider &&
          (params.missingOfficialSignIn || provider.models.some((m) => m.id === raw))
        ) {
          return launchFor(provider.id, raw)
        }
      }
      if (params.missingOfficialSignIn && cfg.defaultSelection?.kind !== 'official') {
        for (const binding of cfg.bindings) {
          const provider = await this.port.getProvider(binding.providerId).catch(() => null)
          if (provider?.models.some((m) => m.id === raw)) {
            return launchFor(provider.id, raw)
          }
        }
        for (const binding of cfg.bindings) {
          try {
            const launch = await launchFor(binding.providerId, raw)
            if (launch) return launch
          } catch {
            // Skip broken bindings when falling back without an explicit default provider.
          }
        }
      }
      return undefined
    }

    if (params.preferredProvider) {
      const binding = findBinding(params.preferredProvider.providerId)
      const model =
        (params.model.small ? binding?.fastModel?.trim() : '') ||
        params.preferredProvider.model?.trim() ||
        params.model.model?.trim() ||
        binding?.mainModel?.trim() ||
        ''
      const launch = await launchFor(params.preferredProvider.providerId, model)
      if (launch) return launch
    }

    if (cfg.defaultSelection?.kind === 'provider') {
      const binding = findBinding(cfg.defaultSelection.providerId)
      const model =
        (params.model.small ? binding?.fastModel?.trim() : '') ||
        cfg.defaultSelection.model?.trim() ||
        binding?.mainModel?.trim() ||
        ''
      return launchFor(cfg.defaultSelection.providerId, model)
    }

    if (
      params.missingOfficialSignIn &&
      cfg.defaultSelection?.kind !== 'official' &&
      cfg.bindings.length > 0
    ) {
      for (const binding of cfg.bindings) {
        const model =
          (params.model.small ? binding.fastModel?.trim() : '') || binding.mainModel?.trim() || ''
        try {
          const launch = await launchFor(binding.providerId, model)
          if (launch) return launch
        } catch {
          // Skip unconfigured or broken bindings when probing fallback providers.
        }
      }
    }

    return undefined
  }

  /**
   * Runs `execute` for a hidden lightweight task with the agent's bound provider launch spec.
   * Always releases any acquired protocol-bridge lease, and if the agent initially ran without a
   * provider because its sign-in state was still unknown on cold start and then failed with
   * `auth_required`, retries once using a configured provider binding.
   */
  async runLightTaskWithProvider<T>(
    params: {
      agentId: AgentId
      model: ModelPick
      preferredProvider?: { providerId: string; model?: string | null } | null
      missingOfficialSignIn?: boolean
    },
    execute: (providerLaunch: SessionProviderLaunchSpec | undefined) => Promise<T>,
  ): Promise<T> {
    const firstLaunch = await this.prepareLightTaskLaunch(params)
    try {
      return await execute(firstLaunch)
    } catch (error) {
      if (
        firstLaunch !== undefined ||
        params.missingOfficialSignIn ||
        !(error instanceof AgentRequestError && error.kind === 'auth_required')
      ) {
        throw error
      }
      const fallbackLaunch = await this.prepareLightTaskLaunch({
        ...params,
        missingOfficialSignIn: true,
      })
      if (!fallbackLaunch) throw error
      try {
        return await execute(fallbackLaunch)
      } finally {
        fallbackLaunch.bridgeLease?.release()
      }
    } finally {
      firstLaunch?.bridgeLease?.release()
    }
  }

  /** Gemini CLI on a provider runs with a home of Kettu's own, so it never writes the user's settings. */
  private async withHarnessHome(
    agentId: AgentId,
    harnessId: HarnessId,
    launch: SessionProviderLaunchSpec,
    projectTrusted?: boolean,
  ): Promise<SessionProviderLaunchSpec> {
    if (harnessId !== 'gemini') return launch
    if (!this.deps.harnessHomes) {
      throw new Error('Gemini CLI cannot use a model provider on this host')
    }
    const agentEnv = this.deps.agents.envOf(agentId)
    const userHome =
      getEnv(agentEnv, 'GEMINI_CLI_HOME', this.deps.platform)?.trim() ||
      this.deps.home ||
      os.homedir()
    const held = projectTrusted === false
    const safeAgentId = agentId.replace(/[^\w.~-]/g, '_')
    const root = path.join(
      this.deps.harnessHomes,
      'gemini',
      held ? `${safeAgentId}-held` : safeAgentId,
    )
    const home = await geminiProviderHome(
      root,
      userHome,
      launch.env.GEMINI_MODEL,
      held
        ? { platform: this.deps.platform, ignoreLocalEnv: true, enforceFolderTrust: true }
        : { platform: this.deps.platform },
    )
    // For trusted folders, point Gemini CLI directly at the user's real trustedFolders.json so
    // trust updates apply immediately even on Windows where file symlinks fall back to copyFile.
    // For untrusted (held) folders, leave GEMINI_CLI_TRUSTED_FOLDERS_PATH unset so folderConfigOff's
    // empty trust list stays in effect.
    const existingTrustedPath =
      getEnv(launch.env, 'GEMINI_CLI_TRUSTED_FOLDERS_PATH', this.deps.platform)?.trim() ||
      getEnv(agentEnv, 'GEMINI_CLI_TRUSTED_FOLDERS_PATH', this.deps.platform)?.trim()
    const p = this.deps.platform === 'win32' ? path.win32 : path.posix
    return {
      ...launch,
      env: {
        ...launch.env,
        GEMINI_CLI_HOME: home,
        ...(held || existingTrustedPath
          ? {}
          : {
              GEMINI_CLI_TRUSTED_FOLDERS_PATH: p.join(userHome, '.gemini', 'trustedFolders.json'),
            }),
      },
    }
  }

  private async enableTerminalForBinding(
    ctx: TerminalConfigContext,
    provider: ModelProvider,
    binding: AgentProviderBinding,
    protocol: ProviderProtocol,
    previous?: AgentProviderBinding['terminal'],
  ): Promise<NonNullable<AgentProviderBinding['terminal']>> {
    const endpoint = provider.endpoints[protocol]
    if (!endpoint) {
      throw new Error(`${provider.name} has no ${protocol} endpoint`)
    }
    // 始终读取真实密钥，绝不对本机反代强行清空令牌；仅远程且需要鉴权时强制要求存在密钥。
    const directKey = await this.port.readProviderKey(provider.id)
    if (!provider.isLocal && provider.authKind !== 'none' && !directKey) {
      throw new Error(`No API key is stored for ${provider.name}`)
    }
    const { backupId, written } = await writeTerminalProviderConfig({
      ...ctx,
      provider,
      binding,
      protocol,
      baseUrl: endpoint,
      token: directKey,
      backups: this.deps.backups,
    })
    if (written) {
      await this.deps.onTerminalConfigChanged?.(ctx.agentId, false)
    }
    return {
      enabled: true,
      backedUp: Boolean(previous?.backedUp || backupId !== null),
    }
  }

  private async disableTerminalForBinding(
    ctx: TerminalConfigContext,
    binding: AgentProviderBinding,
  ): Promise<void> {
    if (binding.terminal?.enabled) {
      const cleared = await clearTerminalProviderConfig({
        ...ctx,
        providerId: binding.providerId,
        backups: this.deps.backups,
      }).catch(() => false)
      if (cleared) {
        await this.deps.onTerminalConfigChanged?.(ctx.agentId, true)
      }
    }
  }
}
