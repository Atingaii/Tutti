import { isCurrency, toNumber, unitOf } from '@shared/reply-cards'

const UNITS = new Map<string, readonly [unit: string, factor: number]>([
  ['B', ['B', 1]],
  ['KB', ['B', 1e3]],
  ['MB', ['B', 1e6]],
  ['GB', ['B', 1e9]],
  ['TB', ['B', 1e12]],
  ['KIB', ['B', 1024]],
  ['MIB', ['B', 1024 ** 2]],
  ['GIB', ['B', 1024 ** 3]],
  ['TIB', ['B', 1024 ** 4]],
  ['K', ['', 1e3]],
  ['M', ['', 1e6]],
  ['万', ['', 1e4]],
  ['亿', ['', 1e8]],
])

/** Values on a common scale, with NaN for blanks. Incompatible units have no common scale. */
export function comparableValues(cells: readonly string[]): number[] | null {
  const values: number[] = []
  let commonUnit: string | undefined
  for (const text of cells) {
    const cell = text.trim()
    if (cell === '') {
      values.push(Number.NaN)
      continue
    }
    const prefix = /^[~≈<>+\-−]*\s*([^\d\s.]+)/.exec(cell)?.[1] ?? ''
    const unit = unitOf(cell) || (isCurrency(prefix) ? prefix : '')
    const [base, factor] = UNITS.get(unit.toUpperCase()) ?? [unit, 1]
    const value = toNumber(cell.replaceAll('−', '-')) * factor
    if (!Number.isFinite(value) || (commonUnit !== undefined && commonUnit !== base)) return null
    values.push(value)
    commonUnit = base
  }
  return values
}
