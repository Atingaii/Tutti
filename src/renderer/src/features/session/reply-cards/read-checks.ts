import { stateOf, type CardState, type ReplyCard } from '@shared/reply-cards'

export interface Check {
  name: string
  state: CardState
  /** How long it took, and how many of how many passed. */
  aside: string
  /** What went wrong; lines after the first, split at a written "\n", are output. */
  detail: string
  /** How many checks the row stands for. */
  count: number
  /** A fraction can describe an unfinished group as well as a final result. */
  parts: { passed: number; remaining: number } | null
}

const DURATION = /^[\d.,]+\s*(?:ms|s|sec|min|m|秒|毫秒|分|分钟|小时)$/i
const PART = /(\d+)\s*\/\s*(\d+)/
const IS_PART = /(?:^|\s)\d+\s*\/\s*\d+(?:\s*(?:项|个|条|tests?|checks?))?(?:$|[，,\s])/i

const withoutPart = (cell: string): string =>
  cell.replace(PART, '').replace(/^\s*(?:项|个|条|tests?|checks?)?[\s，,]*/i, '')

export function readChecks(card: ReplyCard): Check[] {
  const head = card.head ?? []
  const columns = head.map((_, i) => i).slice(1)
  const stateColumn =
    columns.find(
      (i) => card.rows.length > 0 && card.rows.every((row) => stateOf(row[i]) !== null),
    ) ??
    columns.find((i) => /^(?:状态|结果|status|result|state)$/i.test(head[i]!)) ??
    1
  const countColumn = columns.find((i) => /^(?:数量|项数|个数|count|tests|cases)$/i.test(head[i]!))
  return card.rows.map((row) => {
    const said = row[stateColumn] ?? ''
    const rest = columns
      .filter((i) => i !== stateColumn && i !== countColumn)
      .map((i) => row[i] ?? '')
      .filter((cell) => cell !== '')
    const partCell = [said, ...rest].find((cell) => IS_PART.test(cell))
    const match = PART.exec(partCell ?? '')
    const [got, of] = match ? [Number(match[1]), Number(match[2])] : [0, 0]
    const part = Number.isSafeInteger(of) && of > 0 && got <= of ? match : null
    const count = countColumn === undefined ? 1 : Number.parseInt(row[countColumn] ?? '', 10)
    let state = stateOf(said) ?? stateOf(withoutPart(said))
    if (part && got < of && (state === null || state === 'ok')) state = 'bad'
    state ??= part ? 'ok' : 'wait'
    // Beside "failed" the first number may be what failed or what passed: failures are the fewer.
    const saysBad = part !== null && said.includes(part[0]) && stateOf(withoutPart(said)) === 'bad'
    const remaining = !part ? 0 : saysBad ? Math.min(got, of - got) || of - got : of - got
    const took = rest.find((cell) => DURATION.test(cell))
    const alone = part !== null && !rest.some((cell) => cell.includes(part[0]) && cell !== part[0])
    return {
      name: row[0] ?? '',
      state,
      aside: [alone ? `${of - remaining}/${of}` : '', took ?? ''].filter(Boolean).join(' · '),
      detail: rest
        .filter(
          (cell) =>
            cell !== took &&
            cell !== part?.[0] &&
            !(state === 'ok' && /^(?:全部)?通过$|^(?:all )?pass(?:ed)?$/i.test(cell)),
        )
        .join(' · '),
      count: !part && Number.isSafeInteger(count) && count > 0 ? count : 1,
      parts: part ? { passed: of - remaining, remaining } : null,
    }
  })
}

export const PARTS = ['bad', 'warn', 'run', 'ok', 'wait'] as const

export function countChecks(checks: readonly Check[]): Record<(typeof PARTS)[number], number> {
  const sum = { bad: 0, warn: 0, run: 0, ok: 0, wait: 0 }
  for (const { state, count, parts } of checks) {
    if (!parts) sum[state] += count
    else {
      sum[state === 'warn' ? 'warn' : 'ok'] += parts.passed
      sum[state === 'run' || state === 'wait' ? state : 'bad'] += parts.remaining
    }
  }
  return sum
}
