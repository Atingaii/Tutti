import { canJoinCardTable, codeNotesAt, replyCardName } from './parse'
import { REPLY_CARD_LANGUAGE } from './types'

// Finds the cards' fences in a reply's Markdown.

const OPENS = new RegExp(`^ {0,3}(\`{3,}|~{3,})[ \\t]*${REPLY_CARD_LANGUAGE}(?:[ \\t]+(.*))?$`, 'i')
/** A quick no for the replies without any card. */
const MAY_HOLD = new RegExp(`(?:\`{3}|~{3})[ \\t]*${REPLY_CARD_LANGUAGE}(?:[ \\t]|$)`, 'im')

export function mayHoldReplyCards(markdown: string): boolean {
  return MAY_HOLD.test(markdown)
}

export interface ReplyCardFence {
  /** The words after `ui` on the fence's first line. */
  meta: string
  source: string
  closed: boolean
  /** The lines the fence takes, its marks included: from `start` up to `end`. */
  start: number
  end: number
}

/** The cards' fences in order; other fences are passed over, so a card shown as code stays code. */
export function replyCardFences(lines: readonly string[]): ReplyCardFence[] {
  const fences: ReplyCardFence[] = []
  for (let i = 0; i < lines.length; i++) {
    const other = /^ {0,3}(`{3,}|~{3,})/.exec(lines[i]!)
    if (!other) continue
    const mark = other[1]!
    // Backticks in the info string make this an inline example, not a fenced block.
    if (mark[0] === '`' && lines[i]!.includes('`', other[0].length)) continue
    const closes = new RegExp(`^ {0,3}${mark[0] === '`' ? '`' : '~'}{${mark.length},}[ \\t]*$`)
    let end = i + 1
    while (end < lines.length && !closes.test(lines[end]!)) end++
    const card = OPENS.exec(lines[i]!)
    if (card) {
      fences.push({
        meta: card[2]?.trim() ?? '',
        source: lines.slice(i + 1, end).join('\n'),
        closed: end < lines.length,
        start: i,
        end: Math.min(lines.length, end + 1),
      })
    }
    i = end
  }
  return fences
}

const TABLE_ROW = /^ {0,3}\|/
const ROW_WITHOUT_OUTER_PIPE = /^ {0,3}[^\s|>].*(?<!\\)\|/

/** A model may close a card after its settings or code and write the table just below it. */
export function joinCodeNotes(markdown: string, live = false): string {
  if (!markdown.includes('|')) return markdown
  const newline = markdown.includes('\r\n') ? '\r\n' : '\n'
  const lines = markdown.split(/\r?\n/)
  for (const fence of replyCardFences(lines).reverse()) {
    if (!fence.closed) continue
    let from = fence.end
    while (from < lines.length && lines[from]!.trim() === '') from++
    const head = lines[from]
    if (!head) continue
    const row = TABLE_ROW.test(head) ? TABLE_ROW : ROW_WITHOUT_OUTER_PIPE
    if (!row.test(head)) continue
    const name = replyCardName(fence.meta)
    if (name === 'draft' || name === 'app') continue
    const code = name === 'code'
    if (code) {
      if (
        codeNotesAt([head, lines[from + 1] ?? '']) !== 0 ||
        codeNotesAt(fence.source.split('\n')) >= 0
      )
        continue
    } else if (!canJoinCardTable(fence.source, head, lines[from + 1] ?? '')) continue
    let to = from
    while (to < lines.length && row.test(lines[to]!)) to++
    // A moved closing fence would make an unfinished row look complete.
    const end = live && to === lines.length ? to - 1 : to
    if (!code && end < from + 3) {
      if (live && to === lines.length) lines.splice(from)
      continue
    }
    const table = lines.slice(from, end)
    const rows = row === TABLE_ROW ? table : table.map((line) => `| ${line}`)
    const close = fence.end - 1
    lines.splice(close, to - close, rows.join(newline), lines[close]!)
  }
  return lines.join(newline)
}
