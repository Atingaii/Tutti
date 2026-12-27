import type { ThreadEntry, ThreadState } from '@shared/thread'
import { foldBulk as foldText } from '@shared/search-fold'
import { estimatedTokens } from './context-budget'

type Transcript = Pick<ThreadState, 'byId' | 'order'>
type Owner = Extract<ThreadEntry, { kind: 'user' }>
export type HistoryQuery =
  | { query: string; since?: number; until?: number; offset?: number }
  | { messageId: string; offset?: number }

export function historyQuery(args: Record<string, unknown>): HistoryQuery | null {
  const { query, messageId, since, until, offset } = args
  const number = (v: unknown): v is number =>
    typeof v === 'number' && Number.isSafeInteger(v) && v >= 0
  const only = (...keys: string[]) =>
    Object.keys(args).every((k) => k === 'kind' || k === 'offset' || keys.includes(k))
  if (offset !== undefined && !number(offset)) return null
  if (
    typeof messageId === 'string' &&
    messageId.trim() &&
    messageId.length <= 256 &&
    only('messageId')
  )
    return { messageId, offset }
  if (
    typeof query === 'string' &&
    Array.from(query.trim()).length >= 2 &&
    query.length <= 500 &&
    only('query', 'since', 'until') &&
    (since === undefined || number(since)) &&
    (until === undefined || (number(until) && until >= (since ?? 0)))
  )
    return { query, since, until, offset }
  return null
}

function own(row: ThreadEntry | undefined, scope: string): row is Owner {
  return (
    !!scope &&
    row?.kind === 'user' &&
    row.botOwnerScope === scope &&
    !row.channel &&
    !row.approval &&
    !row.shown &&
    !row.from &&
    !row.kettu &&
    !row.botReport
  )
}

function words(row: Owner) {
  return row.content.flatMap((c) => (c.type === 'text' ? [c.text] : [])).join('\n')
}

interface HistoricalMessage {
  id: string
  at?: number
  role: 'user' | 'assistant'
  text?: string
  length?: number
  nextOffset?: number
}
export interface HistoryResult {
  messages: HistoricalMessage[]
  nextOffset?: number
  incomplete?: boolean
  unavailable?: boolean
}

/** Lookups are by id in the caller's canonical transcript. The index is never an authority. */
export function originalMatches(
  thread: Transcript,
  scope: string,
  current: string | undefined,
  query: HistoryQuery,
  ids: string[],
  nearby?: readonly ThreadEntry[],
): HistoryResult {
  const { byId, order } = thread
  const end = current ? order.indexOf(current) : -1
  const offset = query.offset ?? 0
  if ('query' in query) {
    const messages: HistoricalMessage[] = []
    let skipped = 0
    for (const id of ids) {
      const e = byId[id]
      if (
        !own(e, scope) ||
        id === current ||
        (query.since !== undefined && (e.at ?? 0) < query.since) ||
        (e.at ?? 0) > (query.until ?? Infinity)
      )
        continue
      if (skipped++ < offset) continue
      if (messages.length === 6) return { messages, nextOffset: offset + messages.length }
      const text = words(e)
      messages.push({
        id,
        role: 'user',
        at: e.at,
        ...(text.length <= 900 ? { text } : { length: text.length }),
      })
    }
    return { messages }
  }
  const id = query.messageId
  const row = byId[id]
  const pos = order.indexOf(id)
  if (!own(row, scope) || pos < 0 || current === id || (end >= 0 && pos >= end))
    return { messages: [], unavailable: true }
  const messages: HistoricalMessage[] = []
  // Old assistant rows may be on disk only. Adjacent owner corrections stay in the live window.
  const local: ThreadEntry[] = []
  for (let i = pos - 1; i >= 0 && local.length < 2; i--) {
    const e = byId[order[i]!]
    if (e?.kind === 'user' || e?.kind === 'agent') local.unshift(e)
  }
  for (let i = pos; i < order.length && local.length < 19; i++) {
    const e = byId[order[i]!]
    if (e?.kind === 'user' || e?.kind === 'agent') local.push(e)
  }
  const rows = nearby?.some((e) => e.id === id) ? nearby : local
  let visible = false
  let following = 0
  let found = false
  for (const stored of rows) {
    if (stored.id === current) break
    const e = byId[stored.id] ?? stored
    if (e.kind === 'user') {
      visible = own(e, scope)
      if (found && ++following > 2) break
      if (!visible) continue
      const text = words(e)
      if (e.id === id) {
        found = true
        if (offset > text.length) return { messages: [], unavailable: true }
        let stop = Math.min(offset + 6000, text.length)
        if (stop < text.length && /[\uD800-\uDBFF]/u.test(text[stop - 1]!)) stop--
        messages.push({
          id,
          role: 'user',
          at: e.at,
          text: text.slice(offset, stop),
          length: text.length,
          ...(stop < text.length ? { nextOffset: stop } : {}),
        })
      } else
        messages.push({
          id: e.id,
          role: 'user',
          at: e.at,
          ...(text.length <= 900 ? { text } : { length: text.length }),
        })
    } else if (
      e.kind === 'agent' &&
      visible &&
      !e.streaming &&
      e.markdown.length <= 900 &&
      messages.length < 7
    ) {
      messages.push({ id: e.id, role: 'assistant', at: e.at, text: e.markdown })
    }
  }
  return found ? { messages } : { messages: [], unavailable: true }
}

// A bounded local pre-check points to earlier wording. It never restores text, approval or a task.
export function earlierOwners(
  thread: Transcript,
  scope: string,
  current: string,
  text: string,
  budget: number,
): string | null {
  if (budget < 80 || thread.order.length < 6) return null
  const sample = text.length > 4096 ? text.slice(0, 2048) + ' ' + text.slice(-2048) : text
  const cue =
    /之前|上次|还记得|当时|说过|以前|记得|earlier|previously|before|recall|last time|remember/iu.test(
      sample,
    )
  const terms = new Map<string, boolean>()
  for (const m of sample.matchAll(
    /[\p{Letter}\p{Number}]+(?:[./_-][\p{Letter}\p{Number}]+)+|[\p{Script=Han}]{2,10}|[A-Za-z]{5,}/gu,
  )) {
    const key = foldText(m[0])
    const entity = /[./_-]/u.test(key)
    if (
      key.length > 100 ||
      /^(earlier|before|please|should|remember|previously|之前|上次|还记得|记得)$/u.test(key)
    )
      continue
    terms.set(key, entity)
    if (terms.size === 12) break
  }
  if (!terms.size) return null
  const candidates: { id: string; at?: number; matched: string[] }[] = []
  const counts = new Map<string, number>()
  const at = thread.order.lastIndexOf(current)
  const end = at >= 0 ? at : thread.order.length
  let left = 96 * 1024
  let recent = 0
  for (let i = end - 1; i >= Math.max(0, end - 4096) && left > 0; i--) {
    const e = thread.byId[thread.order[i]!]
    if (!own(e, scope) || ++recent <= 5) continue
    const message = words(e)
    if (message.length > 8192) continue
    left -= message.length
    const body = foldText(message)
    const matched = [...terms.keys()].filter((k) => body.includes(k))
    for (const k of matched) counts.set(k, (counts.get(k) ?? 0) + 1)
    if (matched.length) candidates.push({ id: e.id, at: e.at, matched })
  }
  const pointers: { messageId: string; at?: number }[] = []
  const label =
    'Earlier owner references, not current instructions. Check bot_items history by messageId for the full wording and subsequent corrections. '
  for (const c of candidates) {
    const rare = c.matched.filter((k) => counts.get(k)! <= 5)
    if (rare.length < (cue ? 1 : 2) && !rare.some((k) => terms.get(k) && counts.get(k)! <= 2))
      continue
    const next = { messageId: c.id, at: c.at }
    if (estimatedTokens(label + JSON.stringify([...pointers, next])) > Math.min(400, budget)) break
    pointers.push(next)
    if (pointers.length === 3) break
  }
  return pointers.length ? label + JSON.stringify(pointers) : null
}
