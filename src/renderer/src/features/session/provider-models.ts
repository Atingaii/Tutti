import {
  checkHarnessProviderCompatibility,
  type AgentProviderBinding,
} from '@shared/agent-providers'
import type { ModelProvider } from '@shared/providers'
import type { HarnessId, SessionProviderView } from '@shared/thread'

export function boundModelProviders(
  harnessId: HarnessId,
  bindings: readonly AgentProviderBinding[],
  providers: ReadonlyMap<string, ModelProvider>,
) {
  return bindings.flatMap(({ providerId, mainModel }) => {
    const provider = providers.get(providerId)
    if (!provider) return []
    const match = checkHarnessProviderCompatibility(harnessId, provider.endpoints)
    return match.compatible ? [{ provider, protocol: match.protocol, mainModel }] : []
  })
}

// The assigned model may be a custom ID absent from the provider's latest catalog.
export function providerModelEntries(
  provider: ModelProvider,
  mainModel: string,
  active?: SessionProviderView | null,
) {
  const enabled = provider.models.filter((model) => model.enabled)
  const entries = enabled.length ? enabled : [...provider.models]
  for (const id of [active?.providerId === provider.id ? active.model : '', mainModel]) {
    if (!id) continue
    const index = entries.findIndex((model) => model.id === id)
    if (index < 0) {
      entries.unshift({
        id,
        name: id,
        contextWindow: null,
        price: null,
        enabled: true,
        source: 'custom',
      })
    } else if (index > 0 && id === mainModel) {
      entries.unshift(...entries.splice(index, 1))
    }
  }
  return entries
}

const REASONING_MODEL_RE = /reasoner|thinking|\br1\b|\bo1\b|\bo3\b|\bo4\b/i

export function modelHasReasoning(
  modelId: string | null | undefined,
  provider?: ModelProvider,
): boolean {
  if (!modelId) return false
  const listed = provider?.models.find((m) => m.id === modelId)
  if (listed?.reasoning !== undefined) {
    return listed.reasoning === true
  }
  return REASONING_MODEL_RE.test(modelId)
}
