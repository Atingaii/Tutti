import prices from './usage-prices.json'

/** One model's prices, in dollars per token. */
interface TokenRates {
  input: number
  output: number
  cacheRead: number
  cacheWrite: number
}

export interface ModelPrice extends TokenRates {
  /** The hour's cache writes, where LiteLLM prices them apart. */
  cacheWrite1h?: number
  /** Applies to the entire request when its total input exceeds 272,000 tokens. */
  above272k?: TokenRates
}

/** LiteLLM's chat models, cut by `tools/usage/update-prices.mjs` and keyed by `normalizeModel`. */
export interface PriceList {
  /** The date the snapshot was taken. */
  asOf: string
  models: Record<string, ModelPrice>
}

export let PRICES: PriceList = prices

export function applyPriceSnapshot(snapshot: PriceList): void {
  PRICES = { asOf: snapshot.asOf, models: { ...prices.models, ...snapshot.models } }
}

const EFFORTS = new Set([
  'minimal',
  'low',
  'medium',
  'high',
  'xhigh',
  'x-high',
  'extra-high',
  'max',
  'persistent',
  'none',
  'off',
])

const TRAILING_TAG =
  /(?:\s*\[[^\]]*\]|\s*\((?:extra-high|x-high|minimal|low|medium|high|xhigh|max|persistent|thinking|tiered|none|off)\))$/

/**
 * `gemini-4-helium` is the name some agents log for `gemini-helium`, the one the price list has.
 * Only effort and routing suffixes may follow, so a model with an entry of its own, such as
 * `gemini-4-helium-eap`, keeps its name.
 */
const HELIUM_ALIAS =
  /^gemini-4-helium(?=(?:[-:](?:extra-high|x-high|minimal|low|medium|high|xhigh|max|persistent|thinking|tiered|none|off))*$)/

/** The one name a stored model counts under, for rows written before its aliases were merged. */
export function canonicalModel(model: string): string {
  return model.replace(HELIUM_ALIAS, 'gemini-helium')
}

/**
 * One name per model across agents: lower-cased, without a provider prefix (`openai/`), a
 * reasoning effort (`/high`, `(persistent)`), a context tag (`[1m]`) or a date suffix
 * (`-20250929`, `-2026-03-05`), and with aliases merged.
 */
export function normalizeModel(name: string | null | undefined): string {
  let model = (name ?? '').trim().toLowerCase()
  for (let i = 0; i < 3; i++) {
    const next = model.replace(TRAILING_TAG, '').trim()
    if (next === model) break
    model = next
  }
  const parts = model.split('/').filter(Boolean)
  if (parts.length > 1 && EFFORTS.has(parts[parts.length - 1]!)) parts.pop()
  model = parts[parts.length - 1] ?? ''
  return canonicalModel(model.replace(/-\d{8}$/, '').replace(/-\d{4}-\d{2}-\d{2}$/, ''))
}

const TRAILING_VARIANT =
  /(?:[-:](?:extra-high|x-high|minimal|low|medium|high|xhigh|max|persistent|thinking|tiered|none|off)|-[a-z]|-\d{8}|-\d{4}-\d{2}-\d{2})$/

function lookupPrice(candidate: string, list: PriceList): ModelPrice | null {
  if (!candidate) return null
  const exact = Object.hasOwn(list.models, candidate) ? list.models[candidate] : undefined
  if (exact) return exact
  const dotted = candidate.replace(/(?<=\d)-(?=\d)/g, '.')
  if (dotted !== candidate && Object.hasOwn(list.models, dotted)) return list.models[dotted]!
  const dashed = candidate.replace(/(?<=\d)\.(?=\d)/g, '-')
  if (dashed !== candidate && Object.hasOwn(list.models, dashed)) return list.models[dashed]!
  return null
}

/**
 * Finds the public API pricing for a model name: tries exact match, normalizes provider/tag
 * wrappers, matches hyphen/dot version spelling, strips trailing reasoning effort / thinking /
 * routing / date suffixes, and finally falls back to `-preview`.
 * Returns null for any model not listed in `PRICES`.
 */
export function priceFor(model: string, list: PriceList = PRICES): ModelPrice | null {
  if (!model) return null
  const exact = Object.hasOwn(list.models, model) ? list.models[model] : undefined
  if (exact) return exact

  const normalized = normalizeModel(model)
  const direct = lookupPrice(normalized, list)
  if (direct) return direct

  // Strip trailing reasoning effort, thinking, routing, or date suffixes (e.g. -persistent, -high, -n).
  let base = normalized
  for (let i = 0; i < 4; i++) {
    const next = base.replace(TRAILING_VARIANT, '')
    if (next === base) break
    base = next
    const matched = lookupPrice(base, list)
    if (matched) return matched
  }

  return lookupPrice(`${base}-preview`, list)
}

/**
 * Estimates a single usage row's USD cost using reported log cost when present, otherwise API list
 * prices from `PRICES`. Returns null when the model is unpriced (never fabricates $0.00).
 */
export function estimateRowCost(row: {
  model: string
  input: number
  output: number
  reasoning: number | null
  cacheRead: number
  cacheWrite: number
  cacheWrite1h: number
  cost?: number | null
}): { costUsd: number | null; fromPriceList: boolean } {
  if (typeof row.cost === 'number' && Number.isFinite(row.cost) && row.cost >= 0) {
    return { costUsd: row.cost, fromPriceList: false }
  }
  const price = priceFor(row.model)
  if (!price) return { costUsd: null, fromPriceList: false }
  const reasoning = row.reasoning ?? 0
  const write1h = Math.min(Math.max(0, row.cacheWrite1h), Math.max(0, row.cacheWrite))
  const write5m = Math.max(0, row.cacheWrite - write1h)
  const hourPrice = price.cacheWrite1h ?? price.cacheWrite
  const cost =
    row.input * price.input +
    (row.output + reasoning) * price.output +
    row.cacheRead * price.cacheRead +
    write5m * price.cacheWrite +
    write1h * hourPrice
  return Number.isFinite(cost) && cost >= 0
    ? { costUsd: cost, fromPriceList: true }
    : { costUsd: null, fromPriceList: false }
}
