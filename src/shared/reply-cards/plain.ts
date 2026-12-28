import { joinCodeNotes, mayHoldReplyCards, replyCardFences } from './fences'
import { parseReplyCard, replyCardName } from './parse'
import type { ReplyCard } from './types'
import { mapChartNumbers, withUnit } from './values'

// A card where none can be drawn: a chat channel, a copied or exported reply, a notification. It
// is its title over the table the agent wrote.

function escapeCell(cell: string): string {
  return cell.replace(/\\+|\|/g, (part: string, at: number) => {
    if (part === '|') return '\\|'
    return cell[at + part.length] === '|' ? part + part : part
  })
}

const row = (cells: readonly string[]): string => `| ${cells.map(escapeCell).join(' | ')} |`

function table(card: ReplyCard): string {
  const { head, rows } = card
  if (!head || rows.length === 0) return ''
  if (card.list) {
    return rows
      .map(([name, state]) => {
        const box = state === 'done' ? '[x] ' : state === 'waiting' ? '[ ] ' : ''
        return `- ${box}${name}`
      })
      .join('\n')
  }
  const unit = card.set.unit
  const values =
    card.type === 'chart' && unit ? mapChartNumbers(card, (cell) => withUnit(cell, unit)) : rows
  return [row(head), `|${head.map(() => '---').join('|')}|`, ...values.map(row)].join('\n')
}

/** A card as plain Markdown. */
export function replyCardMarkdown(card: ReplyCard): string {
  const { set, raw } = card
  const parts: string[] = []
  if (set.title) parts.push(`**${set.title}**`)
  if (card.type === 'code' && raw?.trim()) {
    const file = set.file ? `${set.file}\n\n` : ''
    const mark = '`'.repeat(Math.max(3, ...[...raw.matchAll(/`+/g)].map((m) => m[0].length + 1)))
    parts.push(`${file}${mark}${set.lang ?? ''}\n${raw}\n${mark}`)
    parts.push(
      card.rows.map((note) => `${note[0]}. ${note.slice(1).filter(Boolean).join(' ')}`).join('\n'),
    )
  } else if (card.type === 'draft' && raw?.trim()) {
    const lines = (['to', 'cc', 'subject'] as const).flatMap((key) =>
      set[key] ? [`${key[0]!.toUpperCase()}${key.slice(1)}: ${set[key]}`] : [],
    )
    if (lines.length > 0) parts.push(lines.join('  \n'))
    parts.push(raw.trim())
  } else if (card.text) parts.push(card.text.join('\n\n'))
  else parts.push(table(card) || set.images || '')
  if (set.note && !card.text) parts.push(set.note)
  return parts.filter((part) => part !== '').join('\n\n')
}

/** A reply with its cards as plain Markdown; the text itself when it holds none. */
export function withoutReplyCards(markdown: string, visualNotice?: string): string {
  if (!mayHoldReplyCards(markdown)) return markdown
  const newline = markdown.match(/\r\n?|\n/)?.[0] ?? '\n'
  const lines = joinCodeNotes(markdown).split(/\r\n?|\n/)
  for (const fence of replyCardFences(lines).reverse()) {
    if (!fence.closed) continue
    const name = replyCardName(fence.meta)
    const card = parseReplyCard(name, name === 'code' ? `${fence.source}\n` : fence.source, true)
    const visual = card.type === 'app' || card.type === 'gallery' || !!card.set.images
    const plain =
      visual && visualNotice
        ? [card.set.title && `**${card.set.title}**`, visualNotice].filter(Boolean).join('\n\n')
        : replyCardMarkdown(card) || visualNotice
    if (plain) lines.splice(fence.start, fence.end - fence.start, plain.replaceAll('\n', newline))
  }
  return lines.join(newline)
}
