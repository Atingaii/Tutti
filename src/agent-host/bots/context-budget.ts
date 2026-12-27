import type { SessionUsage } from '@shared/thread'

type Usage = Pick<SessionUsage, 'used' | 'size' | 'pending'>
export interface BotWindow {
  window: number
  used: number
  effective: number
  soft: number
  hard: number
  rebuild: number
}

/** Starting shares for rebuilding a private prompt, in tokens after the owner's input. */
export function rebuildShares(tokens: number, historyTokens = 0) {
  const total = Math.max(0, Math.floor(tokens))
  const share = (percent: number) => Math.floor((total * percent) / 100)
  const recent = share(22)
  const earlier = share(20)
  const decisions = share(10)
  const items = share(10)
  const work = share(8)
  const handoff = total - recent - earlier - decisions - items - work
  // A complete correction may borrow summary space, never the ledger, brief or work budget.
  const borrowed = Math.min(handoff, Math.max(0, historyTokens - recent - earlier))
  return {
    handoff: handoff - borrowed,
    recent: recent + borrowed,
    earlier,
    decisions,
    items,
    work,
  }
}
export type RebuildShares = ReturnType<typeof rebuildShares>

function positive(n: number | null | undefined): n is number {
  return typeof n === 'number' && n > 0 && Number.isSafeInteger(n)
}

export function botWindow(
  usage?: Usage | null,
  maxOutput?: number | null,
  inputLimit?: number | null,
): BotWindow | null {
  if (
    !usage ||
    usage.pending ||
    !positive(usage.size) ||
    !Number.isSafeInteger(usage.used) ||
    usage.used < 0
  )
    return null
  const quarter = Math.floor(usage.size / 4)
  const reserve = positive(maxOutput) ? Math.min(maxOutput, quarter) : quarter
  const effective = usage.size - reserve
  const ceiling = positive(inputLimit) ? Math.min(inputLimit, effective) : effective
  const hard = Math.floor(Math.min(ceiling, effective * 0.95))
  const soft = Math.min(hard, Math.floor(effective * 0.6))
  return {
    window: usage.size,
    used: usage.used,
    effective: ceiling,
    soft,
    hard,
    rebuild: Math.min(25_000, Math.floor(soft * 0.2)),
  }
}

/** Conservative host-side text estimate. Only harness usage establishes window occupancy.
 * Count punctuation separately for JSON, and split long Latin words and numeric runs. */
export function estimatedTokens(text: string, stopAt = Infinity): number {
  let cost = 0
  let run = 0
  let space = false
  for (const c of text) {
    const point = c.codePointAt(0)!
    if (
      (point >= 65 && point <= 90) ||
      (point >= 97 && point <= 122) ||
      (point >= 48 && point <= 57)
    ) {
      if (run++ % 3 === 0) cost++
      space = false
    } else {
      run = 0
      if (point === 32 || point === 9) {
        if (!space) cost++
        space = true
      } else {
        space = false
        cost += point < 128 ? 1 : point < 65536 ? 2 : 3
      }
    }
    if (cost >= stopAt) break
  }
  return cost
}

export function availableTokens(window: BotWindow, ownerText: string): number {
  const available = Math.max(0, window.effective - window.used)
  if (!available) return 0
  // The owner's content always takes priority. Omit optional history before touching it.
  return Math.max(0, available - estimatedTokens(ownerText, available))
}
