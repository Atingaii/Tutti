import { withoutReplyCards } from '@shared/reply-cards'
import type {
  AgentId,
  SideChatEntry,
  SideChatSteer,
  SideChatStep,
  SideChatView,
} from '@shared/thread'
import {
  conversationMarkdown,
  type ExportItem,
} from '@renderer/features/session/conversation-markdown'

type Page = { entries: SideChatEntry[]; older: boolean }

/** Read to the first question. Losing a page must fail the export, even with a cached viewport. */
export async function wholeSideHistory(
  side: SideChatView,
  page: (chatId: string, before: string) => Promise<Page>,
  changed: string,
): Promise<SideChatEntry[]> {
  const pages = [side.entries]
  if (side.chat?.older) {
    const seen = new Set(side.entries.map((entry) => entry.id))
    let more = true
    while (more) {
      const before = pages.at(-1)?.[0]?.id
      if (!before) throw new Error(changed)
      const previous = await page(side.chat.id, before)
      if (typeof previous.older !== 'boolean' || !previous.entries.length) throw new Error(changed)
      for (const entry of previous.entries) {
        if (!entry.id || seen.has(entry.id)) throw new Error(changed)
        seen.add(entry.id)
      }
      pages.push(previous.entries)
      more = previous.older
    }
  }
  return pages.reverse().flat()
}

interface SideWords {
  you: string
  attachments: string
  image(number: number): string
  agent(id: AgentId): string
  step(step: SideChatStep): string
  status(status: SideChatEntry['status']): string
}

function questionBody(turn: SideChatEntry | SideChatSteer, words: SideWords): string {
  const parts = []
  if (turn.quote) parts.push(turn.quote.replace(/^/gm, '> '))
  if (turn.question) parts.push(turn.question)
  if (turn.images?.length) {
    const files = turn.images.map(({ name }, i) =>
      (name.trim() || words.image(i + 1)).replace(/[\r\n]+/g, ' '),
    )
    parts.push(`${words.attachments}: ${files.join(', ')}`)
  }
  return parts.join('\n\n')
}

export function sideMarkdown(
  title: string,
  facts: string[],
  entries: readonly SideChatEntry[],
  words: SideWords,
): string {
  const items: ExportItem[] = []
  for (const entry of entries) {
    for (const turn of [entry, ...(entry.steers ?? [])]) {
      items.push({ kind: 'message', heading: words.you, body: questionBody(turn, words) })
    }
    const model = entry.answeredModel ?? entry.model
    const heading = [words.agent(entry.agentId), model].filter(Boolean).join(' · ')
    const steps = entry.steps.map((step) => `- ${words.step(step).replace(/[\r\n]+/g, ' ')}`)
    const body = [
      steps.join('\n'),
      withoutReplyCards(entry.answer),
      words.status(entry.status),
      entry.error,
    ]
      .filter(Boolean)
      .join('\n\n')
    items.push({ kind: 'message', heading, body })
  }
  return conversationMarkdown({ title, facts, agent: '' }, items)
}
