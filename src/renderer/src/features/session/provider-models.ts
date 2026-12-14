import type { ModelProvider } from '@shared/providers'
export { boundModelProviders, providerModelEntries } from '@shared/bound-models'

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
