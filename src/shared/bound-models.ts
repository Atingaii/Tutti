import {
  decodeProviderModelChoice,
  encodeProviderModelChoice,
  buildProviderEffortOption,
  checkHarnessProviderCompatibility,
  type AgentProviderBinding,
} from './agent-providers'
import type { ModelProvider } from './providers'
import type { HarnessId, SessionProviderView } from './thread'

export function providerViewOf(value: unknown): SessionProviderView | null {
  const choice = typeof value === 'string' ? decodeProviderModelChoice(value) : null
  return choice ? { providerId: choice.providerId, model: choice.modelId } : null
}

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

/** Provider identity must survive pool deduplication, pins and host handoff. */
export function boundWorkflowModels(
  harness: HarnessId,
  bindings: readonly AgentProviderBinding[],
  providers: ReadonlyMap<string, ModelProvider>,
) {
  return boundModelProviders(harness, bindings, providers).flatMap(
    ({ provider, mainModel, protocol }) =>
      providerModelEntries(provider, mainModel ?? '').map((model) => {
        const level = buildProviderEffortOption(harness, model, null, protocol)
        return {
          value: encodeProviderModelChoice(provider.id, model.id),
          name: provider.name + ' · ' + (model.name || model.id),
          efforts: level?.choices?.map((c) => c.value) ?? [],
        }
      }),
  )
}
