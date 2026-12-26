import type { ProviderDiscoveredModel, ProviderModel } from '@shared/providers'

// Some gateways list an id backwards with this prefix only for Anthropic clients.
const PREFIX = 'claude-fable-5-dd-'

function listedId(id: string, listed: ReadonlySet<string>): string | null {
  if (!id.startsWith(PREFIX)) return null
  const real = [...id.slice(PREFIX.length)].reverse().join('')
  return real && listed.has(real) ? real : null
}

/** Prefer the real row when both are listed. A second list can only confirm a name. */
export function listedModels(
  models: ProviderDiscoveredModel[],
  plain?: readonly ProviderDiscoveredModel[],
): ProviderDiscoveredModel[] {
  if (!models.some((model) => model.id.startsWith(PREFIX))) return models
  const listed = new Set(models.map((model) => model.id))
  const confirmed = new Set(plain?.map((model) => model.id))
  return models.flatMap((model) => {
    if (listedId(model.id, listed)) return []
    const id = listedId(model.id, confirmed)
    if (!id || confirmed.has(model.id)) return [model]
    const next = { ...model, id }
    if (next.name === model.id) delete next.name
    return [next]
  })
}

export function needsConfirmation(models: readonly ProviderDiscoveredModel[]): boolean {
  return models.some((model) => model.id.startsWith(PREFIX) && model.id.length > PREFIX.length)
}

/** Join saved rows in place. An existing real choice wins when both were edited. */
export function reconcileStoredIds(
  stored: readonly ProviderModel[],
  listed: ReadonlySet<string>,
): { models: readonly ProviderModel[]; renamed: Record<string, string> } {
  const renamed: Record<string, string> = {}
  const aliases = new Map<string, ProviderModel>()
  for (const model of stored) {
    const real = listedId(model.id, listed)
    if (!real) continue
    aliases.set(real, model)
    renamed[model.id] = real
  }
  if (!aliases.size) return { models: stored, renamed }

  const existing = new Set(stored.map((model) => model.id))
  const models = stored.flatMap((model) => {
    if (Object.hasOwn(renamed, model.id)) {
      const id = renamed[model.id]!
      if (existing.has(id)) return []
      const next = { ...model, id }
      if (next.name === model.id) delete next.name
      return [next]
    }
    const alias = aliases.get(model.id)
    if (!alias) return [model]
    const edited = alias.userModified && !model.userModified && model.source === 'synced'
    const next = edited ? { ...model, ...alias, id: model.id, source: model.source } : { ...model }
    next.price = model.price ?? alias.price
    if (next.name === alias.id) delete next.name
    return [next]
  })
  return { models, renamed }
}
