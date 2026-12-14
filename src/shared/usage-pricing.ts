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

const TRAILING_VARIANT = /-(?:extra-high|minimal|low|medium|high|xhigh|max|thinking|tiered|[a-z])$/

/**
 * Finds the public API pricing for a normalized model name: tries exact match, strips trailing
 * date, strips reasoning effort / thinking / routing suffixes, and finally falls back to `-preview`.
 * Returns null for any model not listed in `PRICES`.
 */
export function priceFor(model: string, list: PriceList = PRICES): ModelPrice | null {
  if (!model) return null
  if (Object.hasOwn(list.models, model)) return list.models[model]!

  const dated = model.replace(/-\d{8}$/, '')
  if (dated !== model && Object.hasOwn(list.models, dated)) return list.models[dated]!

  // Strip trailing reasoning effort, thinking, or internal routing suffixes (e.g. -high, -n).
  let base = dated
  for (let i = 0; i < 3; i++) {
    const next = base.replace(TRAILING_VARIANT, '')
    if (next === base) break
    base = next
    if (Object.hasOwn(list.models, base)) return list.models[base]!
  }

  if (list.models[`${base}-preview`]) return list.models[`${base}-preview`]!
  return null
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
