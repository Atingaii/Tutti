export function sortKeys(value: unknown): unknown {
  if (Array.isArray(value)) return value.map(sortKeys)
  if (typeof value !== 'object' || value === null) return value
  const entry = value as Record<string, unknown>
  const out: Record<string, unknown> = Object.create(null)
  for (const key of Object.keys(entry).sort()) {
    if (entry[key] !== undefined) out[key] = sortKeys(entry[key])
  }
  return out
}
