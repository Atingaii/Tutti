import type { AgentOptions } from '@shared/agent-host'
import {
  decodeProviderModelChoice,
  encodeProviderModelChoice,
  isManagedProviderChoice,
  resolveProviderRoute,
  type AgentDefaultProviderChoice,
  type AgentProvidersConfig,
} from '@shared/agent-providers'
import { harnessOf, type AgentId } from '@shared/agents'
import type { Bot } from '@shared/bots'
import type { ModelProvider } from '@shared/providers'
import { resolveModelChoiceValue } from '../agent-options'

export interface SpecialistCatalog {
  agentOptions?(agentId: AgentId): AgentOptions | null
  ownerSelection?(sessionId: string, agentId: AgentId): AgentDefaultProviderChoice | undefined
  providerConfig?(agentId: AgentId): AgentProvidersConfig
  provider?(
    id: string,
  ): (Pick<ModelProvider, 'models' | 'endpoints'> & Partial<Pick<ModelProvider, 'status'>>) | null
}

// An approved choice never follows changes to the host's default provider.
// Null means native default, undefined means unavailable.
export function specialistModel(
  catalog: SpecialistCatalog,
  agentId: AgentId,
  model: string | null,
  owner?: Pick<Bot, 'mainSessionId'>,
): string | null | undefined {
  const config = catalog.providerConfig?.(agentId)
  const encoded = model ? decodeProviderModelChoice(model) : null
  // A running Bot can be using a different account from the host's current default.
  const session =
    !encoded && owner?.mainSessionId
      ? catalog.ownerSelection?.(owner.mainSessionId, agentId)
      : undefined
  const selected = owner ? (session ?? config?.defaultSelection) : null
  const providerId =
    encoded?.providerId ?? (selected?.kind === 'provider' ? selected.providerId : null)
  if (providerId) {
    const binding = config?.bindings.find((b) => b.providerId === providerId)
    const provider = binding && catalog.provider?.(providerId)
    if (!binding || !provider) return
    const id = encoded
      ? encoded.modelId
      : selected?.model ||
        binding.mainModel ||
        provider.models.find((m) => m.enabled && !m.missingUpstream)?.id
    const entry = provider.models.find((m) => m.id === id)
    if (
      !entry?.enabled ||
      entry.missingUpstream ||
      resolveProviderRoute(agentId, provider, binding, entry).kind === 'unavailable'
    )
      return
    return encodeProviderModelChoice(providerId, entry.id)
  }
  if (config?.officialDisabled) return
  if (model === null && !owner) return null
  const option = catalog
    .agentOptions?.(agentId)
    ?.config.find((o) => o.category === 'model' && o.type === 'select')
  if (!option?.choices?.length) return model ? undefined : null
  const wanted = model ?? (selected?.kind === 'official' ? selected.model : null)
  const value = wanted ?? (typeof option.value === 'string' ? option.value : null)
  if (!value) return
  const resolved = resolveModelChoiceValue(option, value)
  const choice = option.choices.find((c) => c.value === resolved)
  if (!choice || isManagedProviderChoice(choice, harnessOf(agentId))) return
  return choice.value
}
