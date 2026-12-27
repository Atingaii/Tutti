import { create } from 'zustand'
import type { RetrySwitchAgentParams } from '@shared/agent-host'
import type { PendingProviderSwitch } from '@shared/agent-providers'
import type { AgentId, SessionProviderView } from '@shared/thread'
import type { OptionValues } from '@renderer/stores/agent-options'

/** Another agent picked to take a session over from its next message, until that message goes. */
export interface PendingSwitch {
  agentId: AgentId
  /** The values chosen for it in the menu; the rest come from its remembered values. */
  values: OptionValues
  /** It reads the earlier conversation and summarizes it before carrying on. */
  summarize: boolean
  /** 跨不兼容服务商交接时携带的目标模型服务商（为 null 表示切回官方账号）。 */
  provider?: SessionProviderView | null
}

export interface PendingProviderHandoff extends PendingProviderSwitch {
  mode: 'handoff'
  officialModelValue?: string
}

// Sending, answering a card and retrying must hand the host the same selection.
export function handoffParams(
  selection: PendingSwitch | PendingProviderHandoff,
  currentAgent: AgentId | undefined,
  modelOptionId: string | undefined,
  language: string,
): RetrySwitchAgentParams | null {
  const locale = language ? { language } : {}
  if ('agentId' in selection) {
    const { agentId, values, provider, summarize } = selection
    return {
      agentId,
      ...(Object.keys(values).length ? { options: values } : {}),
      ...(provider !== undefined ? { provider } : {}),
      ...(summarize ? { summarize: true } : {}),
      ...locale,
    }
  }

  if (!currentAgent) return null
  const { target, officialModelValue } = selection
  if (target.kind === 'provider') {
    const { providerId, protocol, model } = target
    return { agentId: currentAgent, provider: { providerId, protocol, model }, ...locale }
  }
  if (officialModelValue && !modelOptionId) return null
  return {
    agentId: currentAgent,
    provider: null,
    ...(officialModelValue && modelOptionId
      ? { options: { [modelOptionId]: officialModelValue } }
      : {}),
    ...locale,
  }
}

interface AgentSwitchStore {
  /** By session id. */
  pending: Partial<Record<string, PendingSwitch>>
  providers: Partial<Record<string, PendingProviderHandoff>>
}

export const useAgentSwitchStore = create<AgentSwitchStore>(() => ({ pending: {}, providers: {} }))

export function setPendingProviderHandoff(
  sessionId: string,
  next: PendingProviderHandoff | null,
): void {
  useAgentSwitchStore.setState((state) => {
    if ((state.providers[sessionId] ?? null) === next) return state
    const providers = { ...state.providers }
    if (next) providers[sessionId] = next
    else delete providers[sessionId]
    return { providers }
  })
}

export function setPendingSwitch(sessionId: string, next: PendingSwitch | null): void {
  useAgentSwitchStore.setState((s) => {
    const pending = { ...s.pending }
    if (next) pending[sessionId] = next
    else delete pending[sessionId]
    return { pending }
  })
}

export function updatePendingSwitch(sessionId: string, changes: Partial<PendingSwitch>): void {
  const current = useAgentSwitchStore.getState().pending[sessionId]
  if (current) setPendingSwitch(sessionId, { ...current, ...changes })
}
