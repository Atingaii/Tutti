import { lstat, mkdir, readFile } from 'node:fs/promises'
import path from 'node:path'
import {
  BOT_BRIEF_SECTIONS,
  isBotItemDraft,
  parseBotItemAction,
  type BotItem,
  type BotItemDecision,
  type BotItemDraft,
  type BotItemOrderedList,
  type BotItemRef,
} from '@shared/bot-items'
import { writeFileAtomic } from '../storage'

export interface ItemEvent {
  requestId: string
  revision: number
  at: number
  round: number
  status: string
  source?: { sessionId: string; messageId: string }
  proofIds?: string[]
}

export interface StoredItem extends Omit<
  BotItem,
  'automatic' | 'suggestions' | 'sources' | 'activity'
> {
  events: ItemEvent[]
  checkpoint?: { from: number; through: number; events: ItemEvent[] }
  readRevision: number
  lastBriefAt?: number
  ignored: string[]
  drafts: { id: string; draft: BotItemDraft }[]
  detached: string[]
}

export interface StoredList extends BotItemOrderedList {
  messageId: string
  digest: string
}

export interface ItemConversation {
  sessionId: string
  lists: StoredList[]
  focus?: { messageId: string; at: number; items: BotItemRef[] }
}

const LIST_HISTORY_LIMIT = 8

export function rememberList(conversation: ItemConversation, list: StoredList): void {
  conversation.lists.push(list)
  if (conversation.lists.length > LIST_HISTORY_LIMIT) conversation.lists.shift()
}

function validConversation({ sessionId, lists, focus }: ItemConversation) {
  const source = (messageId: string) =>
    parseBotItemAction({ kind: 'original', itemId: sessionId, sessionId, messageId })
  return (
    !!source(sessionId) &&
    Array.isArray(lists) &&
    lists.length <= LIST_HISTORY_LIMIT &&
    lists.every(
      ({ id, revision, items, messageId, digest }) =>
        !!source(messageId) &&
        !!parseBotItemAction({
          kind: 'resolve',
          listId: id,
          listRevision: revision,
          position: 1,
        }) &&
        typeof digest === 'string' &&
        /^[a-f0-9]{64}$/.test(digest) &&
        !!parseBotItemAction({ kind: 'publish', items }),
    ) &&
    (!focus ||
      (!!source(focus.messageId) &&
        Number.isSafeInteger(focus.at) &&
        !!parseBotItemAction({ kind: 'focus', items: focus.items })))
  )
}

function strings(value: unknown): value is string[] {
  return Array.isArray(value) && value.every((v) => typeof v === 'string' && !!v)
}

function validEvent(event: ItemEvent, item: StoredItem): boolean {
  return (
    item.requestIds.includes(event.requestId) &&
    Number.isSafeInteger(event.revision) &&
    event.revision > 0 &&
    event.revision <= item.revision &&
    Number.isSafeInteger(event.at) &&
    Number.isSafeInteger(event.round) &&
    event.round >= 0 &&
    (event.proofIds === undefined || strings(event.proofIds)) &&
    (event.source === undefined ||
      (item.sessionIds.includes(event.source.sessionId) &&
        !!parseBotItemAction({ kind: 'original', itemId: item.id, ...event.source }))) &&
    typeof event.status === 'string'
  )
}

function validDecision(decision: BotItemDecision, item: StoredItem): boolean {
  const { id, at, revision, state, sessionId, affectedRequestIds, holdMerge, ...input } = decision
  return (
    typeof id === 'string' &&
    Number.isSafeInteger(at) &&
    revision <= item.revision &&
    (holdMerge === undefined ||
      (holdMerge === true &&
        !!input.messageId &&
        (state === 'constraint' || state === 'superseded'))) &&
    strings(affectedRequestIds) &&
    affectedRequestIds.every((requestId) => item.requestIds.includes(requestId)) &&
    (input.requestId === undefined || item.requestIds.includes(input.requestId)) &&
    item.sessionIds.includes(sessionId) &&
    !!parseBotItemAction({
      kind: 'decide',
      itemId: item.id,
      revision,
      state: state === 'superseded' ? 'proposal' : state,
      ...(input.messageId ? { sessionId } : {}),
      ...input,
    })
  )
}

function validCheckpoint(item: StoredItem): boolean {
  const { checkpoint } = item
  if (checkpoint === undefined) return true
  const { from, through, events } = checkpoint
  return (
    Number.isSafeInteger(from) &&
    Number.isSafeInteger(through) &&
    from > 0 &&
    from <= through &&
    through <= item.revision &&
    Array.isArray(events) &&
    events.every(
      (event) => validEvent(event, item) && event.revision >= from && event.revision <= through,
    )
  )
}

function validItem(item: StoredItem): boolean {
  return (
    !!parseBotItemAction({ kind: 'create', title: item.title }) &&
    !!parseBotItemAction({ kind: 'archive', itemId: item.id, revision: item.revision }) &&
    Number.isSafeInteger(item.createdAt) &&
    Number.isSafeInteger(item.updatedAt) &&
    typeof item.archived === 'boolean' &&
    Number.isSafeInteger(item.readRevision) &&
    item.readRevision >= 0 &&
    item.readRevision <= item.revision &&
    (item.lastBriefAt === undefined || Number.isSafeInteger(item.lastBriefAt)) &&
    strings(item.sessionIds) &&
    item.sessionIds.length > 0 &&
    new Set(item.sessionIds).size === item.sessionIds.length &&
    strings(item.requestIds) &&
    new Set(item.requestIds).size === item.requestIds.length &&
    strings(item.ignored) &&
    strings(item.detached) &&
    Array.isArray(item.events) &&
    item.events.every((event) => validEvent(event, item)) &&
    validCheckpoint(item) &&
    Object.entries(item.manual).every(
      ([key, value]) => BOT_BRIEF_SECTIONS.some((s) => s === key) && typeof value === 'string',
    ) &&
    Array.isArray(item.decisions) &&
    item.decisions.every((decision) => validDecision(decision, item)) &&
    Array.isArray(item.drafts) &&
    item.drafts.every(({ id, draft }) => typeof id === 'string' && isBotItemDraft(draft))
  )
}

const writes = new Map<string, Promise<void>>()

export class ItemStore {
  private readonly dir: string
  private readonly file: string

  constructor(folder: string) {
    if (!path.isAbsolute(folder)) throw new Error('Absolute Bot folder required')
    this.dir = path.join(folder, 'items')
    this.file = path.join(this.dir, 'items.json')
  }

  async loadState(
    botId: string,
    requireOwner = false,
  ): Promise<{ items: StoredItem[]; conversations: ItemConversation[] }> {
    let text: string
    try {
      if (!(await lstat(this.dir)).isDirectory() || !(await lstat(this.file)).isFile()) {
        throw new Error('Unsafe Bot item store')
      }
      text = await readFile(this.file, 'utf8')
    } catch (error) {
      if ((error as NodeJS.ErrnoException).code === 'ENOENT')
        return { items: [], conversations: [] }
      throw error
    }
    const data = JSON.parse(text) as {
      version: number
      botId: string
      items: StoredItem[]
      conversations?: ItemConversation[]
    }
    const { items, conversations = [] } = data
    if (
      data.version !== 1 ||
      !Array.isArray(items) ||
      !items.every(validItem) ||
      new Set(items.map((item) => item.id)).size !== items.length ||
      !Array.isArray(conversations) ||
      !conversations.every(validConversation) ||
      new Set(conversations.map((chat) => chat.sessionId)).size !== conversations.length
    ) {
      throw new Error('Cannot read Bot items')
    }
    if (data.botId !== botId) {
      if (requireOwner) throw new Error('Bot items unavailable')
      return { items: [], conversations: [] }
    }
    return { items, conversations }
  }

  async load(botId: string): Promise<StoredItem[]> {
    return (await this.loadState(botId)).items
  }

  async update<T>(
    botId: string,
    fn: (items: StoredItem[], conversations: ItemConversation[]) => Promise<T>,
  ): Promise<T> {
    const previous = writes.get(this.file) ?? Promise.resolve()
    const task = previous.then(async () => {
      const state = await this.loadState(botId, true)
      const before = JSON.stringify(state)
      const result = await fn(state.items, state.conversations)
      if (before !== JSON.stringify(state)) {
        await mkdir(this.dir, { recursive: true, mode: 0o700 })
        const tmp = await lstat(this.file + '.tmp').catch((error) => {
          if (error.code !== 'ENOENT') throw error
          return null
        })
        if (!(await lstat(this.dir)).isDirectory() || (tmp && (!tmp.isFile() || tmp.nlink > 1))) {
          throw new Error('Unsafe Bot item store')
        }
        await writeFileAtomic(this.file, JSON.stringify({ version: 1, botId, ...state }) + '\n')
      }
      return result
    })
    const tail = task.then(
      () => {},
      () => {},
    )
    writes.set(this.file, tail)
    try {
      return await task
    } finally {
      if (writes.get(this.file) === tail) writes.delete(this.file)
    }
  }
}
