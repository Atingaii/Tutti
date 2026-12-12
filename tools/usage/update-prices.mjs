// Release builds refresh the bundled snapshot. A signed workspace install runs the same
// conversion hourly against a private cache, independently of daemon release upgrades.

import { readFileSync, writeFileSync, renameSync, rmSync, mkdirSync } from 'node:fs'
import { dirname, resolve } from 'node:path'

export const SOURCE =
  'https://raw.githubusercontent.com/BerriAI/litellm/main/model_prices_and_context_window.json'
export const TARGET = resolve(import.meta.dirname, '../../src/agent-host/usage/prices.json')

const EFFORTS = new Set(['minimal', 'low', 'medium', 'high', 'xhigh', 'max', 'none'])

/** The app's `normalizeModel`; it stays here so the tool runs from a checkout with plain Node. */
function normalizeModel(name) {
  let model = (name ?? '').trim().toLowerCase()
  model = model.replace(/\[[^\]]*\]$/, '')
  const parts = model.split('/').filter(Boolean)
  if (parts.length > 1 && EFFORTS.has(parts[parts.length - 1])) parts.pop()
  model = parts[parts.length - 1] ?? ''
  return model.replace(/-\d{8}$/, '').replace(/-\d{4}-\d{2}-\d{2}$/, '')
}

const price = (value) => (typeof value === 'number' && Number.isFinite(value) ? value : 0)

/** @typedef {{ input: number, output: number, cacheRead: number, cacheWrite: number }} Rates */

/**
 * The chat models of LiteLLM's list that carry an input and an output price, keyed by
 * `normalizeModel`: an unprefixed name wins over a provider-prefixed one, and so does the first
 * alphabetically among names of the same kind, so the same list always cuts the same way.
 *
 * @param {Record<string, any>} source
 * @param {string} asOf
 * @returns {{ asOf: string, models: Record<string, Rates & { cacheWrite1h?: number, above272k?: Rates }> }}
 */
export function cutPrices(source, asOf) {
  const cut = new Map()
  for (const [name, entry] of Object.entries(source)) {
    if (entry?.mode !== 'chat') continue
    const input = entry.input_cost_per_token
    const output = entry.output_cost_per_token
    if (typeof input !== 'number' || typeof output !== 'number') continue
    const key = normalizeModel(name)
    if (!key || ['__proto__', 'constructor', 'prototype'].includes(key)) continue
    const prefixed = name.includes('/')
    const known = cut.get(key)
    if (known) {
      const wins = known.prefixed === prefixed ? known.name <= name : !known.prefixed
      if (wins) continue
    }
    const prices = {
      input,
      output,
      cacheRead: price(entry.cache_read_input_token_cost),
      cacheWrite: price(entry.cache_creation_input_token_cost),
    }
    const hour = entry.cache_creation_input_token_cost_above_1hr
    if (typeof hour === 'number' && Number.isFinite(hour)) prices.cacheWrite1h = hour
    const longInput = entry.input_cost_per_token_above_272k_tokens
    const longOutput = entry.output_cost_per_token_above_272k_tokens
    if (Number.isFinite(longInput) && Number.isFinite(longOutput)) {
      prices.above272k = {
        input: longInput,
        output: longOutput,
        cacheRead: entry.cache_read_input_token_cost_above_272k_tokens ?? prices.cacheRead,
        cacheWrite: entry.cache_creation_input_token_cost_above_272k_tokens ?? prices.cacheWrite,
      }
    }
    cut.set(key, { name, prefixed, prices })
  }
  const models = Object.create(null)
  for (const key of [...cut.keys()].sort()) models[key] = cut.get(key).prices
  return { asOf, models }
}

function sameModels(current, next) {
  return JSON.stringify(current?.models) === JSON.stringify(next.models)
}

function save(file, contents) {
  mkdirSync(dirname(file), { recursive: true })
  const temp = file + '.' + process.pid + '.tmp'
  try {
    writeFileSync(temp, contents, { flag: 'wx' })
    renameSync(temp, file)
  } finally {
    rmSync(temp, { force: true })
  }
}

function validRates(rates) {
  if (!rates) return false
  const values = [rates.input, rates.output, rates.cacheRead, rates.cacheWrite]
  if (rates.cacheWrite1h !== undefined) values.push(rates.cacheWrite1h)
  return values.every((rate) => Number.isFinite(rate) && rate >= 0 && rate <= 1)
}

function validSnapshot(snapshot) {
  return (
    /^\d{4}-\d{2}-\d{2}$/.test(snapshot?.asOf) &&
    snapshot.models &&
    !Array.isArray(snapshot.models) &&
    Object.keys(snapshot.models).length >= 100 &&
    Object.values(snapshot.models).every(
      (price) =>
        validRates(price) && (price.above272k === undefined || validRates(price.above272k)),
    )
  )
}

async function main() {
  const ifChanged = process.argv.includes('--if-changed')
  const index = process.argv.indexOf('--target')
  const local = index !== -1
  const file = local ? resolve(process.argv[index + 1]) : TARGET
  let current = null
  try {
    current = JSON.parse(readFileSync(file, 'utf8'))
  } catch {
    // Initial install or a damaged cache.
  }
  if (!validSnapshot(current)) current = null
  const headers = {}
  if (local && current?.etag && /^(?:W\/)?"[a-f0-9]{32,128}"$/i.test(current.etag)) {
    headers['If-None-Match'] = current.etag
  }
  const response = await fetch(SOURCE, {
    headers,
    signal: AbortSignal.timeout(30000),
    redirect: 'error',
  })
  if (response.status === 304) {
    console.log('Prices unchanged')
    return
  }
  if (!response.ok || Number(response.headers.get('content-length')) > 16777216)
    throw new Error('Price list unavailable')
  const raw = await response.text()
  if (raw.length > 16777216) throw new Error('Oversized price list')
  const next = cutPrices(JSON.parse(raw), new Date().toISOString().slice(0, 10))
  const etag = response.headers.get('etag')
  if (local && etag) Object.assign(next, { etag })
  if (!validSnapshot(next)) throw new Error('Incomplete or malformed price list')
  // A retired model can still account for historical usage.
  const models = { ...current?.models, ...next.models }
  next.models = Object.fromEntries(
    Object.keys(models)
      .sort()
      .map((key) => [key, models[key]]),
  )
  if (ifChanged && sameModels(current, next) && (!local || (current.etag ?? null) === etag)) {
    console.log('Prices unchanged')
    return
  }
  save(file, `${JSON.stringify(next, null, 2)}\n`)
  console.log(`Wrote ${Object.keys(next.models).length} model prices as of ${next.asOf}`)
}

// The managed timer launches this file through the current release symlink.
if (import.meta.main) {
  try {
    await main()
  } catch (error) {
    console.warn(
      '::warning::Could not refresh LiteLLM prices, keeping previous snapshot.',
      error.message,
    )
    if (process.argv.includes('--target')) process.exitCode = 1
  }
}
