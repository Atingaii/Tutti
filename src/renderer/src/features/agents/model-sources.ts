import type { AgentStatus } from '@shared/agent-host'
import {
  interactiveProviderChoice,
  nativeModelSource,
  resolveProviderRoute,
  type AgentProvidersConfig,
} from '@shared/agent-providers'
import type { ModelProvider } from '@shared/providers'

// Only count a configured API with an enabled, routable model. No network
// request is needed to render an agent row or to open the model picker.
export function modelSources(
  status: AgentStatus | undefined,
  config: AgentProvidersConfig | undefined,
  providers: readonly ModelProvider[],
) {
  const choice = config ? interactiveProviderChoice(config, status?.signIn === 'required') : null
  const source = nativeModelSource(status, config)
  if (!status || !config || !source.isolated || source.official || choice?.kind === 'official')
    return { ...source, choice, custom: null, models: null, apiProblem: false }

  const candidates = config.bindings.flatMap((binding) => {
    if (choice && choice.providerId !== binding.providerId) return []
    const p = providers.find((item) => item.id === binding.providerId)
    if (!p || (!p.isLocal && p.authKind !== 'none' && !p.key.set)) return []
    if (p.status.state !== 'connected' && p.status.state !== 'unknown') return []
    const requested = choice?.model?.trim() || binding.mainModel?.trim()
    const model = p.models.find(
      (m) =>
        (!requested || m.id === requested) &&
        m.enabled &&
        !m.missingUpstream &&
        resolveProviderRoute(status.harnessId, p, binding, m).kind !== 'unavailable',
    )
    if (model) return [{ provider: p, model: model.id }]
    if (
      p.models.length ||
      !requested ||
      resolveProviderRoute(status.harnessId, p, binding).kind === 'unavailable'
    )
      return []
    return [{ provider: p, model: requested }]
  })
  // Multiple bindings need an explicit selection. Never switch payment sources
  // when a saved default becomes unavailable.
  const single =
    config.bindings.length === 1 && !status.credentialExpired ? candidates[0] : undefined
  const resolved =
    single && !choice
      ? {
          kind: 'provider' as const,
          providerId: single.provider.id,
          model: single.model,
        }
      : choice
  return {
    ...source,
    choice: resolved,
    apiProblem: choice?.kind === 'provider' && !candidates.length,
    models:
      candidates.map(({ provider, model }) => provider.name + ' · ' + model).join(', ') || null,
    custom: candidates.map(({ provider }) => provider.name).join(' · ') || null,
  }
}
