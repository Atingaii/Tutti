import { watchFile, unwatchFile } from 'node:fs'
import { readFile, stat } from 'node:fs/promises'
import path from 'node:path'
import { PRICES, type ModelPrice, type PriceList } from './model'

function validRate(rate: number): boolean {
  return Number.isFinite(rate) && rate >= 0 && rate <= 1
}

function validPrice(price: ModelPrice): boolean {
  return !!price && [price.input, price.output, price.cacheRead, price.cacheWrite].every(validRate)
}

export function watchPrices(db: string, apply: (snapshot: PriceList) => void): () => void {
  const file = path.join(path.dirname(db), 'prices.json')
  let revision = 0
  async function refresh(): Promise<void> {
    const ticket = ++revision
    try {
      if ((await stat(file)).size > 2 * 1024 * 1024) return
      const next = JSON.parse(await readFile(file, 'utf8')) as PriceList
      if (ticket !== revision || !/^\d{4}-\d{2}-\d{2}$/.test(next.asOf) || next.asOf < PRICES.asOf)
        return
      if (!next.models || Array.isArray(next.models) || Object.keys(next.models).length < 100)
        return
      for (const model of Object.values(next.models)) {
        if (
          !validPrice(model) ||
          (model.cacheWrite1h !== undefined && !validRate(model.cacheWrite1h)) ||
          (model.above272k !== undefined && !validPrice(model.above272k))
        )
          return
      }
      apply(next)
    } catch {
      // The first hourly check may not have run yet. Keep the last usable or bundled prices.
    }
  }
  const load = (): void => void refresh()
  watchFile(file, { persistent: false, interval: 30000 }, load)
  load()
  return () => {
    revision++
    unwatchFile(file, load)
  }
}
