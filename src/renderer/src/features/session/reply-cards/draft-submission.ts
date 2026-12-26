import type { TFunction } from 'i18next'
import { LOCALES } from '@shared/locale'
import type { ReplyCard } from '@shared/reply-cards'
import { draftBody } from './readers'

const actionOf = (card: ReplyCard) => (card.set.to ? 'cards.draft.saySend' : 'cards.draft.sayUse')
const markerOf = (reference: string) => ` [draft ${reference}]`

export function draftConfirmation(card: ReplyCard, t: TFunction<'session'>): string {
  return t(card.set.to ? 'cards.draft.sent' : 'cards.draft.used')
}

export function draftPrompt(
  card: ReplyCard,
  reference: string,
  body: string,
  t: TFunction<'session'>,
): string {
  const { title, to, cc, subject } = card.set
  const heading = [
    t(actionOf(card)) + markerOf(reference),
    title && `Title: ${title}`,
    to && `To: ${to}`,
    cc && `Cc: ${cc}`,
    subject && `Subject: ${subject}`,
  ]
    .filter(Boolean)
    .join('\n')
  return `${heading}\n\n${body}`
}

export function submittedDraftBody(said: string, reference: string): string | null {
  const endOfHeading = said.indexOf('\n')
  if (endOfHeading < 0 || !said.slice(0, endOfHeading).trimEnd().endsWith(markerOf(reference))) {
    return null
  }
  const blankLine = /\r?\n\r?\n/.exec(said)
  return blankLine ? said.slice(blankLine.index + blankLine[0].length) : null
}

export function legacyDraftBody(
  card: ReplyCard,
  said: string,
  t: TFunction<'session'>,
): string | null {
  const normalized = said.replaceAll('\r\n', '\n').trim()
  const blankLine = normalized.indexOf('\n\n')
  const action = blankLine < 0 ? normalized : normalized.slice(0, blankLine)
  for (const lng of LOCALES) {
    if (normalized === t(actionOf(card), { lng })) return draftBody(card)
    if (action === t('cards.draft.sayEdited', { lng })) {
      return blankLine < 0 ? '' : normalized.slice(blankLine + 2)
    }
  }
  return null
}
