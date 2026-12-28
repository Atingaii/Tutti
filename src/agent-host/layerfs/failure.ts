import type { LayerReason } from '@shared/layerfs'
import { HostError } from '../errors'

/** Native diagnostics can contain paths and suggested commands. Only a reason crosses the port. */
export class LayerError extends HostError {
  constructor(readonly reason: LayerReason) {
    super('invalid_params', `LayerFS: ${reason}`, { layerfs: reason })
  }
}

export function requireLayer(value: unknown, reason: LayerReason = 'unknown'): asserts value {
  if (!value) throw new LayerError(reason)
}

export function layerReason(error: unknown, fallback: LayerReason = 'unknown'): LayerReason {
  if (error instanceof LayerError) return error.reason
  const code = (error as NodeJS.ErrnoException | null)?.code
  return code === 'ENOSPC' || code === 'EDQUOT' ? 'space' : fallback
}

export function isRow(value: unknown): value is Record<string, unknown> {
  return !!value && typeof value === 'object' && !Array.isArray(value)
}

export function isCommit(id: unknown): id is string {
  return typeof id === 'string' && /^[0-9a-f]{66}$/.test(id)
}

export function isOid(id: unknown): id is string {
  return typeof id === 'string' && /^[0-9a-f]{40}$/.test(id)
}

export const layerId = (value: unknown): value is string =>
  typeof value === 'string' &&
  /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/.test(value)
