import { createHash } from 'node:crypto'
import { lstat, mkdir, readFile } from 'node:fs/promises'
import path from 'node:path'
import type { BotItem, BotItemDecision, BotItemSuggestion } from '@shared/bot-items'
import type { BotMemoryProposal } from '@shared/bots'
import type { MemoryDraft, MemoryEntry } from '@shared/memory'
import { HostError, notFound } from '../errors'
import { writeFileAtomic } from '../storage'
import { includesOwnerQuotes } from '../bots/owner-input'
import type { MemoryService } from './service'
import { secretKind } from './secrets'

const DAY = 24 * 60 * 60 * 1000
const VISIBLE_FOR = 7 * DAY
const IGNORE_FOR = 30 * DAY
const MAX_CARDS = 2
const MAX_HISTORY = 512

type Suggestion = NonNullable<BotMemoryProposal['suggestion']>
export type BotSuggestionDraft = {
  key: string
  sessionId: string
  suggestion: Suggestion
  version: string
  itemId: string
}
type Disposition = {
  key: string
  item?: string
  state: 'shown' | 'snoozed' | 'rejected' | 'saved'
  at: number
}

function fold(text: string): string {
  return text.normalize('NFKC').toLowerCase().replace(/\s+/g, ' ').trim()
}

function digest(fields: unknown): string {
  return createHash('sha256').update(JSON.stringify(fields)).digest('hex')
}

const STABLE_CHOICE =
  /^(?:for (?:this|my) bot[,:]\s*(?:please\s+)?(?:always|never)\b|in (?:all|future) (?:bot )?chats[,:]|(?:这个\s*Bot|这个助手|本\s*Bot|本助手)\s*(?:以后|今后|一律|始终))/iu
const THIS_TIME =
  /\b(?:this (?:time|task|run|job|request)|for now|only today)\b|这次|本次|仅限本|只在当前/iu

export function preferenceDraft(
  item: BotItem,
  decision: BotItemDecision,
  original?: string,
): BotSuggestionDraft | null {
  if (
    decision.state !== 'confirmed' ||
    decision.requestId ||
    decision.expiresAt !== undefined ||
    !STABLE_CHOICE.test(decision.text) ||
    THIS_TIME.test(decision.text) ||
    decision.text.length > 500 ||
    (original === undefined
      ? Boolean(decision.messageId)
      : !includesOwnerQuotes(original, [decision.text]))
  )
    return null
  const draft = {
    title: Array.from(decision.text.replace(/\s+/g, ' ')).slice(0, 80).join(''),
    description: '',
    body: decision.text,
  }
  return {
    itemId: item.id,
    key: digest(['preference', fold(decision.text)]),
    sessionId: decision.sessionId,
    suggestion: { kind: 'preference', draft },
    version: digest([item.id, item.revision, decision.id]),
  }
}

export function procedureDraft(
  item: BotItem,
  procedure: BotItemSuggestion,
  sessionId: string,
  evidence: readonly string[],
): BotSuggestionDraft {
  const { trigger, steps, criteria, kind } = procedure.draft
  const draft = {
    title: Array.from(trigger.replace(/\s+/g, ' ')).slice(0, 80).join(''),
    description: Array.from(criteria.replace(/\s+/g, ' ')).slice(0, 200).join(''),
    body: [steps.trim(), criteria.trim()].filter(Boolean).join('\n\n'),
  }
  return {
    itemId: item.id,
    key: digest(['procedure', procedure.id]),
    sessionId,
    suggestion: { kind, draft, verifiedRuns: evidence.length },
    version: digest([item.id, item.revision, evidence, draft]),
  }
}

type ScanState = { cursor?: string; records: Disposition[] }
export type SuggestionPage = <T extends { id: string }>(items: T[]) => T[]

// Recheck visible sources first so the next scan cannot invalidate an answer.
// Keep only opaque positions. Never copy decisions or original messages to this store.
function suggestionPage(state: ScanState): SuggestionPage {
  return (items) => {
    const limit = 5
    if (items.length <= limit) {
      delete state.cursor
      return items
    }
    const ids = items.map((item) => digest(item.id))
    const shown = new Set(
      state.records.filter((r) => r.state === 'shown' && r.item).map((r) => r.item),
    )
    const pending = items.filter((_, index) => shown.has(ids[index])).slice(0, MAX_CARDS)
    const selected = new Set(pending.length ? pending : [items[0]!])
    let pos = state.cursor ? ids.indexOf(state.cursor) : -1
    for (let i = 0; i < items.length && selected.size < limit; i++) {
      pos = (pos + 1) % items.length
      selected.add(items[pos]!)
    }
    state.cursor = ids[pos]!
    return [...selected]
  }
}

interface Scope {
  active(): boolean
  idle(): boolean
  drafts(page: SuggestionPage): Promise<BotSuggestionDraft[]>
}

function represented(key: string, draft: MemoryDraft, memory: readonly MemoryEntry[]): boolean {
  const title = fold(draft.title)
  const body = fold(draft.body)
  return memory.some(
    (entry) =>
      entry.id === key.slice(0, 48) ||
      fold(entry.title) === title ||
      (body && (fold(entry.body) === body || fold(entry.description) === body)),
  )
}

export class BotMemorySuggestions {
  private readonly work = new Map<string, Promise<unknown>>()

  constructor(
    private readonly memory: MemoryService,
    private readonly now: () => number,
  ) {}

  private exclusive<T>(botId: string, run: () => Promise<T>): Promise<T> {
    const task = (this.work.get(botId) ?? Promise.resolve()).then(run)
    const tail = task.catch(() => {})
    this.work.set(botId, tail)
    void tail.then(() => {
      if (this.work.get(botId) === tail) this.work.delete(botId)
    })
    return task
  }

  private requireAccess(scope: Scope): void {
    if (!this.memory.enabled || !scope.active())
      throw new HostError('forbidden', 'Personal Bot memory suggestions are unavailable.')
  }

  private file(botId: string): string {
    return path.join(this.memory.botFolder(botId), 'suggestions.json')
  }

  private async read(botId: string): Promise<ScanState> {
    const file = this.file(botId)
    try {
      const stat = await lstat(file)
      if (!stat.isFile() || stat.size > 65_536) throw new Error('Unsafe Bot suggestion store')
      const state = JSON.parse(await readFile(file, 'utf8')) as ScanState & { version: number }
      if (
        state.version !== 1 ||
        (state.cursor !== undefined && !/^[a-f0-9]{64}$/.test(state.cursor)) ||
        !Array.isArray(state.records) ||
        state.records.length > MAX_HISTORY ||
        new Set(state.records.map((record) => record.key)).size !== state.records.length ||
        !state.records.every(
          (record) =>
            /^[a-f0-9]{64}$/.test(record.key) &&
            (record.item === undefined || /^[a-f0-9]{64}$/.test(record.item)) &&
            Number.isSafeInteger(record.at) &&
            ['shown', 'snoozed', 'rejected', 'saved'].includes(record.state),
        )
      )
        throw new Error('Invalid Bot suggestion store')
      return { records: state.records, cursor: state.cursor }
    } catch (error) {
      if ((error as NodeJS.ErrnoException).code === 'ENOENT') return { records: [] }
      throw error
    }
  }

  private async write(
    botId: string,
    scope: Scope,
    records: Disposition[],
    cursor?: string,
  ): Promise<void> {
    this.requireAccess(scope)
    const file = this.file(botId)
    const dir = path.dirname(file)
    await mkdir(dir, { recursive: true, mode: 0o700 })
    const tmp = await lstat(file + '.tmp').catch((error: NodeJS.ErrnoException) => {
      if (error.code !== 'ENOENT') throw error
      return null
    })
    if (!(await lstat(dir)).isDirectory() || (tmp && (!tmp.isFile() || tmp.nlink > 1)))
      throw new Error('Unsafe Bot suggestion store')
    this.requireAccess(scope)
    await writeFileAtomic(file, JSON.stringify({ version: 1, records, cursor }) + '\n')
  }

  private async cards(botId: string, scope: Scope, scan: ScanState, at: number) {
    this.requireAccess(scope)
    const { records } = scan
    const drafts = await scope.drafts(suggestionPage(scan))
    this.requireAccess(scope)
    if (!drafts.length) return []
    const memory = await this.memory.list({ layer: 'bot', botId })
    this.requireAccess(scope)
    const visible = new Map<
      string,
      { draft: BotSuggestionDraft; card: BotMemoryProposal; record?: Disposition }
    >()
    const known = new Map(records.map((entry) => [entry.key, entry]))
    const titles = new Set<string>()
    const bodies = new Set<string>()
    for (const value of drafts) {
      const { key, suggestion, sessionId, version } = value
      const { draft } = suggestion
      const record = known.get(key)
      if (
        (record && record.state !== 'shown') ||
        (!record && (!scope.idle() || records.length >= MAX_HISTORY)) ||
        represented(key, draft, memory) ||
        draft.body.trim() === '' ||
        draft.title.trim() === '' ||
        secretKind([draft.title, draft.description, draft.body].join('\n')) ||
        titles.has(fold(draft.title)) ||
        bodies.has(fold(draft.body)) ||
        visible.has(key)
      )
        continue
      titles.add(fold(draft.title))
      bodies.add(fold(draft.body))
      visible.set(key, {
        draft: value,
        record,
        card: {
          entryId: 'suggestion-' + version,
          sessionId,
          title: draft.title,
          description: draft.description,
          createdAt: record?.at ?? at,
          suggestion,
        },
      })
    }
    const pinned = [...visible.values()].filter(({ record }) => record)
    const fresh = [...visible.values()].filter(({ record }) => !record)
    return [...pinned, ...fresh.slice(0, MAX_HISTORY - records.length)].slice(0, MAX_CARDS)
  }

  private current(records: Disposition[], at: number): Disposition[] {
    return records
      .map((record): Disposition =>
        record.state === 'shown' && at >= record.at + VISIBLE_FOR
          ? { ...record, state: 'snoozed', at: record.at + VISIBLE_FOR }
          : record,
      )
      .filter((record) => record.state !== 'snoozed' || at < record.at + IGNORE_FOR)
  }

  list(botId: string, scope: Scope): Promise<BotMemoryProposal[]> {
    return this.exclusive(botId, async () => {
      if (!this.memory.enabled || !scope.active() || !scope.idle()) return []
      const before = await this.read(botId)
      const at = this.now()
      const scan = { records: this.current(before.records, at), cursor: before.cursor }
      const { records } = scan
      const cards = await this.cards(botId, scope, scan, at)
      if (!scope.idle()) return []
      const updated = [
        ...records,
        ...cards.flatMap(({ draft, record }): Disposition[] =>
          record ? [] : [{ key: draft.key, item: digest(draft.itemId), state: 'shown', at }],
        ),
      ].slice(0, MAX_HISTORY)
      if (
        before.cursor !== scan.cursor ||
        JSON.stringify(before.records) !== JSON.stringify(updated)
      )
        await this.write(botId, scope, updated, scan.cursor)
      this.requireAccess(scope)
      return cards.map(({ card }) => card)
    })
  }

  answer(
    botId: string,
    scope: Scope,
    input: {
      sessionId: string
      entryId: string
      decision: 'remember' | 'skip' | 'later'
      draft?: MemoryDraft
    },
  ): Promise<void> {
    return this.exclusive(botId, async () => {
      this.requireAccess(scope)
      const at = this.now()
      const previous = await this.read(botId)
      const records = this.current(previous.records, at)
      const match = (await this.cards(botId, scope, { records, cursor: previous.cursor }, at)).find(
        ({ card, record }) =>
          record && card.sessionId === input.sessionId && card.entryId === input.entryId,
      )
      if (!match) throw notFound('This memory suggestion is no longer available.')
      const key = match.draft.key
      const state =
        input.decision === 'skip' ? 'rejected' : input.decision === 'later' ? 'snoozed' : 'saved'
      if (state === 'saved') {
        await this.memory.save(
          { layer: 'bot', botId },
          null,
          input.draft ?? match.draft.suggestion.draft,
          { agentId: null, sessionId: null },
          undefined,
          { checkAccess: () => this.requireAccess(scope), newEntryId: key.slice(0, 48) },
        )
      }
      await this.write(
        botId,
        scope,
        records.map((record) => (record.key === key ? { key, state, at } : record)),
        previous.cursor,
      )
    })
  }
}
