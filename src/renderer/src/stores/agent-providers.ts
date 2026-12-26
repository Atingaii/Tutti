import type { ProviderBalance } from '@shared/providers'
import type { HostRequest } from '@renderer/lib/host'
import type { AgentProviderBindingUpdateInput } from '@shared/agent-providers'
import {
  HostMutationQueue,
  applyAgentProviderToggle,
  planAgentProviderToggleRpc,
  applyAgentProviderBindingPatch,
} from '@shared/provider-mutation-queue'
import {
  renamedProviderChoices,
  resolveProviderRoute,
  routeUpstreamProtocol,
  supportsModelProviders,
} from '@shared/agent-providers'
import { harnessOf } from '@shared/agents'
// 按智能体维度的纯静态模型服务商绑定状态，服务于智能体详情页与会话模型菜单。

import { useEffect } from 'react'
import { create } from 'zustand'
import type { HostEvent } from '@shared/agent-host'
import type { AgentDefaultProviderChoice, AgentProvidersConfig } from '@shared/agent-providers'
import type { ModelProvider } from '@shared/providers'
import { SETTINGS_SECTIONS } from '@shared/settings-catalog'
import type { AgentId } from '@shared/thread'
import { hostAt } from '@renderer/lib/host'
import { openProviderSettings, openSettings } from './view'

export interface HostProviderState {
  providers: ModelProvider[]
  configs: Partial<Record<AgentId, AgentProvidersConfig>>
  loaded: boolean
  loading: boolean
}

const EMPTY_CONFIG: AgentProvidersConfig = { bindings: [] }

const EMPTY_HOST_STATE: HostProviderState = {
  providers: [],
  configs: {},
  loaded: false,
  loading: false,
}

const LOCAL_HOST_KEY = '__local__'

export const AGENT_OFFICIAL_ROW_ID = '__official__'

function hostKey(hostId: string | null): string {
  return hostId ?? LOCAL_HOST_KEY
}

function hostIdFromKey(key: string): string | null {
  return key === LOCAL_HOST_KEY ? null : key
}

export function providerMutationHostKey(hostId: string | null): string {
  return hostKey(hostId)
}

interface AgentProvidersStore {
  byHost: Record<string, HostProviderState>
  recentByScope: Record<string, string[]>
  pendingByScope: Record<string, Readonly<Record<string, number>>>
}

const EMPTY_PENDING: Readonly<Record<string, number>> = {}

const RECENT_STORAGE_KEY = 'kettu.modelMenuRecent.v1'
const MAX_RECENT_PER_AGENT = 24

function loadRecentMap(): Record<string, string[]> {
  try {
    const raw = localStorage.getItem(RECENT_STORAGE_KEY)
    if (!raw) return {}
    const parsed = JSON.parse(raw) as unknown
    if (!parsed || typeof parsed !== 'object' || Array.isArray(parsed)) return {}
    const out: Record<string, string[]> = {}
    for (const [k, v] of Object.entries(parsed as Record<string, unknown>)) {
      if (Array.isArray(v)) {
        out[k] = v.filter((x): x is string => typeof x === 'string').slice(0, MAX_RECENT_PER_AGENT)
      }
    }
    return out
  } catch {
    return {}
  }
}

function saveRecentMap(map: Record<string, string[]>): void {
  try {
    localStorage.setItem(RECENT_STORAGE_KEY, JSON.stringify(map))
  } catch {
    // Ignore storage quota errors.
  }
}

function recentScopeKey(hostId: string | null, agentId: AgentId): string {
  return `${hostKey(hostId)}:${agentId}`
}

export const useAgentProvidersStore = create<AgentProvidersStore>()(() => ({
  byHost: {},
  recentByScope: loadRecentMap(),
  pendingByScope: {},
}))

interface ProvidersStoreBridge {
  getProvider: (hostId: string | null, providerId: string) => ModelProvider | undefined
  onProviderChange: (hostId: string | null, provider: ModelProvider) => void
}

let providersStoreBridge: ProvidersStoreBridge | null = null

export function attachProvidersStoreBridge(bridge: ProvidersStoreBridge): void {
  providersStoreBridge = bridge
}

function upsertModelProvider(list: readonly ModelProvider[], next: ModelProvider): ModelProvider[] {
  const idx = list.findIndex((item) => item.id === next.id)
  if (idx < 0) return [...list, next]
  const copy = [...list]
  copy[idx] = next
  return copy
}

export function syncHostModelProviderRemoved(hostId: string | null, providerId: string): void {
  const key = hostKey(hostId)
  useAgentProvidersStore.setState((state) => {
    const prev = state.byHost[key]
    if (!prev || !prev.providers.some((item) => item.id === providerId)) return state
    return {
      byHost: {
        ...state.byHost,
        [key]: {
          ...prev,
          providers: prev.providers.filter((item) => item.id !== providerId),
        },
      },
    }
  })
}

export function syncHostModelProviderBalance(
  hostId: string | null,
  providerId: string,
  balance: ProviderBalance | null,
): void {
  const key = hostKey(hostId)
  useAgentProvidersStore.setState((state) => {
    const prev = state.byHost[key]
    if (!prev || !prev.providers.some((item) => item.id === providerId)) return state
    return {
      byHost: {
        ...state.byHost,
        [key]: {
          ...prev,
          providers: prev.providers.map((item) =>
            item.id === providerId ? { ...item, balance } : item,
          ),
        },
      },
    }
  })
}

/** Shared per-(host, provider) mutation queue coordinating `useProvidersStore` and `useAgentProvidersStore`. */
export const providerMutationQueue = new HostMutationQueue<ModelProvider>({
  getBaseline: (hKey, providerId) => {
    const hostId = hostIdFromKey(hKey)
    const fromLibrary = providersStoreBridge?.getProvider(hostId, providerId)
    if (fromLibrary) return fromLibrary
    return useAgentProvidersStore
      .getState()
      .byHost[hKey]?.providers.find((item) => item.id === providerId)
  },
  onStateChange: (hKey, _providerId, next) => {
    const hostId = hostIdFromKey(hKey)
    providersStoreBridge?.onProviderChange(hostId, next)
    useAgentProvidersStore.setState((state) => {
      const prev = state.byHost[hKey]
      if (!prev || (!prev.loaded && !prev.providers.some((item) => item.id === next.id))) {
        return state
      }
      return {
        byHost: {
          ...state.byHost,
          [hKey]: {
            ...prev,
            providers: upsertModelProvider(prev.providers, next),
          },
        },
      }
    })
  },
})

const agentConfigQueue = new HostMutationQueue<AgentProvidersConfig>({
  getBaseline: (hKey, agentId) =>
    useAgentProvidersStore.getState().byHost[hKey]?.configs[agentId as AgentId] ?? EMPTY_CONFIG,
  onStateChange: (hKey, agentId, next) => {
    useAgentProvidersStore.setState((state) => {
      const prev = state.byHost[hKey] ?? EMPTY_HOST_STATE
      return {
        byHost: {
          ...state.byHost,
          [hKey]: {
            ...prev,
            configs: { ...prev.configs, [agentId as AgentId]: next },
            loaded: true,
          },
        },
      }
    })
  },
  onPendingChange: (hKey, agentId, pendingCounts) => {
    const scope = `${hKey}:${agentId}`
    useAgentProvidersStore.setState((state) => {
      const nextPending = { ...state.pendingByScope }
      if (Object.keys(pendingCounts).length === 0) {
        if (!(scope in nextPending)) return state
        delete nextPending[scope]
      } else {
        nextPending[scope] = pendingCounts
      }
      return { pendingByScope: nextPending }
    })
  },
})

function hostRequestFor(hostId: string | null, requestFn?: HostRequest): HostRequest {
  if (requestFn) return requestFn
  return (method, params) => hostAt(hostId, method, params)
}

export function useAgentProviderPendingRows(
  hostId: string | null,
  agentId: AgentId | null | undefined,
): Readonly<Record<string, number>> {
  return useAgentProvidersStore((state) =>
    agentId
      ? (state.pendingByScope[recentScopeKey(hostId, agentId)] ?? EMPTY_PENDING)
      : EMPTY_PENDING,
  )
}

const EMPTY_RECENT: readonly string[] = []

/** Records a picked model (official value or encoded provider choice) at the front of recency order. */
export function recordRecentMenuModel(
  hostId: string | null,
  agentId: AgentId,
  modelKey: string,
): void {
  if (!modelKey) return
  const scope = recentScopeKey(hostId, agentId)
  useAgentProvidersStore.setState((state) => {
    const prev = state.recentByScope[scope] ?? []
    const next = [modelKey, ...prev.filter((item) => item !== modelKey)].slice(
      0,
      MAX_RECENT_PER_AGENT,
    )
    const recentByScope = { ...state.recentByScope, [scope]: next }
    saveRecentMap(recentByScope)
    return { recentByScope }
  })
}

export function useRecentMenuModels(
  hostId: string | null,
  agentId: AgentId | null | undefined,
): readonly string[] {
  return useAgentProvidersStore((state) =>
    agentId ? (state.recentByScope[recentScopeKey(hostId, agentId)] ?? EMPTY_RECENT) : EMPTY_RECENT,
  )
}

/** Remembers the last picked provider/official model per agent so new sessions reuse it. */
export function toggleAgentProvider(
  hostId: string | null,
  agentId: AgentId,
  providerId: string,
  enabled: boolean,
  requestFn?: HostRequest,
): Promise<AgentProvidersConfig> {
  const call = hostRequestFor(hostId, requestFn)
  return agentConfigQueue.enqueue(hostKey(hostId), agentId, {
    itemKey: providerId,
    initialBaseline: EMPTY_CONFIG,
    applyOptimistic: (base) => applyAgentProviderToggle(base, providerId, enabled),
    execute: (base) => {
      const plan = planAgentProviderToggleRpc(base ?? EMPTY_CONFIG, providerId, enabled)
      switch (plan.kind) {
        case 'updateBinding':
          return call('agentProviders.updateBinding', { agentId, binding: plan.binding })
        case 'setSelected':
          return call('agentProviders.setSelected', { agentId, selections: plan.selections })
        case 'disconnect':
          return call('agentProviders.disconnect', { agentId, providerId: plan.providerId })
      }
    },
  })
}

/** Updates a single provider binding's fields serially against the latest confirmed agent config. */
export function patchAgentProviderBinding(
  hostId: string | null,
  agentId: AgentId,
  providerId: string,
  patch: Omit<AgentProviderBindingUpdateInput, 'providerId'>,
  requestFn?: HostRequest,
): Promise<AgentProvidersConfig> {
  const call = hostRequestFor(hostId, requestFn)
  return agentConfigQueue.enqueue(hostKey(hostId), agentId, {
    itemKey: providerId,
    initialBaseline: EMPTY_CONFIG,
    applyOptimistic: (base) => applyAgentProviderBindingPatch(base, providerId, patch),
    execute: () =>
      call('agentProviders.updateBinding', {
        agentId,
        binding: {
          providerId,
          ...patch,
        },
      }),
  })
}

/** Merges requested selections onto the latest confirmed bindings and writes them serially. */
export async function rememberAgentModelSelection(
  hostId: string | null,
  agentId: AgentId,
  choice: AgentDefaultProviderChoice,
): Promise<void> {
  try {
    await agentConfigQueue.enqueue(hostKey(hostId), agentId, {
      initialBaseline: EMPTY_CONFIG,
      execute: () => hostAt(hostId, 'agentProviders.setDefault', { agentId, choice }),
    })
  } catch {
    // Ignore transient errors or older hosts.
  }
}

function updateHostState(
  hostId: string | null,
  updater: (prev: HostProviderState) => HostProviderState,
): void {
  const key = hostKey(hostId)
  useAgentProvidersStore.setState((state) => ({
    byHost: {
      ...state.byHost,
      [key]: updater(state.byHost[key] ?? EMPTY_HOST_STATE),
    },
  }))
}

/** 加载主机的全部静态模型服务商与各智能体绑定配置。 */
export async function loadHostModelProviders(hostId: string | null): Promise<void> {
  const key = hostKey(hostId)
  if (useAgentProvidersStore.getState().byHost[key]?.loading) return
  const providersToken = providerMutationQueue.beginHostRead(key, 'agent-providers')
  const configsToken = agentConfigQueue.beginHostRead(key)
  updateHostState(hostId, (prev) => ({ ...prev, loading: true }))
  try {
    const [providersRes, configsRes] = await Promise.allSettled([
      hostAt(hostId, 'providers.list', undefined),
      hostAt(hostId, 'agentProviders.listAll', undefined),
    ])
    updateHostState(hostId, (prev) => ({
      providers:
        providersRes.status === 'fulfilled'
          ? (providerMutationQueue.mergeHostReadList(
              key,
              providersToken,
              prev.providers,
              providersRes.value,
              (p) => p.id,
            ) ?? prev.providers)
          : prev.providers,
      configs:
        configsRes.status === 'fulfilled'
          ? (agentConfigQueue.mergeHostReadMap(key, configsToken, prev.configs, configsRes.value) ??
            prev.configs)
          : prev.configs,
      loaded: true,
      loading: false,
    }))
  } catch {
    updateHostState(hostId, (prev) => ({ ...prev, loaded: true, loading: false }))
  }
}

export function ensureHostModelProviders(hostId: string | null): void {
  const current = useAgentProvidersStore.getState().byHost[hostKey(hostId)]
  if (!current || (!current.loaded && !current.loading)) {
    void loadHostModelProviders(hostId)
  }
}

export async function reloadHostProvidersList(hostId: string | null): Promise<void> {
  const key = hostKey(hostId)
  const token = providerMutationQueue.beginHostRead(key, 'agent-providers')
  try {
    const providers = await hostAt(hostId, 'providers.list', undefined)
    updateHostState(hostId, (prev) => {
      const merged = providerMutationQueue.mergeHostReadList(
        key,
        token,
        prev.providers,
        providers,
        (p) => p.id,
      )
      return merged ? { ...prev, providers: merged, loaded: true } : prev
    })
  } catch {
    // 兼容旧版未实现模型服务商接口的远端主机。
  }
}

/** Triggers a host-side cooldown-throttled `/v1/models` refresh for bound providers. */
export async function refreshHostProviderModels(
  hostId: string | null,
  providerIds?: readonly string[],
  force = false,
): Promise<void> {
  if (providerIds && providerIds.length === 0) return
  try {
    const res = await hostAt(hostId, 'providers.refreshModels', {
      ...(providerIds ? { providerIds: [...providerIds] } : {}),
      ...(force ? { force: true } : {}),
    })
    if (res.updatedIds.length > 0) {
      await reloadHostProvidersList(hostId)
    }
  } catch {
    // Ignore errors from older remote hosts or transient offline gateways.
  }
}

export async function reloadAgentProviderConfig(
  hostId: string | null,
  agentId: AgentId,
): Promise<void> {
  const key = hostKey(hostId)
  const token = agentConfigQueue.beginRead(key, agentId)
  try {
    const config = await hostAt(hostId, 'agentProviders.get', { agentId })
    agentConfigQueue.applyRead(key, agentId, token, config)
  } catch {
    // 忽略瞬时异常，下一次完整加载会自动收敛。
  }
}

export function setAgentProviderConfig(
  hostId: string | null,
  agentId: AgentId,
  config: AgentProvidersConfig,
): void {
  updateHostState(hostId, (prev) => ({
    ...prev,
    configs: { ...prev.configs, [agentId]: config },
  }))
}

export function receiveAgentProviderHostEvent(hostId: string | null, event: HostEvent): void {
  switch (event.type) {
    case 'providers.changed':
      if (event.renamed) {
        const before = useAgentProvidersStore.getState().recentByScope
        const recentByScope = { ...before }
        for (const [scope, values] of Object.entries(before)) {
          if (scope.slice(0, scope.lastIndexOf(':')) !== hostKey(hostId)) continue
          recentByScope[scope] = renamedProviderChoices(values, event.renamed)
        }
        useAgentProvidersStore.setState({ recentByScope })
        saveRecentMap(recentByScope)
      }
      if (hostId === null || useAgentProvidersStore.getState().byHost[hostKey(hostId)]) {
        void reloadHostProvidersList(hostId)
      }
      break
    case 'agentProviders.changed':
      if (hostId === null || useAgentProvidersStore.getState().byHost[hostKey(hostId)]) {
        void reloadAgentProviderConfig(hostId, event.agentId)
      }
      break
  }
}

export function useHostModelProviders(hostId: string | null, enabled = true): HostProviderState {
  const key = hostKey(hostId)
  const slice = useAgentProvidersStore((s) => (enabled && s.byHost[key]) || EMPTY_HOST_STATE)
  useEffect(() => {
    if (enabled) ensureHostModelProviders(hostId)
  }, [hostId, enabled])
  return slice
}

export function useAgentProviderConfig(
  hostId: string | null,
  agentId: AgentId | null,
): HostProviderState & { config: AgentProvidersConfig } {
  const slice = useHostModelProviders(hostId)
  const config = agentId ? (slice.configs[agentId] ?? EMPTY_CONFIG) : EMPTY_CONFIG
  return { ...slice, config }
}

/** 跳转到 设置 › 模型服务商 页面。 */
export function openProvidersSettings(): void {
  if ((SETTINGS_SECTIONS as readonly string[]).includes('providers')) {
    openProviderSettings(null)
  } else {
    openSettings('agents')
  }
}

export function usableBoundProvidersFor(
  agent: import('@shared/thread').AgentId,
  config:
    Pick<import('@shared/agent-providers').AgentProvidersConfig, 'bindings'> | null | undefined,
  providers: readonly import('@shared/providers').ModelProvider[],
) {
  const harness = harnessOf(agent)
  if (!config || !supportsModelProviders(harness)) return []
  return config.bindings.flatMap((binding) => {
    const provider = providers.find((p) => p.id === binding.providerId)
    if (!provider) return []
    const protocol = routeUpstreamProtocol(resolveProviderRoute(harness, provider, binding))
    return protocol ? [{ binding, provider, protocol }] : []
  })
}
