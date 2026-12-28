import type { TFunction } from 'i18next'
import { plainCell, replyCardFences, replyCardName, type ReplyCard } from '@shared/reply-cards'
import type { ThreadEntry, ThreadState } from '@shared/thread'
import { useThreadsStore } from '@renderer/stores/threads'
import { submittedDraftBody } from './draft-submission'
import { readFields } from './read-fields'
import { isManyChoice, readQuestions } from './readers'

// The thread records what the user sent from a card, even after a restart.

/** The user's next message after each entry of a thread, by the thread's order. */
const nextByOrder = new WeakMap<readonly string[], Map<string, string | null>>()

function isUser(entry: ThreadEntry | undefined): entry is Extract<ThreadEntry, { kind: 'user' }> {
  return entry?.kind === 'user' && !entry.kettu && !entry.shown && !entry.from
}

function userText(entry: ThreadEntry | undefined): string | null {
  if (!isUser(entry)) return null
  return entry.content.map((part) => (part.type === 'text' ? part.text : '')).join('\n')
}

function saidAfter(state: ThreadState, entryId: string): string | null {
  let known = nextByOrder.get(state.order)
  if (!known) nextByOrder.set(state.order, (known = new Map()))
  let next = known.get(entryId)
  if (next === undefined) {
    const from = state.order.indexOf(entryId)
    next =
      from < 0 ? null : (state.order.slice(from + 1).find((id) => isUser(state.byId[id])) ?? null)
    known.set(entryId, next)
  }
  return next === null ? null : userText(state.byId[next])
}

function draftSaidAfter(state: ThreadState, entryId: string, reference: string): string | null {
  const from = state.order.indexOf(entryId)
  if (from < 0) return null
  for (let i = state.order.length - 1; i > from; i--) {
    const said = userText(state.byId[state.order[i]!])
    if (said !== null && submittedDraftBody(said, reference) !== null) return said
  }
  const said = saidAfter(state, entryId)
  const reply = state.byId[entryId]
  if (said === null || reply?.kind !== 'agent') return null
  // Older prompts name no draft. They can only identify the sole draft of a reply.
  const drafts = replyCardFences(reply.markdown.split(/\r\n?|\n/)).filter(
    (fence) => fence.closed && replyCardName(fence.meta) === 'draft',
  )
  return drafts.length === 1 ? said : null
}

/** The user's next message, or the latest submission of a named draft. */
export function useSaidAfter(
  sessionId: string | null,
  entryId: string | null,
  draftRef: string | null = null,
): string | null {
  return useThreadsStore((s) => {
    const state = sessionId === null ? null : s.replicas[sessionId]?.state
    if (!state || entryId === null) return null
    return draftRef === null ? saidAfter(state, entryId) : draftSaidAfter(state, entryId, draftRef)
  })
}

/** The cards that ask something, which are over once the conversation went on without them. */
const ASKS: ReadonlySet<string> = new Set(['choice', 'ask'])
/** The cards that wait for the user, and so carry buttons. */
export const WAITS: ReadonlySet<string> = new Set(['choice', 'ask', 'form', 'todo', 'draft'])

/**
 * The answer a card folds to, given what the user said next: null while it still stands open, and
 * empty when the conversation went on without an answer to it.
 */
export function answerOf(
  card: ReplyCard,
  said: string | null,
  t: TFunction<'session'>,
): string | null {
  if (said === null || !WAITS.has(card.type)) return null
  return answered(card, said.trim(), t) ?? (ASKS.has(card.type) ? '' : null)
}

function answered(card: ReplyCard, said: string, t: TFunction<'session'>): string | null {
  const names = card.rows.map((row) => plainCell(row[0] ?? ''))
  switch (card.type) {
    case 'choice': {
      if (!isManyChoice(card)) return names.find((name) => name === said) ?? null
      const parts = new Set([said, ...said.split(/\s*[、,，;；\r\n]\s*/)])
      const picked = names.filter((name) => parts.has(name))
      return picked.length > 0 ? picked.join(t('cards.listSeparator')) : null
    }
    case 'ask': {
      // Adapted from https://github.com/KettuAI/Kettu/commit/be0fcbe1df1f48d76a05095162ba6e2a7bbb6a27
      // A repeated question needs its own line. Advance the cursor only forwards.
      const lines = said.split(/\r\n?|\n/)
      let next = 0
      const answers: string[] = []
      for (const { text } of readQuestions(card)) {
        const prefix = `${text} `
        while (next < lines.length && !lines[next]!.startsWith(prefix)) next++
        if (next === lines.length) return null
        answers.push(lines[next++]!.slice(prefix.length))
      }
      return answers.length ? answers.join(' · ') : null
    }
    case 'form': {
      const lines = said.split(/\r\n?|\n/)
      const values = readFields(card).map(({ name }) => {
        const line = lines.find((one) => one.startsWith(`- ${name}: `))
        return line && `${name} ${line.slice(name.length + 4)}`
      })
      return values.length > 0 && values.every(Boolean) ? values.join(' · ') : null
    }
    case 'todo': {
      const done = names.filter((name) => said.includes(name))
      // Little but the names of what is done; on another computer it may be in another language.
      const rest = done.reduce((left, name) => left.replace(name, ''), said)
      if (done.length === 0 || rest.length > 24 + done.length * 2) return null
      return done.length === names.length
        ? t('cards.todo.all', { count: names.length })
        : t('cards.todo.some', { count: done.length })
    }
    default:
      return null
  }
}
