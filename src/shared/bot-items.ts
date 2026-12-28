import type { BotRequestStatus } from './bots'
import type { BotReviewState } from './bot-review'

export const BOT_BRIEF_SECTIONS = [
  'latest',
  'advice',
  'agreements',
  'decisions',
  'progress',
  'questions',
  'next',
] as const
export type BotBriefSection = (typeof BOT_BRIEF_SECTIONS)[number]

export interface BotItemMessage {
  id: string
  sessionId: string
  role: 'user' | 'assistant'
  text: string
  at: number
}

export interface BotItemTurn {
  sessionId: string
  messageId: string
  text: string
  references?: readonly string[]
}

export interface BotItemRef {
  itemId: string
  revision: number
}

export interface BotItemDispatchRef extends BotItemRef {
  requestId?: string
}

export interface BotItemOrderedList {
  id: string
  revision: number
  items: BotItemRef[]
}

export const BOT_ITEM_LIST_LIMIT = 12
export const BOT_ITEM_FOCUS_LIMIT = 6

export interface BotItemDecision {
  id: string
  revision: number
  state: 'proposal' | 'confirmed' | 'constraint' | 'pending' | 'revoked' | 'superseded'
  /** Restrictive only. The original sentence is in text and only the owner can release it. */
  holdMerge?: true
  text: string
  at: number
  sessionId: string
  messageId?: string
  requestId?: string
  expiresAt?: number
  replaces?: string
  affectedRequestIds: string[]
}

export interface BotItemDraft {
  kind: 'skill' | 'workflow'
  trigger: string
  parameters: string
  steps: string
  permissions: string
  criteria: string
}

export interface BotItemSuggestion {
  id: string
  draft: BotItemDraft
  requestIds: string[]
}

export interface BotItemDelegation {
  roleId: string
  handoffId: string
  sessionId: string
  entryId?: string
  title: string
  at: number
  status: 'pending' | 'running' | 'completed' | 'failed' | 'uncertain'
}

export interface BotItemActivity {
  requestId: string
  /** Earlier hosts omitted the event time from their textual progress log. */
  at?: number
  status: BotRequestStatus
  review?: BotReviewState
  progress?: string
}

export interface BotItem {
  /** Recent transitions for the owner's detail view, derived from the journal. */
  activity?: BotItemActivity[]
  /** Derived from this chat's outbound assignments. Never the recipient's private requests. */
  delegations?: BotItemDelegation[]
  id: string
  title: string
  revision: number
  createdAt: number
  updatedAt: number
  archived: boolean
  sessionIds: string[]
  requestIds: string[]
  sources: { sessionId: string; messageId: string; requestId?: string; decisionId?: string }[]
  decisions: BotItemDecision[]
  manual: Partial<Record<BotBriefSection, string>>
  automatic: Record<BotBriefSection, string>
  suggestions: BotItemSuggestion[]
}

type BotItemChange =
  | { kind: 'archive' | 'restore' }
  | { kind: 'link' | 'unlink'; requestId: string }
  | { kind: 'move'; requestId: string; targetItemId: string; targetRevision: number }
  | { kind: 'rename'; title: string }
  | { kind: 'hold_merge'; text: string }
  | { kind: 'edit'; section: BotBriefSection; text: string }
  | {
      kind: 'decide'
      state: Exclude<BotItemDecision['state'], 'superseded'>
      text: string
      replaces?: string
      expiresAt?: number
      messageId?: string
      sessionId?: string
      requestId?: string
    }
  | { kind: 'ignore'; suggestionId: string }
  | { kind: 'draft'; suggestionId: string; draft: BotItemDraft }

export type BotItemAction =
  | { kind: 'list'; archived?: boolean; offset?: number }
  | {
      kind: 'search'
      query: string
      sessionId?: string
      requestId?: string
      since?: number
      until?: number
      archived?: boolean
      offset?: number
    }
  | { kind: 'detail'; itemId: string }
  | { kind: 'return'; itemId: string; deferRead?: true }
  | { kind: 'read_brief'; itemId: string; through: number }
  | { kind: 'original'; itemId: string; sessionId: string; messageId: string }
  | { kind: 'create'; title: string; requestId?: string }
  | { kind: 'publish'; items: BotItemRef[] }
  | { kind: 'focus'; items: BotItemRef[] }
  | { kind: 'resolve'; listId: string; listRevision: number; position: number }
  | (BotItemRef & BotItemChange)

export interface BotItemResult {
  items: BotItem[]
  item?: BotItem
  nextOffset?: number
  ambiguous?: boolean
  semantic?: 'off' | 'unavailable' | 'local'
  messages?: BotItemMessage[]
  unavailable?: boolean
  affectedRequestIds?: string[]
  brief?: string
  /** Stable links only. Resolve the labels from the owner's current view. */
  briefChanges?: { requestIds: string[]; decisionIds: string[] }
  orderedList?: BotItemOrderedList
  display?: string
  shownRevision?: number
}

function record(value: unknown): value is Record<string, unknown> {
  return (
    typeof value === 'object' &&
    value !== null &&
    !Array.isArray(value) &&
    (Object.getPrototypeOf(value) === Object.prototype || Object.getPrototypeOf(value) === null)
  )
}

function fields(value: Record<string, unknown>, names: string[]): boolean {
  return Object.keys(value).every((key) => names.includes(key))
}

function text(value: unknown, limit: number): value is string {
  return (
    typeof value === 'string' && value.length <= limit && !!value.trim() && !value.includes('\0')
  )
}

function id(value: unknown): value is string {
  return text(value, 256) && !/\s/.test(value)
}

function time(value: unknown): value is number {
  return typeof value === 'number' && Number.isSafeInteger(value) && value >= 0
}

function revision(value: unknown): value is number {
  return time(value) && value > 0
}

function itemRef(value: Record<string, unknown>): value is Record<string, unknown> & BotItemRef {
  return id(value.itemId) && revision(value.revision)
}

export function parseBotItemDispatchRef(value: unknown): BotItemDispatchRef | null {
  if (
    !record(value) ||
    !fields(value, ['itemId', 'revision', 'requestId']) ||
    !itemRef(value) ||
    (value.requestId !== undefined && !id(value.requestId))
  )
    return null
  return { itemId: value.itemId, revision: value.revision, requestId: value.requestId }
}

function itemRefs(value: unknown, limit: number): boolean {
  return (
    Array.isArray(value) &&
    value.length > 0 &&
    value.length <= limit &&
    value.every((ref) => record(ref) && fields(ref, ['itemId', 'revision']) && itemRef(ref)) &&
    new Set(value.map(({ itemId }) => itemId)).size === value.length
  )
}

export function isBotItemDraft(value: unknown): value is BotItemDraft {
  const keys = ['trigger', 'parameters', 'steps', 'permissions', 'criteria']
  return (
    record(value) &&
    fields(value, ['kind', ...keys]) &&
    (value.kind === 'skill' || value.kind === 'workflow') &&
    keys.every((key) => text(value[key], 2000))
  )
}

function validAction(
  value: Record<string, unknown>,
): value is Record<string, unknown> & BotItemAction {
  const only = (...keys: string[]) => fields(value, ['kind', ...keys])
  const change = (...keys: string[]) => itemRef(value) && only('itemId', 'revision', ...keys)
  const page = () =>
    (value.archived === undefined || typeof value.archived === 'boolean') &&
    (value.offset === undefined || time(value.offset))
  const optionalId = (v: unknown) => v === undefined || id(v)
  switch (value.kind) {
    case 'list':
      return page() && only('archived', 'offset')
    case 'search':
      return (
        page() &&
        only('query', 'sessionId', 'requestId', 'since', 'until', 'archived', 'offset') &&
        text(value.query, 500) &&
        optionalId(value.sessionId) &&
        optionalId(value.requestId) &&
        (value.since === undefined || time(value.since)) &&
        (value.until === undefined || (time(value.until) && value.until >= (value.since ?? 0)))
      )
    case 'create':
      return only('title', 'requestId') && text(value.title, 200) && optionalId(value.requestId)
    case 'detail':
      return only('itemId') && id(value.itemId)
    case 'return':
      return (
        only('itemId', 'deferRead') &&
        id(value.itemId) &&
        (value.deferRead === undefined || value.deferRead === true)
      )
    case 'read_brief':
      return only('itemId', 'through') && id(value.itemId) && revision(value.through)
    case 'original':
      return (
        only('itemId', 'sessionId', 'messageId') &&
        id(value.itemId) &&
        id(value.sessionId) &&
        id(value.messageId)
      )
    case 'publish':
    case 'focus':
      return (
        only('items') &&
        itemRefs(value.items, value.kind === 'publish' ? BOT_ITEM_LIST_LIMIT : BOT_ITEM_FOCUS_LIMIT)
      )
    case 'resolve':
      return (
        only('listId', 'listRevision', 'position') &&
        id(value.listId) &&
        revision(value.listRevision) &&
        revision(value.position) &&
        value.position <= BOT_ITEM_LIST_LIMIT
      )
    case 'archive':
    case 'restore':
      return change()
    case 'link':
    case 'unlink':
      return change('requestId') && id(value.requestId)
    case 'move':
      return (
        change('requestId', 'targetItemId', 'targetRevision') &&
        id(value.requestId) &&
        id(value.targetItemId) &&
        value.targetItemId !== value.itemId &&
        revision(value.targetRevision)
      )
    case 'rename':
      return change('title') && text(value.title, 200)
    case 'edit':
      return (
        change('section', 'text') &&
        BOT_BRIEF_SECTIONS.some((key) => key === value.section) &&
        (value.text === '' || text(value.text, 4000))
      )
    case 'hold_merge':
      return change('text') && text(value.text, 2000)
    case 'decide':
      return (
        change('state', 'text', 'replaces', 'expiresAt', 'messageId', 'sessionId', 'requestId') &&
        ['proposal', 'pending', 'confirmed', 'constraint', 'revoked'].some(
          (state) => state === value.state,
        ) &&
        text(value.text, 2000) &&
        optionalId(value.replaces) &&
        (value.state !== 'revoked' || id(value.replaces)) &&
        (value.expiresAt === undefined || time(value.expiresAt)) &&
        optionalId(value.requestId) &&
        optionalId(value.messageId) &&
        (value.sessionId === undefined || (id(value.sessionId) && id(value.messageId)))
      )
    case 'ignore':
      return change('suggestionId') && id(value.suggestionId)
    case 'draft':
      return (
        change('suggestionId', 'draft') && id(value.suggestionId) && isBotItemDraft(value.draft)
      )
    default:
      return false
  }
}

export function parseBotItemAction(value: unknown): BotItemAction | null {
  return record(value) && validAction(value) ? value : null
}
