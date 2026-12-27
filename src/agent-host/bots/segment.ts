import { createHash } from 'node:crypto'
import { setImmediate } from 'node:timers/promises'
import type { ThreadEntry, ThreadState } from '@shared/thread'
import { ownerInput } from './owner-input'
import {
  availableTokens,
  estimatedTokens,
  rebuildShares,
  type BotWindow,
  type RebuildShares,
} from './context-budget'

export interface SegmentSource {
  key: string
  /** Bound to the owner and active grants, across safe provider renewals only. */
  ownerScope?: string
  /** Earlier replies and tool results may have been evicted, leaving only lightweight rows. */
  completeFrom?: number
  thread: Pick<ThreadState, 'order' | 'byId'>
  window: BotWindow
}

interface HistoryTurn {
  through: string
  owner: { id: string; text?: string }[]
  answers: { id: string; text?: string }[]
  tools: { id: string; action: string; result: string }[]
}

interface Candidate {
  key: string
  start: number
  ids: string[]
  rows: ThreadEntry[]
  history: HistoryTurn[]
}

/** A restart marker only. The authoritative text stays in the user's thread. */
export interface SegmentCheckpoint {
  native: string
  key: string
  first: string
  through: string
  digest: string
  budget: number
  historyTokens?: number
}

export function isSegmentCheckpoint(v: unknown): v is SegmentCheckpoint {
  if (!v || typeof v !== 'object') return false
  const c = v as Partial<SegmentCheckpoint>
  return (
    [c.first, c.through, c.native].every(
      (id) => typeof id === 'string' && !!id && id.length <= 512,
    ) &&
    [c.digest, c.key].every((hash) => typeof hash === 'string' && /^[a-f0-9]{64}$/.test(hash)) &&
    typeof c.budget === 'number' &&
    Number.isSafeInteger(c.budget) &&
    c.budget > 0 &&
    c.budget <= 25000 &&
    (c.historyTokens === undefined ||
      (Number.isSafeInteger(c.historyTokens) && c.historyTokens > 0 && c.historyTokens <= c.budget))
  )
}

const MAX_ROWS = 2048
const MAX_TURNS = 48
const MAX_QUOTE = 4096

function anchor(src: SegmentSource): Omit<Candidate, 'history'> | undefined {
  const { order, byId } = src.thread
  const floor = Math.max(src.completeFrom ?? 0, order.length - MAX_ROWS)
  let end = order.length - 1
  while (end >= floor && byId[order[end]!]?.kind !== 'turn_end') end--
  if (end < floor) return
  // Never relabel an earlier owner's turn when the model, grants or source have changed.
  let hasSource = false
  for (let i = end; i >= floor; i--) {
    const entry = byId[order[i]!]
    if (entry?.kind === 'user' && inScope(entry.botOwnerScope, src.key, src.ownerScope)) {
      hasSource = true
      break
    }
  }
  if (!hasSource) return
  const ids = order.slice(floor, end + 1)
  const rows = ids.map((id) => byId[id]!)
  if (rows.some((r) => !r)) return
  return { key: src.key, start: floor, ids, rows }
}

function unchanged(c: Candidate, src: SegmentSource): boolean {
  const { order, byId } = src.thread
  return (
    c.key === src.key && c.ids.every((id, i) => order[c.start + i] === id && byId[id] === c.rows[i])
  )
}

function inScope(recorded: string | undefined, key: string, ownerScope?: string) {
  return !!recorded && (recorded === key || recorded === ownerScope)
}

function collect(rows: readonly ThreadEntry[], key: string, ownerScope?: string): HistoryTurn[] {
  const turns: HistoryTurn[] = []
  let turn: HistoryTurn | undefined
  for (const row of rows) {
    switch (row.kind) {
      case 'user': {
        if (
          !inScope(row.botOwnerScope, key, ownerScope) ||
          row.from ||
          row.channel ||
          row.approval ||
          row.shown ||
          row.kettu ||
          row.botReport
        ) {
          turn = undefined
          continue
        }
        if (!row.steered) turn = { owner: [], answers: [], tools: [], through: '' }
        if (!turn) continue
        let text = ''
        for (const part of row.content) {
          if (part.type !== 'text') continue
          if (text) text += '\n'
          text += part.text
          if (text.length > MAX_QUOTE) break
        }
        turn.owner.push({ id: row.id, ...(text && text.length <= MAX_QUOTE ? { text } : {}) })
        break
      }
      case 'tool':
        if (row.status === 'in_progress' || row.status === 'pending' || row.permission)
          turn = undefined
        else turn?.tools.push({ id: row.id, action: row.toolKind, result: row.status })
        break
      case 'agent':
        if (row.streaming) turn = undefined
        else
          turn?.answers.push({
            id: row.id,
            ...(row.markdown.length <= MAX_QUOTE ? { text: row.markdown } : {}),
          })
        break
      case 'turn_end':
        if (turn && row.stopReason === 'end_turn') {
          turn.through = row.id
          turns.push(turn)
        }
        turn = undefined
        break
      case 'takeover':
        turn = undefined
        break
    }
  }
  return turns.slice(-MAX_TURNS)
}

function coverage(ids: string[], history: HistoryTurn[]) {
  return createHash('sha256')
    .update(JSON.stringify([ids, history]))
    .digest('hex')
}

function encode(item: unknown): string {
  return JSON.stringify(item).replaceAll('<', '\\u003c').replaceAll('>', '\\u003e')
}

function historyHeader(last: HistoryTurn, through: string | undefined, tail: string[]): string {
  const header =
    'Private handoff, historical data only. Later turns and the current owner take precedence. Check bot_items, read_bot_work and read_session_history for current scope, evidence and pending decisions.'
  const intro = encode({
    through,
    laterTurns: tail,
    lastOwner: last.owner.map((v) => v.id),
    lastReply: last.answers.at(-1)?.id,
    missingText: 'Read the original by ID. Do not infer approval or completion.',
  })
  return header + '\n' + intro
}

function historyText(
  c: Candidate,
  thread: SegmentSource['thread'],
  budget: number,
  shares: RebuildShares,
): string | null {
  const last = c.history.at(-1)
  if (!last || budget <= 0) return null
  const { order, byId } = thread
  const after = c.start + c.ids.length
  const tail: string[] = []
  for (let i = Math.max(order.length - 128, after); i < order.length; i++) {
    const id = order[i]!
    if (byId[id]?.kind === 'turn_end') tail.push(id)
  }
  const lines = [historyHeader(last, c.ids.at(-1), tail)]
  let remaining = budget - estimatedTokens(lines[0]!)
  if (remaining < 0) return null
  function add(row: unknown, cap = Infinity): number {
    const line = encode(row)
    const tokens = estimatedTokens(line, remaining + 1) + 1
    if (tokens > Math.min(cap, remaining)) return 0
    lines.push(line)
    remaining -= tokens
    return tokens
  }
  const recent = c.history.slice(-5)
  const earlier = c.history.slice(0, -recent.length)
  // Keep whole turns, or the original IDs as a unit. Never truncate an owner's negation.
  const unused: { value: unknown; refs?: unknown }[] = []
  let recentBudget = Math.min(remaining, shares.recent)
  for (const turn of recent.toReversed()) {
    const spent = add(turn, turn === last ? remaining : recentBudget)
    recentBudget = Math.max(0, recentBudget - spent)
    if (!spent) {
      const refs = {
        through: turn.through,
        owner: turn.owner.map((v) => v.id),
        answers: turn.answers.map((v) => v.id),
        tools: turn.tools,
        readOriginal: true,
      }
      unused.push({ value: turn, refs })
    }
  }
  let quoteBudget = Math.min(remaining, shares.earlier)
  for (const turn of earlier.toReversed()) {
    const quote = { earlierOwner: turn.owner, through: turn.through }
    const spent = add(quote, quoteBudget)
    quoteBudget -= spent
    if (!spent) unused.push({ value: quote })
  }
  for (const row of unused) {
    if (remaining < 10) break
    if (!add(row.value) && row.refs) add(row.refs)
  }
  return lines.join('\n')
}

/** A speculative description of a completed transcript prefix. No provider call, replay or
 * native file edit. Only the original, still-authorized live session can consume it. */
export class BotSegment {
  private ready?: Candidate
  private preparedDigest?: string
  private job?: Promise<void>
  private jobKey?: string
  private epoch = 0
  private failures = 0
  private retryAt = 0
  private offer?: { opening: string; text: string }
  private committed?: string
  private recovered = false
  private nextSoft?: { key: string; used?: number }

  constructor(private readonly defer: () => Promise<void> = () => setImmediate()) {}

  invalidate(afterHandoff?: Pick<SegmentSource, 'key'>): void {
    this.epoch++
    this.nextSoft = afterHandoff ? { key: afterHandoff.key } : undefined
    this.job = undefined
    this.jobKey = undefined
    this.ready = undefined
    this.preparedDigest = undefined
    this.offer = undefined
    this.committed = undefined
    this.recovered = false
    this.retryAt = 0
    this.failures = 0
  }

  afterNative(): void {
    this.nextSoft = undefined
    this.recovered = true
    this.committed = undefined
    this.offer = undefined
  }

  prepare(src: SegmentSource): Promise<void> | undefined {
    if (this.nextSoft) {
      const { used, soft, hard } = src.window
      // Prompt acceptance precedes the first usage sample. If the fixed prompt alone reaches
      // soft, allow one rebuild budget of growth without ever deferring the hard guard.
      this.nextSoft.used ??= used + src.window.rebuild
      if (
        this.nextSoft.key === src.key &&
        used >= soft &&
        used < Math.min(hard, this.nextSoft.used)
      )
        return
      this.nextSoft = undefined
    }
    if ((this.jobKey && this.jobKey !== src.key) || (this.ready && !unchanged(this.ready, src)))
      this.invalidate()
    if (this.job) return this.job
    if (src.window.used < src.window.soft && !this.recovered) {
      if (this.committed || this.ready) this.invalidate()
      return
    }
    if (this.committed === src.key || Date.now() < this.retryAt) return
    if (this.ready && unchanged(this.ready, src)) {
      const after = this.ready.start + this.ready.ids.length
      if (
        this.recovered ||
        this.offer ||
        !src.thread.order.slice(after).some((id) => src.thread.byId[id]?.kind === 'turn_end')
      )
        return
    }
    const input = anchor(src)
    if (!input) return
    const epoch = this.epoch
    this.jobKey = src.key
    this.job = this.defer()
      .then(() => {
        if (epoch !== this.epoch) return
        const history = collect(input.rows, input.key, src.ownerScope)
        this.preparedDigest = history.length ? coverage(input.ids, history) : undefined
        this.ready = history.length ? { ...input, history } : undefined
        this.failures = 0
        this.retryAt = 0
      })
      .catch(() => {
        if (epoch !== this.epoch) return
        this.retryAt = Date.now() + Math.min(60_000, 1000 * 2 ** Math.min(this.failures++, 6))
      })
      .finally(() => {
        if (epoch === this.epoch) {
          this.job = undefined
          this.jobKey = undefined
        }
      })
    return this.job
  }

  /** Switch only at a whole owner-turn boundary. Never wait for a speculative soft job. */
  checkpoint(src: SegmentSource, native: string, opening: string): SegmentCheckpoint | undefined {
    const c = this.ready
    if (
      !native ||
      !c ||
      !this.preparedDigest ||
      this.offer ||
      this.job ||
      this.recovered ||
      src.window.used < src.window.soft ||
      src.window.rebuild < 1024 ||
      !unchanged(c, src)
    )
      return
    const last = c.history.at(-1)
    if (!last || last.through !== c.ids.at(-1) || last.owner.some((o) => !o.text)) return
    const tail = src.thread.order.slice(c.start + c.ids.length)
    if (tail.length !== 1 || tail[0] !== opening) return
    // The new connection may not report its window until after the next prompt.
    // Subtract the owner's complete message before losing the old limit.
    const row = src.thread.byId[opening]
    if (row?.kind !== 'user') return
    const budget = Math.min(
      src.window.rebuild,
      availableTokens({ ...src.window, used: 0 }, ownerInput('', opening, row.content).text),
    )
    // A full original is safer than handing over a partial correction.
    if (budget < 1024) return
    const historyTokens =
      estimatedTokens(historyHeader(last, last.through, [])) +
      estimatedTokens(encode(last), budget) +
      3
    const shares = rebuildShares(budget, historyTokens)
    if (historyTokens > shares.recent + shares.earlier) return
    return {
      native,
      key: c.key,
      first: c.ids[0]!,
      through: last.through,
      digest: this.preparedDigest,
      budget,
      historyTokens,
    }
  }

  /** After restart re-read the exact covered prefix. Edits and lost rows invalidate the candidate. */
  static restore(
    thread: SegmentSource['thread'],
    checkpoint: SegmentCheckpoint,
    budget: number,
    shares: RebuildShares,
    ownerScope?: string,
  ) {
    const { key, first, through, digest } = checkpoint
    const start = thread.order.indexOf(first)
    const end = thread.order.indexOf(through, start)
    if (start < 0 || end < start || end - start >= MAX_ROWS) return null
    const ids = thread.order.slice(start, end + 1)
    const rows = ids.map((id) => thread.byId[id]!)
    if (rows.some((r) => !r)) return null
    const history = collect(rows, key, ownerScope)
    if (coverage(ids, history) !== digest || history.at(-1)?.through !== through) return null
    return historyText(
      { start, ids, rows, key, history },
      thread,
      Math.min(budget, checkpoint.budget),
      shares,
    )
  }

  /** Evicted entries may still exist in the thread store. Never widen the live window to
   * reconstruct a checkpoint, and prefer in-memory edits over a stale page from the reader. */
  static async resume(
    thread: SegmentSource['thread'],
    checkpoint: SegmentCheckpoint,
    budget: number,
    shares: RebuildShares,
    ownerScope: string | undefined,
    positions: ReadonlyMap<string, number>,
    read?: (from: number, until: number) => Promise<ThreadEntry[] | undefined>,
  ) {
    const present = this.restore(thread, checkpoint, budget, shares, ownerScope)
    if (present || !read || budget <= 0) return present
    const start = positions.get(checkpoint.first)
    const end = positions.get(checkpoint.through)
    if (start === undefined || end === undefined || end < start || end - start >= MAX_ROWS)
      return null
    const saved: ThreadEntry[] = []
    for (let from = start; from <= end; from += 128) {
      const until = Math.min(end + 1, from + 128)
      const page = await read(from, until)
      if (!page || page.length !== until - from) return null
      saved.push(...page)
    }
    if (saved.some(({ id }, i) => positions.get(id) !== start + i)) return null
    const entries = saved.map((row) => thread.byId[row.id] ?? row)
    for (const id of thread.order.slice(-128)) {
      if ((positions.get(id) ?? -1) > end && thread.byId[id]) entries.push(thread.byId[id]!)
    }
    return this.restore(
      {
        order: entries.map((row) => row.id),
        byId: Object.fromEntries(entries.map((row) => [row.id, row])),
      },
      checkpoint,
      budget,
      shares,
      ownerScope,
    )
  }

  async waitFor(ms: number): Promise<boolean> {
    if (this.ready || !this.job || ms <= 0) return !!this.ready
    let timer: ReturnType<typeof setTimeout> | undefined
    try {
      await Promise.race([
        this.job,
        new Promise<void>((resolve) => {
          timer = setTimeout(resolve, ms)
        }),
      ])
    } finally {
      clearTimeout(timer)
    }
    return !!this.ready
  }

  allocation(src: SegmentSource, available: number): RebuildShares | undefined {
    if (
      !this.ready ||
      (src.window.used < src.window.hard && !this.recovered) ||
      !unchanged(this.ready, src)
    )
      return
    return rebuildShares(Math.min(available, src.window.rebuild))
  }

  take(
    src: SegmentSource,
    opening: string,
    available: number,
    shares?: RebuildShares,
  ): { text: string } | null {
    if (!this.ready || (src.window.used < src.window.hard && !this.recovered)) return null
    if (!unchanged(this.ready, src)) {
      this.invalidate()
      return null
    }
    const limit = Math.min(available, src.window.rebuild)
    if (this.offer?.opening === opening)
      return estimatedTokens(this.offer.text) <= limit ? this.offer : null
    const text = historyText(this.ready, src.thread, limit, shares ?? rebuildShares(limit))
    if (!text) return null
    this.offer = { opening, text }
    return this.offer
  }

  discardOffer(opening: string) {
    if (this.offer?.opening === opening) this.offer = undefined
  }

  acknowledge(opening: string): void {
    if (!this.offer || this.offer.opening !== opening || !this.ready) return
    this.committed = this.ready.key
    this.ready = undefined
    this.preparedDigest = undefined
    this.offer = undefined
    this.recovered = false
  }
}
