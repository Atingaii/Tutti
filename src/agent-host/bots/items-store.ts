import { lstat, mkdir, readFile } from 'node:fs/promises'
import path from 'node:path'
import {
  BOT_BRIEF_SECTIONS,
  isBotItemDraft,
  parseBotItemAction,
  type BotItem,
  type BotItemDecision,
  type BotItemDraft,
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

export interface StoredItem extends Omit<BotItem, 'automatic' | 'suggestions' | 'sources'> {
  events: ItemEvent[]
  checkpoint?: { from: number; through: number; events: ItemEvent[] }
  readRevision: number
  lastBriefAt?: number
  ignored: string[]
  drafts: { id: string; draft: BotItemDraft }[]
  detached: string[]
}

function strings(value: unknown): value is string[] {
  return Array.isArray(value) && value.every((v) => typeof v === 'string' && !!v)
}

function validEvent(event: ItemEvent, item: StoredItem): boolean {
  return (
    item.requestIds.includes(event.requestId) &&
    Number.isSafeInteger(event.revision) &&
    event.revision <= item.revision &&
    Number.isSafeInteger(event.at) &&
    Number.isSafeInteger(event.round) &&
    (event.proofIds === undefined || strings(event.proofIds)) &&
    (event.source === undefined ||
      (item.sessionIds.includes(event.source.sessionId) &&
        !!parseBotItemAction({ kind: 'original', itemId: item.id, ...event.source }))) &&
    typeof event.status === 'string'
  )
}

function validDecision(decision: BotItemDecision, item: StoredItem): boolean {
  const { id, at, revision, state, sessionId, affectedRequestIds, ...input } = decision
  return (
    typeof id === 'string' &&
    Number.isSafeInteger(at) &&
    revision <= item.revision &&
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

function validItem(item: StoredItem): boolean {
  return (
    !!parseBotItemAction({ kind: 'create', title: item.title }) &&
    !!parseBotItemAction({ kind: 'archive', itemId: item.id, revision: item.revision }) &&
    Number.isSafeInteger(item.createdAt) &&
    Number.isSafeInteger(item.updatedAt) &&
    typeof item.archived === 'boolean' &&
    Number.isSafeInteger(item.readRevision) &&
    (item.lastBriefAt === undefined || Number.isSafeInteger(item.lastBriefAt)) &&
    strings(item.sessionIds) &&
    item.sessionIds.length > 0 &&
    strings(item.requestIds) &&
    strings(item.ignored) &&
    strings(item.detached) &&
    Array.isArray(item.events) &&
    item.events.every((event) => validEvent(event, item)) &&
    (!item.checkpoint ||
      (Number.isSafeInteger(item.checkpoint.from) &&
        Number.isSafeInteger(item.checkpoint.through) &&
        item.checkpoint.through <= item.revision &&
        item.checkpoint.events.every((event) => validEvent(event, item)))) &&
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

  async load(botId: string, writing = false): Promise<StoredItem[]> {
    let text: string
    try {
      if (!(await lstat(this.dir)).isDirectory() || !(await lstat(this.file)).isFile()) {
        throw new Error('Unsafe Bot item store')
      }
      text = await readFile(this.file, 'utf8')
    } catch (error) {
      if ((error as NodeJS.ErrnoException).code === 'ENOENT') return []
      throw error
    }
    const data = JSON.parse(text) as { version: number; botId: string; items: StoredItem[] }
    if (data.version !== 1 || !Array.isArray(data.items) || !data.items.every(validItem)) {
      throw new Error('Cannot read Bot items')
    }
    if (data.botId !== botId) {
      if (writing) throw new Error('Bot items unavailable')
      return []
    }
    return data.items
  }

  async update<T>(botId: string, fn: (items: StoredItem[]) => Promise<T>): Promise<T> {
    const previous = writes.get(this.file) ?? Promise.resolve()
    const task = previous.then(async () => {
      const items = await this.load(botId, true)
      const before = JSON.stringify(items)
      const result = await fn(items)
      if (before !== JSON.stringify(items)) {
        await mkdir(this.dir, { recursive: true, mode: 0o700 })
        const tmp = await lstat(this.file + '.tmp').catch((error) => {
          if (error.code !== 'ENOENT') throw error
          return null
        })
        if (!(await lstat(this.dir)).isDirectory() || (tmp && (!tmp.isFile() || tmp.nlink > 1))) {
          throw new Error('Unsafe Bot item store')
        }
        await writeFileAtomic(this.file, JSON.stringify({ version: 1, botId, items }) + '\n')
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
