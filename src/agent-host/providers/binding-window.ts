// The context window of a provider's model for the agent it is bound to.

import { CONTEXT_WINDOW_PRESETS, type AgentProviderBinding } from '@shared/agent-providers'
import type { ModelProvider } from '@shared/providers'
/**
 * The window set for this provider in Settings. Settings offers only the presets, so any other
 * size came with an imported configuration, where it was written for the model beside it.
 */
function bindingWindow(binding: AgentProviderBinding, modelId: string): number | null {
  const size = binding.contextWindow
  if (typeof size !== 'number' || size <= 0) return null
  return CONTEXT_WINDOW_PRESETS.includes(size) ||
    !binding.mainModel ||
    binding.mainModel === modelId
    ? size
    : null
}

/** Only apply a non-preset override to the model it was imported with. */
export function resolveBindingContextWindow(
  provider: ModelProvider,
  binding: AgentProviderBinding,
  modelId: string,
): number | null {
  const set = bindingWindow(binding, modelId)
  if (set !== null) return set
  const found = provider.models.find((m) => m.id === modelId)
  if (typeof found?.contextWindow === 'number' && found.contextWindow > 0) {
    return found.contextWindow
  }
  return null
}
