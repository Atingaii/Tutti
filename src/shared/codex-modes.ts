// Ultra and Persistent are modes of Codex itself: it sends the model another level for them, so the
// levels a provider lists for its API end below them.

import type { ProviderModel } from './providers'

const CODEX_MODES = ['ultra', 'persistent']

/** Whether the levels of `model` are the provider's list, and not what the user set. */
export function hasListedLevels(model: Partial<ProviderModel> | null | undefined): boolean {
  return (
    Boolean(model?.reasoningLevels?.length) &&
    model?.userModified !== true &&
    model?.source !== 'custom'
  )
}

/** `listed` with the modes among `own`, Codex's levels for the model. They stand above `max`. */
export function withCodexModes(listed: readonly string[], own: readonly string[]): string[] {
  if (!listed.includes('max')) return [...listed]
  return [...listed, ...CODEX_MODES.filter((mode) => own.includes(mode) && !listed.includes(mode))]
}
