import { createHash } from 'node:crypto'
import type { BotItemMessage } from '@shared/bot-items'
import type { ItemConversation, StoredList } from './items-store'

type ReadMessages = (sessionId: string, messageId: string) => Promise<readonly BotItemMessage[]>

export function listDisplay(list: Pick<StoredList, 'id' | 'revision'>, labels: string[]): string {
  return [
    listMarker(list),
    ...labels.map((label, i) => i + 1 + '. ' + label.replace(/\s+/gu, ' ').trim()),
  ].join('\n')
}

export function listDigest(display: string): string {
  return createHash('sha256').update(display).digest('hex')
}

function listMarker({ id, revision }: Pick<StoredList, 'id' | 'revision'>): string {
  return '<!-- Tutti item list ' + id + ' v' + revision + ' -->'
}

export async function shownList(
  conversation: ItemConversation,
  read: ReadMessages | undefined,
  listId?: string,
): Promise<StoredList | undefined> {
  if (!read) return
  const { sessionId, lists } = conversation
  const messagesBySource = new Map<string, readonly BotItemMessage[]>()
  let latest: { list: StoredList; at: number; line: number } | undefined
  for (const list of lists.toReversed()) {
    if (listId && list.id !== listId) continue
    let messages = messagesBySource.get(list.messageId)
    if (!messages) {
      messages = (await read(sessionId, list.messageId).catch(() => [])).filter(
        (message) => message.sessionId === sessionId,
      )
      messagesBySource.set(list.messageId, messages)
    }
    const origin = messages.findIndex((m) => m.id === list.messageId && m.role === 'user')
    if (origin === -1) continue
    for (const message of messages.slice(origin + 1)) {
      if (message.role !== 'assistant') break
      const lines = message.text.split(/\r?\n/u)
      const marker = lines.indexOf(listMarker(list))
      if (marker === -1) continue
      const block = lines.slice(marker, marker + list.items.length + 1).join('\n')
      if (
        listDigest(block) === list.digest &&
        (!latest || message.at > latest.at || (message.at === latest.at && marker > latest.line))
      )
        latest = { list, at: message.at, line: marker }
    }
  }
  return latest?.list
}
