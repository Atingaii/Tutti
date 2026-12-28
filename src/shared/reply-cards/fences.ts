import { canJoinCardTable, codeNotesAt, replyCardName } from './parse'
import { REPLY_CARD_LANGUAGE } from './types'

// Finds the cards' fences in a reply's Markdown.

const FENCE = /^ {0,3}(`{3,}|~{3,})/
const TABLE_ROW = /^ {0,3}\|/
const OPENS = new RegExp(
  `^ {0,3}(\`{3,}|~{3,})[ \\t]*${REPLY_CARD_LANGUAGE}(?:[ \\t]+(.*))?\\r?$`,
  'i',
)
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
  /** A longer outer fence when the example inside uses the same marks. */
  outerMark?: string
}

function nestedCodeEnd(
  lines: readonly string[],
  start: number,
  end: number,
  mark: string,
  closes: RegExp,
): number {
  let next = end + 1
  if (codeNotesAt(lines.slice(next, next + 2)) === 0) {
    while (TABLE_ROW.test(lines[next] ?? '')) next++
  }
  if (!closes.test(lines[next] ?? '')) return end

  // A language-tagged inner opening and two closes disambiguate a nested code example.
  for (let i = start + 1; i < end; i++) {
    const line = lines[i]!
    const inner = FENCE.exec(line)
    if (inner?.[1] !== mark) continue
    const info = line.slice(inner[0].length).trim()
    if (info && (mark[0] !== '`' || !info.includes('`'))) return next
  }
  return end
}

/** The cards' fences in order; other fences are passed over, so a card shown as code stays code. */
export function replyCardFences(lines: readonly string[]): ReplyCardFence[] {
  const fences: ReplyCardFence[] = []
  for (let i = 0; i < lines.length; i++) {
    const other = FENCE.exec(lines[i]!)
    if (!other) continue
    const mark = other[1]!
    // Backticks in the info string make this an inline example, not a fenced block.
    if (mark[0] === '`' && lines[i]!.includes('`', other[0].length)) continue
    const closes = new RegExp(`^ {0,3}${mark[0] === '`' ? '`' : '~'}{${mark.length},}[ \\t]*\\r?$`)
    let end = i + 1
    while (end < lines.length && !closes.test(lines[end]!)) end++
    const card = OPENS.exec(lines[i]!)
    if (card) {
      const meta = card[2]?.trim() ?? ''
      let outerMark: string | undefined
      if (end < lines.length && replyCardName(meta) === 'code') {
        const nested = nestedCodeEnd(lines, i, end, mark, closes)
        if (nested > end) {
          outerMark = mark[0]!.repeat(FENCE.exec(lines[end]!)![1]!.length + 1)
          end = nested
        }
      }
      fences.push({
        meta,
        source: lines
          .slice(i + 1, end)
          .join('\n')
          .replace(/\r(?=\n|$)/g, ''),
        closed: end < lines.length,
        start: i,
        end: Math.min(lines.length, end + 1),
        ...(outerMark && { outerMark }),
      })
    }
    i = end
  }
  return fences
}

const ROW_WITHOUT_OUTER_PIPE = /^ {0,3}[^\s|>].*(?<!\\)\|/

/** Repairs a code card's nested fence and joins a table written just below a card. */
export function joinCodeNotes(markdown: string, live = false): string {
  const newline = markdown.match(/\r\n?|\n/)?.[0] ?? '\n'
  const lines = markdown.split(/\r\n?|\n/)
  let changed = false
  for (const fence of replyCardFences(lines).reverse()) {
    if (!fence.closed) continue
    if (fence.outerMark) {
      changed = true
      for (const at of [fence.start, fence.end - 1]) {
        lines[at] = lines[at]!.replace(/`{3,}|~{3,}/, fence.outerMark)
      }
    }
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
      if (live && to === lines.length) {
        changed = true
        lines.splice(from)
      }
      continue
    }
    const table = lines.slice(from, end)
    const rows = row === TABLE_ROW ? table : table.map((line) => `| ${line}`)
    const close = fence.end - 1
    changed = true
    lines.splice(close, to - close, rows.join(newline), lines[close]!)
  }
  return changed ? lines.join(newline) : markdown
}
