import { randomUUID } from 'node:crypto'
import { includesOwnerQuotes } from './owner-input'
import { estimatedTokens } from './context-budget'
import { setImmediate } from 'node:timers/promises'
import {
  parseBotItemAction,
  parseBotItemDispatchRef,
  type BotItem,
  type BotItemAction,
  type BotItemDecision,
  type BotItemDispatchRef,
  type BotItemMessage,
  type BotItemRef,
  type BotItemResult,
  type BotItemTurn,
} from '@shared/bot-items'
import { effective, taskKey } from '@shared/bot-item-brief'
import type { BotRequest } from '@shared/bots'
import {
  activeDuring,
  blocked,
  history,
  project,
  rank,
  recall,
  reference,
  sourceRefs,
  stage,
  turnQueries,
  type Candidate,
  type RecallMatch,
} from './items-recall'
import { listDigest, listDisplay, shownList } from './items-conversation'
import { createItemSearch, documentsFor, type ItemSearch } from './item-semantic'
import {
  ItemStore,
  rememberList,
  type ItemEvent,
  type StoredItem,
  type StoredList,
} from './items-store'

export interface BotItemContext {
  botId: string
  sessionId: string
  sessionIds: readonly string[]
  owner: boolean
  user?: boolean
  requests: readonly BotRequest[]
  query?: string
  turn?: BotItemTurn
  briefs?: boolean
  briefMinutes?: number
  semanticSearch?: boolean
  readMessages?: (sessionId: string, messageId: string) => Promise<readonly BotItemMessage[]>
  localSearch?: ItemSearch
  refreshSearch?: () => BotItemContext | undefined
  windowTokens?: number
  remainingTokens?: number
  contextTokens?: number
  shares?: import('./context-budget').RebuildShares
  delivery?: import('./context-delivery').ContextDelivery
  toolTokens?: number
  replayTokens?: number
  roomItem?: string | null
}

function authorized(ctx: BotItemContext): boolean {
  return ctx.owner === true && !!ctx.sessionId && ctx.sessionIds.includes(ctx.sessionId)
}

function requestMap(ctx: BotItemContext): Map<string, BotRequest> {
  const allowed = new Map<string, BotRequest>()
  for (const request of ctx.requests) {
    if (
      request.botId === ctx.botId &&
      request.source.kind === 'main' &&
      request.source.sessionId &&
      ctx.sessionIds.includes(request.source.sessionId) &&
      !request.handedOff &&
      !request.handoffChain &&
      !request.parentRequestId
    )
      allowed.set(request.id, request)
  }
  return allowed
}

async function original(
  ctx: BotItemContext,
  sessionId: string,
  messageId: string,
): Promise<BotItemMessage[]> {
  if (!ctx.readMessages || !ctx.sessionIds.includes(sessionId)) return []
  const messages = await ctx.readMessages(sessionId, messageId).catch(() => [])
  const index = messages.findIndex(
    (m) => m.sessionId === sessionId && m.id === messageId && m.role === 'user',
  )
  if (index === -1) return []
  return messages
    .slice(
      ...(ctx.roomItem !== undefined && ctx.sessionId !== sessionId
        ? ([index, index + 1] as const)
        : ([Math.max(0, index - 2), index + 3] as const)),
    )
    .filter((m) => m.sessionId === sessionId && (m.role === 'user' || m.role === 'assistant'))
    .map(({ id, role, text, at }) => ({ sessionId, id, role, text, at }))
}

async function ownerTurn(ctx: BotItemContext): Promise<BotItemMessage | undefined> {
  const turn = ctx.turn
  if (turn?.sessionId !== ctx.sessionId || !currentOwnerTurn(ctx)) return
  const source = (await original(ctx, turn.sessionId, turn.messageId)).find(
    (message) => message.id === turn.messageId && message.role === 'user',
  )
  if (currentOwnerTurn(ctx)) return source
}

function proofSources(request: BotRequest) {
  const review = request.acceptance
  const sources = []
  if (review?.verification) sources.push(review.verification)
  if (review?.reviewerId || review?.reviewerProof) {
    sources.push({
      requestId: review.reviewerId ?? review.reviewerProof!.requestId,
      hostId: request.targetHostId,
      proof: review.reviewerProof,
    })
  }
  return sources
}

function pinned(item: StoredItem): string[] {
  return [...item.requestIds, ...history(item).flatMap((event) => event.proofIds ?? [])]
}

async function visible(
  item: StoredItem,
  ctx: BotItemContext,
  allowed: Map<string, BotRequest>,
  incoming?: BotRequest,
): Promise<Candidate | null> {
  if (
    ctx.roomItem !== undefined &&
    (ctx.roomItem === null ? !item.sessionIds.includes(ctx.sessionId) : ctx.roomItem !== item.id)
  )
    return null
  if (item.sessionIds.some((id) => !ctx.sessionIds.includes(id))) return null
  const requests: BotRequest[] = incoming ? [incoming] : []
  for (const id of item.requestIds) {
    const request = allowed.get(id)
    if (!request || !item.sessionIds.includes(request.source.sessionId!)) return null
    requests.push(request)
  }
  for (const request of requests) {
    for (const { requestId, hostId, proof } of proofSources(request)) {
      const source = allowed.get(requestId)
      if (
        !source ||
        source.targetHostId !== hostId ||
        source.source.sessionId !== request.source.sessionId ||
        (proof &&
          (proof.requestId !== source.id ||
            proof.hostId !== hostId ||
            proof.sessionId !== source.sessionId))
      )
        return null
      if (
        source.acceptance?.messageId &&
        !(await original(ctx, source.source.sessionId!, source.acceptance.messageId)).length
      )
        return null
    }
  }
  const originals = new Map<string, BotItemMessage>()
  const candidate = { item, requests }
  for (const ref of sourceRefs(candidate)) {
    const key = JSON.stringify([ref.sessionId, ref.messageId])
    if (originals.has(key)) continue
    const source = (await original(ctx, ref.sessionId, ref.messageId)).find(
      (message) => message.id === ref.messageId && message.role === 'user',
    )
    if (!source) return null
    originals.set(key, source)
  }
  return { ...candidate, originals: [...originals.values()] }
}

function touch(item: StoredItem): void {
  item.revision++
  item.updatedAt = Date.now()
}

function observe(item: StoredItem, r: BotRequest): boolean {
  const previous =
    item.events.findLast((e) => e.requestId === r.id) ??
    item.checkpoint?.events.findLast((e) => e.requestId === r.id)
  const round = r.acceptance?.revision ?? 0
  const status = stage(r)
  const messageId = r.acceptance?.messageId
  const proofs = proofSources(r).map((source) => source.requestId)
  if (previous && round < previous.round) return false
  if (previous?.round === round) {
    if (previous.at > r.updatedAt) return false
    if (
      previous.status === status &&
      previous.source?.messageId === messageId &&
      (previous.proofIds?.length ?? 0) === proofs.length &&
      proofs.every((id) => previous.proofIds?.includes(id))
    )
      return false
  }
  if (!item.requestIds.includes(r.id)) item.requestIds.push(r.id)
  if (!item.sessionIds.includes(r.source.sessionId!)) item.sessionIds.push(r.source.sessionId!)
  touch(item)
  item.events.push({
    revision: item.revision,
    requestId: r.id,
    at: r.updatedAt,
    status,
    round,
    ...(messageId && { source: { sessionId: r.source.sessionId!, messageId } }),
    ...(proofs.length && { proofIds: proofs }),
  })
  return true
}

function newItem(title: string, sessionId: string): StoredItem {
  const now = Date.now()
  return {
    id: randomUUID(),
    title: title.trim(),
    revision: 1,
    createdAt: now,
    updatedAt: now,
    archived: false,
    sessionIds: [sessionId],
    requestIds: [],
    manual: {},
    decisions: [],
    events: [],
    readRevision: 0,
    ignored: [],
    drafts: [],
    detached: [],
  }
}

function detach({ item, requests }: Candidate, ids: ReadonlySet<string>): void {
  item.requestIds = item.requestIds.filter((id) => !ids.has(id))
  for (const id of ids) if (!item.detached.includes(id)) item.detached.push(id)
  item.events = item.events.filter((event) => !ids.has(event.requestId))
  if (item.checkpoint)
    item.checkpoint.events = item.checkpoint.events.filter((event) => !ids.has(event.requestId))
  item.decisions = item.decisions.filter(
    (decision) => !decision.requestId || !ids.has(decision.requestId),
  )
  for (const decision of item.decisions)
    decision.affectedRequestIds = decision.affectedRequestIds.filter((id) => !ids.has(id))
  item.sessionIds = [
    ...new Set([
      item.sessionIds[0]!,
      ...requests.filter((r) => !ids.has(r.id)).map((r) => r.source.sessionId!),
      ...item.decisions.map((decision) => decision.sessionId),
    ]),
  ]
  touch(item)
}

function moveWork(from: Candidate, to: StoredItem, requestId: string): string[] {
  const root = from.requests.find((request) => request.id === requestId)
  if (!root) throw new Error('Unlinked work')
  const attempts = from.requests.filter((request) => taskKey(request) === taskKey(root))
  const ids = new Set(attempts.map((request) => request.id))
  if (to.requestIds.some((id) => ids.has(id))) throw new Error('Work is already linked')
  const events = history(from.item).filter((event) => ids.has(event.requestId))
  const decisions = from.item.decisions.filter(
    (decision) => decision.requestId && ids.has(decision.requestId),
  )
  detach(from, ids)
  touch(to)
  to.detached = to.detached.filter((id) => !ids.has(id))
  for (const id of ids) to.requestIds.push(id)
  to.sessionIds = [
    ...new Set([
      ...to.sessionIds,
      ...attempts.map((r) => r.source.sessionId!),
      ...decisions.map((d) => d.sessionId),
    ]),
  ]
  to.events.push(...events.map((event) => ({ ...event, revision: to.revision })))
  to.decisions.push(
    ...decisions.map((decision) => ({
      ...decision,
      revision: to.revision,
      affectedRequestIds: decision.affectedRequestIds.filter((id) => ids.has(id)),
    })),
  )
  return [...ids]
}

async function decide(
  { item, requests }: Candidate,
  action: Extract<BotItemAction, { kind: 'decide' }>,
  ctx: BotItemContext,
  hold?: BotItemMessage,
): Promise<string[]> {
  const { state, requestId, messageId, replaces, expiresAt } = action
  const sessionId = action.sessionId ?? ctx.sessionId
  if (
    ctx.user !== true &&
    !hold &&
    (replaces || (state !== 'pending' && state !== 'proposal') || sessionId !== ctx.sessionId)
  ) {
    throw new Error('Owner confirmation required')
  }
  if (messageId && !hold && !(await original(ctx, sessionId, messageId)).length)
    throw new Error('Original unavailable')
  const scope = requestId && requests.find((r) => r.id === requestId)
  if (requestId && !scope) throw new Error('Unlinked work')
  const scopedIds = scope
    ? requests.filter((r) => taskKey(r) === taskKey(scope)).map((r) => r.id)
    : undefined
  const previous = item.decisions.find((d) => d.id === replaces)
  if (
    replaces &&
    (!previous ||
      previous.state === 'superseded' ||
      previous.state === 'revoked' ||
      (previous.requestId ? !scopedIds?.includes(previous.requestId) : !!scopedIds))
  )
    throw new Error('Check the decision and its scope')
  const now = Date.now()
  if (expiresAt !== undefined && expiresAt <= now) throw new Error('Expiry must be in the future')
  const changed =
    state === 'constraint' || state === 'confirmed' || (previous && effective(previous, now))
  const affectedRequestIds = changed ? (scopedIds ?? [...item.requestIds]) : []
  if (previous) previous.state = 'superseded'
  if (!item.sessionIds.includes(sessionId)) item.sessionIds.push(sessionId)
  touch(item)
  const decision: BotItemDecision = {
    id: randomUUID(),
    revision: item.revision,
    sessionId,
    at: now,
    text: action.text.trim(),
    ...(hold ? { holdMerge: true } : {}),
    state,
    messageId,
    requestId,
    expiresAt,
    replaces,
    affectedRequestIds,
  }
  item.decisions.push(decision)
  return affectedRequestIds
}

function acknowledge(item: StoredItem, through: number) {
  if (through > item.revision) throw new Error('Invalid item revision')
  if (through <= item.readRevision) return
  item.readRevision = through
  // An older window must not start a cooldown for a newer, unseen change.
  if (through === item.revision) item.lastBriefAt = Date.now()
  else delete item.lastBriefAt
}

function changeBrief(
  item: StoredItem,
  brief: BotItem,
  ctx: BotItemContext,
  now: number,
): Pick<BotItemResult, 'brief' | 'briefChanges'> | undefined {
  if (item.readRevision >= item.revision) return
  if (
    ctx.briefMinutes &&
    item.lastBriefAt !== undefined &&
    now >= item.lastBriefAt &&
    now - item.lastBriefAt < ctx.briefMinutes * 60_000
  )
    return
  const events = history(item)
    .filter((e) => e.revision > item.readRevision)
    .slice(-8)
  const decisions = item.decisions
    .filter(
      (d) =>
        d.revision > item.readRevision &&
        (effective(d, now) || d.state === 'revoked' || d.state === 'pending'),
    )
    .slice(-8)
  const changes = [
    ...events.map(({ requestId, status, revision }) => ({
      requestId,
      revision,
      text: requestId + ' ' + status,
    })),
    ...decisions.map(({ id, state, text, revision }) => ({
      decisionId: id,
      revision,
      text: state + ' ' + text,
    })),
  ]
    .sort((a, b) => a.revision - b.revision)
    .slice(-8)
  if (!changes.length) return
  const text = [
    brief.automatic.latest,
    ...changes.map((entry) => entry.text),
    brief.automatic.questions,
    brief.manual.next || brief.automatic.next,
  ]
    .filter(Boolean)
    .join('\n')
    .slice(0, 2000)
  if (
    estimatedTokens(text) > Math.min(ctx.remainingTokens ?? Infinity, ctx.windowTokens ?? Infinity)
  )
    return
  const requestIds = new Set<string>()
  const decisionIds: string[] = []
  for (const change of changes) {
    if ('requestId' in change) requestIds.add(change.requestId)
    else decisionIds.push(change.decisionId)
  }
  return { brief: text, briefChanges: { requestIds: [...requestIds], decisionIds } }
}

type Search = Extract<BotItemAction, { kind: 'list' | 'search' }>

async function candidatesFor(
  store: ItemStore,
  action: Search,
  ctx: BotItemContext,
  previous?: Candidate[],
) {
  if (!authorized(ctx)) return []
  const allowed = requestMap(ctx)
  const candidates: Candidate[] = []
  const search = action.kind === 'search' ? action : undefined
  const items = previous?.map(({ item }) => item) ?? (await store.load(ctx.botId))
  for (const item of items) {
    if (
      item.archived !== (action.archived ?? false) ||
      (search?.sessionId && !item.sessionIds.includes(search.sessionId)) ||
      (search?.requestId && !item.requestIds.includes(search.requestId))
    )
      continue
    const candidate = await visible(item, ctx, allowed)
    if (candidate && activeDuring(candidate, search?.since, search?.until))
      candidates.push(candidate)
  }
  if (!previous) return candidates
  // Read revisions last. A correction or deletion can race the source checks too.
  const revisions = new Map((await store.load(ctx.botId)).map((item) => [item.id, item.revision]))
  return candidates.filter(({ item }) => revisions.get(item.id) === item.revision)
}

function currentScope(ctx: BotItemContext) {
  const current = ctx.refreshSearch ? ctx.refreshSearch() : ctx
  if (
    current &&
    current.botId === ctx.botId &&
    current.sessionId === ctx.sessionId &&
    current.roomItem === ctx.roomItem &&
    authorized(current)
  )
    return current
}

function currentOwnerTurn(ctx: BotItemContext): boolean {
  return !!ctx.turn && ctx.turn.messageId === currentScope(ctx)?.turn?.messageId
}

function stillAllowed(candidates: Candidate[], scope: BotItemContext | undefined) {
  if (!scope) return []
  const allowed = requestMap(scope)
  return candidates.filter(
    ({ item, requests }) =>
      item.sessionIds.every((id) => scope.sessionIds.includes(id)) &&
      requests.every(
        (r) =>
          allowed.get(r.id) === r &&
          proofSources(r).every(({ requestId }) => allowed.has(requestId)),
      ),
  )
}

async function currentItem(
  items: StoredItem[],
  ref: BotItemRef,
  ctx: BotItemContext,
  allowed: Map<string, BotRequest>,
): Promise<Candidate> {
  const item = items.find((i) => i.id === ref.itemId && !i.archived)
  const candidate = item && (await visible(item, ctx, allowed))
  if (!candidate || !stillAllowed([candidate], currentScope(ctx)).length)
    throw new Error('Item unavailable')
  if (candidate.item.revision !== ref.revision) throw new Error('Item changed. Refresh and retry.')
  return candidate
}

function canSuggest(ctx: BotItemContext | undefined): boolean {
  return ctx?.semanticSearch === true && ctx.remainingTokens !== 0
}

async function find(store: ItemStore, action: Search, ctx: BotItemContext) {
  let candidates = await candidatesFor(store, action, ctx)
  const query = action.kind === 'search' ? action.query : ''
  const exact = () => ({
    ...rank(candidates, query, ctx.sessionId, Date.now()),
    semantic: ctx.semanticSearch ? ('unavailable' as const) : ('off' as const),
  })
  if (!query || !canSuggest(ctx) || !ctx.localSearch) return exact()

  const before = currentScope(ctx)
  candidates = stillAllowed(candidates, before)
  if (!canSuggest(before)) return exact()
  const documents = documentsFor(candidates, Date.now())
  let scores: Map<string, number> | undefined
  try {
    const result = await ctx.localSearch(query, documents)
    const hints = new Map<string, number>()
    for (const { id } of documents) {
      const value = result.get(id)
      if (value && Number.isFinite(value) && value > 0)
        hints.set(id, Math.min(value, 1 - Number.EPSILON))
    }
    scores = hints
  } catch {
    // Exact retrieval is independent of the optional local index.
  }

  const after = currentScope(ctx)
  if (!canSuggest(after)) scores = undefined
  candidates = after ? await candidatesFor(store, action, after, candidates) : []
  const current = currentScope(ctx)
  candidates = stillAllowed(candidates, current)
  if (!scores || !canSuggest(current)) return exact()

  // One changed source invalidates every score that learned from it.
  const now = Date.now()
  const fresh = documentsFor(candidates, now)
  if (
    fresh.length !== documents.length ||
    fresh.some(({ id, text, revision }, i) => {
      const prior = documents[i]!
      return id !== prior.id || revision !== prior.revision || text !== prior.text
    })
  )
    return exact()
  return { ...rank(candidates, query, ctx.sessionId, now, scores), semantic: 'local' as const }
}

export class BotItems {
  readonly localSearch = createItemSearch()
  private readonly store: ItemStore
  constructor(botFolder: string) {
    this.store = new ItemStore(botFolder)
  }

  async mergeHeld(botId: string, id: string, itemId?: string): Promise<boolean> {
    const { items } = await this.store.loadState(botId, true)
    const now = Date.now()
    return items.some(
      (item) =>
        (item.id === itemId || item.requestIds.includes(id)) &&
        item.decisions.some((d) => d.holdMerge && effective(d, now)),
    )
  }

  async pinnedIds(botId: string): Promise<string[]> {
    const { items } = await this.store.loadState(botId, true)
    return [...new Set(items.flatMap(pinned))]
  }

  async forget(
    botId: string,
    source: { requestId: string } | { sessionId: string },
  ): Promise<void> {
    await this.store.update(botId, async (items, conversations) => {
      if ('sessionId' in source) {
        const index = conversations.findIndex(({ sessionId }) => sessionId === source.sessionId)
        if (index !== -1) conversations.splice(index, 1)
      }
      for (let i = items.length - 1; i >= 0; i--) {
        const item = items[i]!
        if (
          'requestId' in source
            ? pinned(item).includes(source.requestId)
            : item.sessionIds.includes(source.sessionId)
        ) {
          items.splice(i, 1)
        }
      }
    })
  }

  async constraints(
    itemId: string,
    ctx: BotItemContext,
    logicalRequestIds?: readonly string[],
  ): Promise<string[]> {
    const { item } = await this.apply({ kind: 'detail', itemId }, ctx)
    if (!item || item.archived) throw new Error('Item unavailable')
    const now = Date.now()
    if (
      item.decisions.some(
        (d) =>
          d.state === 'pending' &&
          (d.expiresAt ?? Infinity) > now &&
          (!d.requestId || logicalRequestIds?.includes(d.requestId)),
      )
    )
      throw new Error('Resolve outstanding item requirements before continuing.')
    return [
      ...new Set(
        item.decisions
          .filter(
            (d) => (!d.requestId || logicalRequestIds?.includes(d.requestId)) && effective(d, now),
          )
          .map((d) => d.text),
      ),
    ]
  }

  async dispatch(
    ref: BotItemDispatchRef,
    ctx: BotItemContext,
  ): Promise<BotItemRef & { constraints: string[] }> {
    if (!authorized(ctx) || !parseBotItemDispatchRef(ref)) throw new Error('Item unavailable')
    return this.store.update(ctx.botId, async (items) => {
      const { item, requests } = await currentItem(items, ref, ctx, requestMap(ctx))
      const target = ref.requestId && requests.find((request) => request.id === ref.requestId)
      if (ref.requestId && (!target || target.supersededBy))
        throw new Error('Linked work changed. Refresh and retry.')
      if (
        target &&
        items.some((other) => other.id !== item.id && other.requestIds.includes(target.id))
      )
        throw new Error('Work has conflicting item links.')
      const attempts = new Set(
        target
          ? requests
              .filter((request) => taskKey(request) === taskKey(target))
              .map((request) => request.id)
          : [],
      )
      const scoped = item.decisions.filter((d) => !d.requestId || attempts.has(d.requestId))
      const now = Date.now()
      if (
        (target && target.acceptance?.conflict) ||
        scoped.some((d) => d.state === 'pending' && (d.expiresAt ?? Infinity) > now)
      )
        throw new Error('Resolve the outstanding item requirements before dispatching.')
      return {
        itemId: item.id,
        revision: item.revision,
        constraints: [
          ...new Set([
            ...(target ? (target.acceptance?.constraints ?? []) : []),
            ...scoped.filter((d) => effective(d, now)).map((d) => d.text),
          ]),
        ],
      }
    })
  }

  async record(request: BotRequest, ctx: BotItemContext): Promise<void> {
    if (!authorized(ctx) || request.botId !== ctx.botId) return
    const allowed = requestMap(ctx)
    const current = allowed.get(request.id)
    if (!current) return
    const itemId = current.itemId ?? current.acceptance?.itemId
    const changed = await this.store.update(ctx.botId, async (items) => {
      const changed: StoredItem[] = []
      for (const item of items) {
        const linked = item.requestIds.includes(current.id)
        if (item.detached.includes(current.id) || (!linked && item.id !== itemId)) continue
        if (!(await visible(item, ctx, allowed, linked ? undefined : current))) continue
        if (observe(item, current)) changed.push(item)
      }
      return changed
    })
    for (const item of changed) this.checkBudget(item, ctx)
  }

  private async present(
    action: Extract<BotItemAction, { kind: 'publish' | 'focus' }>,
    ctx: BotItemContext,
  ): Promise<BotItemResult> {
    const source = await ownerTurn(ctx)
    if (!source) throw new Error('An active owner message is required.')
    return this.store.update(ctx.botId, async (items, conversations) => {
      const candidates: Candidate[] = []
      const allowed = requestMap(ctx)
      for (const ref of action.items) candidates.push(await currentItem(items, ref, ctx, allowed))
      if (stillAllowed(candidates, currentScope(ctx)).length !== candidates.length)
        throw new Error('Item unavailable')
      if (!currentOwnerTurn(ctx)) throw new Error('Foreground changed.')
      let conversation = conversations.find(({ sessionId }) => sessionId === ctx.sessionId)
      if (!conversation) {
        conversation = { sessionId: ctx.sessionId, lists: [] }
        conversations.push(conversation)
      }
      if (action.kind === 'focus') {
        if ((conversation.focus?.at ?? 0) > source.at) throw new Error('Foreground changed.')
        conversation.focus = { messageId: source.id, at: source.at, items: action.items }
        return { items: [] }
      }
      const labels = candidates.map(({ item, requests }) => {
        const locations = new Set(
          requests
            .filter((r) => !r.supersededBy)
            .map((r) =>
              [r.projectPath || r.projectName, r.targetHostName || r.targetHostId]
                .filter(Boolean)
                .join(' @ '),
            ),
        )
        return (item.title + (locations.size ? ' (' + [...locations].join(', ') + ')' : '')).slice(
          0,
          400,
        )
      })
      const repeat = conversation.lists.find(
        (list) =>
          list.messageId === source.id &&
          list.items.length === action.items.length &&
          list.items.every(
            (ref, i) =>
              ref.itemId === action.items[i]!.itemId && ref.revision === action.items[i]!.revision,
          ) &&
          list.digest === listDigest(listDisplay(list, labels)),
      )
      const orderedList = {
        id: repeat?.id ?? randomUUID(),
        revision: repeat?.revision ?? (conversation.lists.at(-1)?.revision ?? 0) + 1,
        items: action.items,
      }
      const display = listDisplay(orderedList, labels)
      if (!repeat)
        rememberList(conversation, {
          ...orderedList,
          messageId: source.id,
          digest: listDigest(display),
        })
      return { items: [], orderedList, display }
    })
  }

  private async resolve(
    action: Extract<BotItemAction, { kind: 'resolve' }>,
    ctx: BotItemContext,
  ): Promise<BotItemResult> {
    return this.store.update(ctx.botId, async (items, conversations) => {
      const conversation = conversations.find(({ sessionId }) => sessionId === ctx.sessionId)
      const list = conversation && (await shownList(conversation, ctx.readMessages, action.listId))
      const ref =
        list?.revision === action.listRevision ? list.items[action.position - 1] : undefined
      if (!ref) return { items: [], unavailable: true }
      const item = items.find((i) => i.id === ref.itemId && !i.archived)
      const candidate = item && (await visible(item, ctx, requestMap(ctx)))
      if (!candidate || !stillAllowed([candidate], currentScope(ctx)).length)
        return { items: [], unavailable: true }
      return {
        items: [],
        item: project(candidate.item, candidate.requests, Date.now(), ctx.user),
        shownRevision: ref.revision,
      }
    })
  }

  async apply(action: BotItemAction, ctx: BotItemContext): Promise<BotItemResult> {
    if (!parseBotItemAction(action)) throw new Error('Invalid Bot item action')
    if (!authorized(ctx)) {
      if (action.kind === 'list' || action.kind === 'search') return { items: [] }
      if (action.kind === 'original' || action.kind === 'resolve')
        return { items: [], unavailable: true }
      throw new Error('Item unavailable')
    }
    if (action.kind === 'list' || action.kind === 'search') {
      const { hits, ambiguous, semantic } = await find(this.store, action, ctx)
      const start = action.offset ?? 0
      const end = start + 20
      return {
        items: hits.slice(start, end).map((c) => project(c.item, c.requests, Date.now())),
        ...(end < hits.length ? { nextOffset: end } : {}),
        ambiguous: action.kind === 'search' && ambiguous,
        semantic,
      }
    }
    if (action.kind === 'publish' || action.kind === 'focus') return this.present(action, ctx)
    if (action.kind === 'resolve') return this.resolve(action, ctx)
    const allowed = requestMap(ctx)
    if (
      action.kind === 'original' ||
      action.kind === 'detail' ||
      action.kind === 'return' ||
      action.kind === 'read_brief'
    ) {
      const read = async (items: StoredItem[]): Promise<BotItemResult> => {
        const stored = items.find((i) => i.id === action.itemId)
        const candidate = stored && (await visible(stored, ctx, allowed))
        if (action.kind === 'original') {
          if (
            candidate &&
            sourceRefs(candidate).some(
              (r) => r.sessionId === action.sessionId && r.messageId === action.messageId,
            )
          ) {
            const messages = await original(ctx, action.sessionId, action.messageId)
            if (messages.length) return { items: [], messages }
          }
          return { items: [], unavailable: true }
        }
        if (!candidate) throw new Error('Item unavailable')
        const scope = currentScope(ctx)
        if (!stillAllowed([candidate], scope).length) throw new Error('Item unavailable')
        const ownerBriefs =
          ctx.user && ctx.briefs && scope?.user && scope.briefs && scope.roomItem === undefined
        if (action.kind === 'read_brief') {
          if (!ownerBriefs || candidate.item.archived) throw new Error('Item unavailable')
          acknowledge(candidate.item, action.through)
          return { items: [] }
        }
        const returning = action.kind === 'return' && ownerBriefs && !candidate.item.archived
        // Reconcile deliveries saved just before a crash before selecting the displayed revision.
        if (returning) {
          for (const request of candidate.requests) observe(candidate.item, request)
        }
        const now = Date.now()
        const item = project(candidate.item, candidate.requests, now, ctx.user)
        const changes = returning ? changeBrief(candidate.item, item, ctx, now) : undefined
        // Earlier clients did not send a separate display receipt.
        if (changes && action.kind === 'return' && !action.deferRead) {
          acknowledge(candidate.item, item.revision)
        }
        return { items: [], item, ...changes }
      }
      return action.kind === 'read_brief' || (action.kind === 'return' && ctx.briefs && ctx.user)
        ? this.store.update(ctx.botId, read)
        : read(await this.store.load(ctx.botId))
    }
    return this.store.update(ctx.botId, async (items) => {
      const item =
        action.kind === 'create'
          ? newItem(action.title, ctx.sessionId)
          : items.find((i) => i.id === action.itemId)
      if (!item) throw new Error('Item unavailable')
      const candidate = await visible(item, ctx, allowed)
      if (!candidate) throw new Error('Item unavailable')
      if (item.archived && action.kind !== 'restore')
        throw new Error('Restore the item before editing it.')
      let hold: BotItemMessage | undefined
      if (action.kind === 'hold_merge') {
        hold = await ownerTurn(ctx)
        if (
          !hold ||
          !ctx.turn ||
          !includesOwnerQuotes(hold.text, [action.text]) ||
          !includesOwnerQuotes(ctx.turn.text, [action.text])
        )
          throw new Error('Quote a complete sentence from the current owner message.')
        // A retried action may arrive after the owner released the hold. Never reinstate it.
        if (
          item.decisions.some(
            (d) =>
              d.holdMerge &&
              d.sessionId === hold!.sessionId &&
              d.messageId === hold!.id &&
              d.text === action.text.trim(),
          )
        )
          return { items: [], item: project(item, candidate.requests, Date.now(), ctx.user) }
      }
      if (action.kind !== 'create' && action.revision !== item.revision)
        throw new Error('Item changed. Refresh and retry.')
      if (
        ctx.user !== true &&
        action.kind !== 'create' &&
        action.kind !== 'link' &&
        action.kind !== 'decide' &&
        action.kind !== 'hold_merge' &&
        (action.kind !== 'rename' || !(await ownerTurn(ctx)))
      ) {
        throw new Error('Owner confirmation required')
      }
      let affectedRequestIds: string[] | undefined
      switch (action.kind) {
        case 'create':
        case 'link': {
          if (action.kind === 'create') items.push(item)
          if (action.requestId) {
            const request = allowed.get(action.requestId)
            if (!request || (!ctx.user && item.detached.includes(request.id)))
              throw new Error('Work unavailable')
            if (items.some((other) => other !== item && other.requestIds.includes(request.id)))
              throw new Error('Work is already linked to another item.')
            item.detached = item.detached.filter((id) => id !== request.id)
            observe(item, request)
          }
          break
        }
        case 'unlink': {
          const id = action.requestId
          if (!item.requestIds.includes(id)) throw new Error('Unlinked work')
          detach(candidate, new Set([id]))
          break
        }
        case 'move': {
          const target = await currentItem(
            items,
            { itemId: action.targetItemId, revision: action.targetRevision },
            ctx,
            allowed,
          )
          const ids = moveWork(candidate, target.item, action.requestId)
          const moved = await visible(target.item, ctx, allowed)
          if (!moved || !stillAllowed([moved], currentScope(ctx)).length)
            throw new Error('Source unavailable')
          return {
            items: [],
            item: project(moved.item, moved.requests, Date.now(), ctx.user),
            affectedRequestIds: ids,
          }
        }
        case 'rename':
          if (item.title !== action.title.trim()) {
            item.title = action.title.trim()
            touch(item)
          }
          break
        case 'archive':
        case 'restore':
          item.archived = action.kind === 'archive'
          touch(item)
          break
        case 'edit':
          if (action.text) item.manual[action.section] = action.text
          else delete item.manual[action.section]
          touch(item)
          break
        case 'hold_merge':
          if (!hold) throw new Error('Owner required')
          affectedRequestIds = await decide(
            candidate,
            {
              kind: 'decide',
              itemId: item.id,
              revision: item.revision,
              messageId: hold.id,
              state: 'constraint',
              text: action.text,
            },
            ctx,
            hold,
          )
          break
        case 'decide':
          affectedRequestIds = await decide(candidate, action, ctx)
          break
        case 'draft':
        case 'ignore': {
          const id = action.suggestionId
          if (!project(item, candidate.requests, Date.now()).suggestions.some((s) => s.id === id)) {
            throw new Error('Suggestion unavailable')
          }
          item.drafts = item.drafts.filter((d) => d.id !== id)
          if (action.kind === 'ignore') item.ignored.push(id)
          else item.drafts.push({ id, draft: action.draft })
          touch(item)
          break
        }
      }
      const result = await visible(item, ctx, allowed)
      if (!result || !stillAllowed([result], currentScope(ctx)).length)
        throw new Error('Source unavailable')
      if (
        (action.kind === 'rename' || action.kind === 'hold_merge') &&
        !ctx.user &&
        !currentOwnerTurn(ctx)
      )
        throw new Error('Foreground changed.')
      return {
        items: [],
        item: project(item, result.requests, Date.now(), ctx.user),
        affectedRequestIds,
      }
    })
  }

  async checkpoint(itemId: string, ctx: BotItemContext): Promise<boolean> {
    if (!authorized(ctx)) return false
    const allowed = requestMap(ctx)
    const item = (await this.store.load(ctx.botId)).find((i) => i.id === itemId)
    if (!item?.events.length || !(await visible(item, ctx, allowed))) return false
    return this.compact(item, ctx)
  }

  private checkBudget(item: StoredItem, ctx: BotItemContext, text = ''): void {
    const { windowTokens, remainingTokens } = ctx
    if (!windowTokens || remainingTokens === undefined || !item.events.length) return
    const tools = ctx.toolTokens ?? estimatedTokens(text)
    const replay = ctx.replayTokens ?? estimatedTokens(JSON.stringify(item.events))
    if (tools + replay > Math.min(windowTokens, remainingTokens)) {
      void this.compact(item, ctx).catch(() => {})
    }
  }

  private async compact(item: StoredItem, ctx: BotItemContext): Promise<boolean> {
    await setImmediate()
    const events = new Map<string, ItemEvent>()
    for (const event of history(item)) {
      events.set(JSON.stringify([event.requestId, event.source]), event)
    }
    return this.store.update(ctx.botId, async (items) => {
      const latest = items.find((i) => i.id === item.id)
      if (!latest || latest.revision !== item.revision || !latest.events.length) return false
      if (!authorized(ctx) || !(await visible(latest, ctx, requestMap(ctx)))) return false
      latest.checkpoint = {
        from: item.checkpoint?.from ?? item.events[0]!.revision,
        through: item.revision,
        events: [...events.values()].sort((a, b) => a.revision - b.revision),
      }
      latest.events = []
      return true
    })
  }

  async context(ctx: BotItemContext): Promise<string> {
    if (!authorized(ctx)) return ''
    const maxBytes = ctx.shares
      ? Math.max(4096, 4 * (ctx.shares.handoff + ctx.shares.items + ctx.shares.decisions))
      : 4096
    const limit = Math.min(
      ctx.contextTokens ?? Infinity,
      ctx.remainingTokens ?? ctx.windowTokens ?? Infinity,
    )
    if (limit <= 0) return ''
    const turn = ctx.turn?.sessionId === ctx.sessionId ? ctx.turn : undefined
    let candidates: Candidate[]
    let shown: StoredList | undefined
    let focused: BotItemRef[] = []
    try {
      const action = { kind: 'list' } as const
      candidates = await candidatesFor(this.store, action, ctx)
      const { conversations } = await this.store.loadState(ctx.botId)
      const conversation = conversations.find(({ sessionId }) => sessionId === ctx.sessionId)
      if (conversation) {
        shown = await shownList(conversation, ctx.readMessages)
        if (
          conversation.focus &&
          (await original(ctx, ctx.sessionId, conversation.focus.messageId)).length
        )
          focused = conversation.focus.items
      }
      const scope = currentScope(ctx)
      if (!scope) return ''
      candidates = await candidatesFor(this.store, action, scope, candidates)
      const current = currentScope(ctx)
      if (!current) return ''
      candidates = stillAllowed(candidates, current)
    } catch {
      const warning = 'Private item storage unavailable. Check authorized work history.'
      if (estimatedTokens(warning) > limit) return ''
      const current = [...requestMap(ctx).values()]
        .filter(
          (r) =>
            !r.supersededBy &&
            !r.acceptance?.messageId &&
            (ctx.roomItem === undefined || r.source.sessionId === ctx.sessionId),
        )
        .sort((a, b) => b.updatedAt - a.updatedAt)[0]
      if (!current) return warning
      const text =
        warning +
        ' ' +
        JSON.stringify({ request: current.id, session: current.sessionId, status: current.status })
      return estimatedTokens(text) <= limit && Buffer.byteLength(text) <= maxBytes ? text : warning
    }
    const now = Date.now()
    const byId = new Map(candidates.map((candidate) => [candidate.item.id, candidate]))
    const queries = turnQueries(turn?.text ?? ctx.query ?? '')
    const matches = new Map<string, RecallMatch>()
    const add = (candidate: Candidate | undefined, via: RecallMatch['via'], requestId?: string) => {
      if (!candidate) return
      const id = candidate.item.id
      let match = matches.get(id)
      if (!match) {
        if (matches.size >= 6) return
        match = { candidate, via, requestIds: new Set() }
        matches.set(id, match)
      }
      if (requestId) match.requestIds.add(requestId)
    }
    if (ctx.roomItem) add(byId.get(ctx.roomItem), 'focus')
    const references = [...(turn?.references?.slice(0, 12) ?? []), ...queries]
    const input = turn?.text.toLowerCase()
    if (input) {
      // An explicit locator is authoritative even in the middle of a long pasted message.
      const refs = [...input.matchAll(/[a-z0-9_-]{8,}/g)].map((m) => m[0])
      const identifiers = new Set(refs)
      for (const candidate of candidates) {
        if (identifiers.has(candidate.item.id.toLowerCase())) add(candidate, 'reference')
        for (const request of candidate.requests)
          if (
            [request.id, request.taskId, request.sessionId, request.acceptance?.messageId].some(
              (id) => id && identifiers.has(id.toLowerCase()),
            )
          )
            add(candidate, 'reference', request.id)
      }
    }
    for (const ref of references) {
      for (const candidate of candidates) {
        const found = reference(candidate, ref.trim().toLowerCase())
        if (found) add(candidate, 'reference', found.requestId)
      }
    }
    for (const { itemId } of focused) add(byId.get(itemId), 'focus')
    const searches = queries
      .filter((query) => query && query !== '*')
      .map((query) => rank(candidates, query, ctx.sessionId, now))
    for (const { hits } of searches) add(hits[0], 'search')
    const blockers = candidates.filter(
      ({ item, requests }) =>
        requests.some(blocked) ||
        item.decisions.some(
          (decision) => decision.state === 'pending' && (decision.expiresAt ?? Infinity) > now,
        ),
    )
    for (const candidate of blockers.sort((a, b) => b.item.updatedAt - a.item.updatedAt))
      add(candidate, 'blocker')
    for (const { hits, ambiguous } of searches) if (ambiguous) add(hits[1], 'search')
    if (!turn && !queries.some(Boolean))
      for (const candidate of rank(candidates, '', ctx.sessionId, now).hits.slice(0, 3))
        add(candidate, 'recent')
    const text = recall(
      [...matches.values()],
      now,
      maxBytes,
      turn,
      shown,
      new Set(byId.keys()),
      limit,
      ctx.shares,
      ctx.delivery,
    )
    for (const { candidate } of matches.values()) this.checkBudget(candidate.item, ctx, text)
    return text
  }
}
