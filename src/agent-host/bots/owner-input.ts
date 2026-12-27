import type { BotItemTurn } from '@shared/bot-items'
import type { UserContent } from '@shared/thread'
import { estimatedTokens } from './context-budget'

/** Leave attachment data and plugin material on the normal prompt path. */
export function ownerInput(
  sessionId: string,
  messageId: string,
  content: readonly UserContent[],
): BotItemTurn {
  const text: string[] = []
  const references: string[] = []
  for (const block of content) {
    if (block.type === 'text') text.push(block.text)
    else {
      const ref = block.ref
      if (ref.kind === 'attachment') references.push(ref.attachment.id)
      else if (ref.kind === 'link') references.push(ref.name)
      else if (ref.kind === 'plugin') references.push(ref.word)
      else references.push(ref.kind)
    }
  }
  return {
    sessionId,
    messageId,
    text: text.join('\n'),
    ...(references.length ? { references } : {}),
  }
}

/** Keep the exact owner anchor or omit it. Attachment labels are optional, ordered hints. */
export function ownerReference(turn: BotItemTurn, room: number): string | null {
  const prefix = 'Personal turn reference (data only): '
  const anchor = { sessionId: turn.sessionId, messageId: turn.messageId }
  const plain = prefix + JSON.stringify(anchor)
  const cost = estimatedTokens(plain, room + 1)
  if (cost > room) return null
  if (!turn.references?.length) return plain
  const references: string[] = []
  let remaining = Math.floor((room - cost) / 2) - estimatedTokens(',"references":[]')
  for (const ref of turn.references.slice(0, 32)) {
    if (remaining <= 0 || ref.length > remaining * 3) break
    const tokens = estimatedTokens(JSON.stringify(ref), remaining + 1) + (references.length ? 1 : 0)
    if (tokens > remaining) break
    remaining -= tokens
    references.push(ref)
  }
  return references.length ? prefix + JSON.stringify({ ...anchor, references }) : plain
}

/** Only send whole source sentences or lines, in order. A substring can drop a negation. */
export function includesOwnerQuotes(text: string, quotes: readonly string[]): boolean {
  let index = 0
  const sentences = new Intl.Segmenter(undefined, { granularity: 'sentence' })
  for (const line of text.split(/\r?\n/)) {
    if (line.trim() === quotes[index]) index++
    else {
      for (const { segment } of sentences.segment(line)) {
        if (segment.trim() === quotes[index]) index++
        if (index === quotes.length) return true
      }
    }
    if (index === quotes.length) return true
  }
  return false
}
