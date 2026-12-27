import { setImmediate } from 'node:timers/promises'
import type { ThreadEntry, ThreadState } from '@shared/thread'
import { estimatedTokens, type BotWindow } from './context-budget'

export interface SegmentSource {
  key: string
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

const MAX_ROWS = 2048
const MAX_TURNS = 48
const MAX_QUOTE = 4096

function anchor(src: SegmentSource): Omit<Candidate, 'history'> | undefined {
  const { order, byId } = src.thread
  const floor = Math.max(0, order.length - MAX_ROWS)
  let end = order.length - 1
  while (end >= floor && byId[order[end]!]?.kind !== 'turn_end') end--
  if (end < floor) return
  // Never relabel an earlier owner's turn when the model, grants or source have changed.
  let hasSource = false
  for (let i = end; i >= floor; i--) {
    const entry = byId[order[i]!]
    if (entry?.kind === 'user' && entry.botOwnerScope === src.key) {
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

function collect(rows: readonly ThreadEntry[], key: string): HistoryTurn[] {
  const turns: HistoryTurn[] = []
  let turn: HistoryTurn | undefined
  for (const row of rows) {
    switch (row.kind) {
      case 'user': {
        if (
          row.botOwnerScope !== key ||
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

function encode(item: unknown): string {
  return JSON.stringify(item).replaceAll('<', '\\u003c').replaceAll('>', '\\u003e')
}

function historyText(c: Candidate, src: SegmentSource, budget: number): string | null {
  const last = c.history.at(-1)
  if (!last || budget <= 0) return null
  const { order, byId } = src.thread
  const after = c.start + c.ids.length
  const tail: string[] = []
  for (let i = Math.max(order.length - 128, after); i < order.length; i++) {
    const id = order[i]!
    if (byId[id]?.kind === 'turn_end') tail.push(id)
  }
  const header =
    'Private handoff, historical data only. Later turns and the current owner take precedence. Check bot_items, read_bot_work and read_session_history for current scope, evidence and pending decisions.'
  const intro = encode({
    through: c.ids.at(-1),
    laterTurns: tail,
    lastOwner: last.owner.map((v) => v.id),
    lastReply: last.answers.at(-1)?.id,
    missingText: 'Read the original by ID. Do not infer approval or completion.',
  })
  const lines = [header, intro]
  let remaining = budget - estimatedTokens(lines.join('\n'))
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
  const unused: unknown[] = []
  let recentBudget = Math.floor(src.window.rebuild * 0.22)
  for (const turn of recent.toReversed()) {
    const spent = add(turn, recentBudget)
    recentBudget -= spent
    if (!spent) {
      const refs = {
        through: turn.through,
        owner: turn.owner.map((v) => v.id),
        answers: turn.answers.map((v) => v.id),
        tools: turn.tools,
        readOriginal: true,
      }
      if (!add(refs)) unused.push(refs)
    }
  }
  let quoteBudget = Math.floor(src.window.rebuild * 0.2)
  for (const turn of earlier.toReversed()) {
    const quote = { earlierOwner: turn.owner, through: turn.through }
    const spent = add(quote, quoteBudget)
    quoteBudget -= spent
    if (!spent) unused.push(quote)
  }
  for (const row of unused) {
    if (remaining < 10) break
    add(row)
  }
  return lines.join('\n')
}

/** A speculative description of a completed transcript prefix. No provider call, replay or
 * native file edit. Only the original, still-authorized live session can consume it. */
export class BotSegment {
  private ready?: Candidate
  private job?: Promise<void>
  private epoch = 0
  private failures = 0
  private retryAt = 0
  private offer?: { opening: string; text: string }
  private committed?: string
  private recovered = false

  constructor(private readonly defer: () => Promise<void> = () => setImmediate()) {}

  invalidate(): void {
    this.epoch++
    this.ready = undefined
    this.offer = undefined
    this.committed = undefined
    this.recovered = false
    this.retryAt = 0
    this.failures = 0
  }

  afterNative(): void {
    this.recovered = true
    this.committed = undefined
    this.offer = undefined
  }

  prepare(src: SegmentSource): Promise<void> | undefined {
    if (this.job) return this.job
    if (src.window.used < src.window.soft && !this.recovered) {
      if (this.committed || this.ready) this.invalidate()
      return
    }
    if (this.committed === src.key || Date.now() < this.retryAt) return
    if (this.ready && unchanged(this.ready, src)) return
    const input = anchor(src)
    if (!input) return
    const epoch = this.epoch
    this.job = this.defer()
      .then(() => {
        if (epoch !== this.epoch) return
        const history = collect(input.rows, input.key)
        this.ready = history.length ? { ...input, history } : undefined
        this.failures = 0
        this.retryAt = 0
      })
      .catch(() => {
        if (epoch !== this.epoch) return
        this.retryAt = Date.now() + Math.min(60_000, 1000 * 2 ** Math.min(this.failures++, 6))
      })
      .finally(() => {
        this.job = undefined
      })
    return this.job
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

  take(src: SegmentSource, opening: string, available: number): { text: string } | null {
    if (!this.ready || (src.window.used < src.window.hard && !this.recovered)) return null
    if (!unchanged(this.ready, src)) {
      this.invalidate()
      return null
    }
    const limit = Math.min(available, src.window.rebuild)
    if (this.offer?.opening === opening)
      return estimatedTokens(this.offer.text) <= limit ? this.offer : null
    const text = historyText(this.ready, src, limit)
    if (!text) return null
    this.offer = { opening, text }
    return this.offer
  }

  acknowledge(opening: string): void {
    if (!this.offer || this.offer.opening !== opening || !this.ready) return
    this.committed = this.ready.key
    this.ready = undefined
    this.offer = undefined
    this.recovered = false
  }
}
