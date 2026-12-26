import { randomUUID } from 'node:crypto'
import { setImmediate } from 'node:timers/promises'
import {
  parseBotItemAction,
  type BotItemAction,
  type BotItemDecision,
  type BotItemMessage,
  type BotItemResult,
} from '@shared/bot-items'
import type { BotRequest } from '@shared/bots'
import {
  activeDuring,
  effective,
  history,
  project,
  rank,
  recall,
  sourceRefs,
  stage,
  taskKey,
  type Candidate,
} from './items-recall'
import { createItemSearch, documentsFor, type ItemSearch } from './item-semantic'
import { ItemStore, type ItemEvent, type StoredItem } from './items-store'

export interface BotItemContext {
  botId: string
  sessionId: string
  sessionIds: readonly string[]
  owner: boolean
  user?: boolean
  requests: readonly BotRequest[]
  query?: string
  briefs?: boolean
  briefMinutes?: number
  semanticSearch?: boolean
  readMessages?: (sessionId: string, messageId: string) => Promise<readonly BotItemMessage[]>
  localSearch?: ItemSearch
  refreshSearch?: () => BotItemContext | undefined
  windowTokens?: number
  remainingTokens?: number
  toolTokens?: number
  replayTokens?: number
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
    .slice(Math.max(0, index - 2), index + 3)
    .filter((m) => m.sessionId === sessionId && (m.role === 'user' || m.role === 'assistant'))
    .map(({ id, role, text, at }) => ({ sessionId, id, role, text, at }))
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
  const candidate = { item, requests }
  for (const ref of sourceRefs(candidate)) {
    if (!(await original(ctx, ref.sessionId, ref.messageId)).length) return null
  }
  return candidate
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

async function decide(
  { item, requests }: Candidate,
  action: Extract<BotItemAction, { kind: 'decide' }>,
  ctx: BotItemContext,
): Promise<string[]> {
  const { state, requestId, messageId, replaces, expiresAt } = action
  const sessionId = action.sessionId ?? ctx.sessionId
  if (
    ctx.user !== true &&
    (replaces || (state !== 'pending' && state !== 'proposal') || sessionId !== ctx.sessionId)
  ) {
    throw new Error('Owner confirmation required')
  }
  if (messageId && !(await original(ctx, sessionId, messageId)).length)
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

function changeBrief({ item, requests }: Candidate, ctx: BotItemContext): string | undefined {
  if (!ctx.briefs || !ctx.user || item.readRevision >= item.revision) return
  const now = Date.now()
  if (
    ctx.briefMinutes &&
    item.lastBriefAt !== undefined &&
    now >= item.lastBriefAt &&
    now - item.lastBriefAt < ctx.briefMinutes * 60_000
  )
    return
  const changes = history(item)
    .filter((e) => e.revision > item.readRevision)
    .map((e) => e.requestId + ' ' + e.status)
  for (const decision of item.decisions) {
    if (
      decision.revision > item.readRevision &&
      (effective(decision, Date.now()) ||
        decision.state === 'revoked' ||
        decision.state === 'pending')
    )
      changes.push(decision.state + ' ' + decision.text)
  }
  if (!changes.length) return
  const brief = project(item, requests, Date.now())
  const text = [
    brief.automatic.latest,
    ...changes.slice(-8),
    brief.automatic.questions,
    brief.manual.next || brief.automatic.next,
  ]
    .filter(Boolean)
    .join('\n')
    .slice(0, 2000)
  if (
    Buffer.byteLength(text) >
    Math.min(ctx.remainingTokens ?? Infinity, ctx.windowTokens ?? Infinity)
  )
    return
  item.readRevision = item.revision
  item.lastBriefAt = now
  return text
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
    authorized(current)
  )
    return current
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

  async pinnedIds(botId: string): Promise<string[]> {
    return [...new Set((await this.store.load(botId)).flatMap(pinned))]
  }

  async forget(
    botId: string,
    source: { requestId: string } | { sessionId: string },
  ): Promise<void> {
    await this.store.update(botId, async (items) => {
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

  async apply(action: BotItemAction, ctx: BotItemContext): Promise<BotItemResult> {
    if (!parseBotItemAction(action)) throw new Error('Invalid Bot item action')
    if (!authorized(ctx)) {
      if (action.kind === 'list' || action.kind === 'search') return { items: [] }
      if (action.kind === 'original') return { items: [], unavailable: true }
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
    const allowed = requestMap(ctx)
    if (action.kind === 'original' || action.kind === 'detail' || action.kind === 'return') {
      const read = async (items: StoredItem[]): Promise<BotItemResult> => {
        const item = items.find((i) => i.id === action.itemId)
        const candidate = item && (await visible(item, ctx, allowed))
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
        const brief = action.kind === 'return' ? changeBrief(candidate, ctx) : undefined
        return { items: [], item: project(candidate.item, candidate.requests, Date.now()), brief }
      }
      return action.kind === 'return' && ctx.briefs && ctx.user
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
      if (action.kind !== 'create' && action.revision !== item.revision)
        throw new Error('Item changed. Refresh and retry.')
      if (
        ctx.user !== true &&
        action.kind !== 'create' &&
        action.kind !== 'link' &&
        action.kind !== 'decide'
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
            item.detached = item.detached.filter((id) => id !== request.id)
            observe(item, request)
          }
          break
        }
        case 'unlink': {
          const id = action.requestId
          if (!item.requestIds.includes(id)) throw new Error('Unlinked work')
          item.requestIds = item.requestIds.filter((ref) => ref !== id)
          item.detached.push(id)
          item.events = item.events.filter((e) => e.requestId !== id)
          if (item.checkpoint)
            item.checkpoint.events = item.checkpoint.events.filter((e) => e.requestId !== id)
          item.decisions = item.decisions.filter((d) => d.requestId !== id)
          for (const d of item.decisions)
            d.affectedRequestIds = d.affectedRequestIds.filter((r) => r !== id)
          touch(item)
          break
        }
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
      if (!result) throw new Error('Source unavailable')
      return { items: [], item: project(item, result.requests, Date.now()), affectedRequestIds }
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
    // Bytes upper-bound token counts for byte-level tokenizers when the host lacks usage data.
    const tools = ctx.toolTokens ?? Buffer.byteLength(text)
    const replay = ctx.replayTokens ?? Buffer.byteLength(JSON.stringify(item.events))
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
    const query = ctx.query?.trim().slice(0, 500)
    const limit = Math.min(4096, ctx.windowTokens ?? Infinity, ctx.remainingTokens ?? Infinity)
    let selection: Awaited<ReturnType<typeof find>>
    try {
      selection = await find(this.store, query ? { kind: 'search', query } : { kind: 'list' }, ctx)
    } catch {
      const warning = 'Private item storage unavailable. Check authorized work history.'
      if (Buffer.byteLength(warning) > limit) return ''
      const current = [...requestMap(ctx).values()]
        .filter((r) => !r.supersededBy && !r.acceptance?.messageId)
        .sort((a, b) => b.updatedAt - a.updatedAt)[0]
      if (!current) return warning
      const text =
        warning +
        ' ' +
        JSON.stringify({ request: current.id, session: current.sessionId, status: current.status })
      return Buffer.byteLength(text) <= limit ? text : warning
    }
    const { hits, ambiguous, requestId } = selection
    const best = hits[0]
    if (!best) return ''
    const text = recall(best, Date.now(), limit, ambiguous ? hits : [], requestId)
    this.checkBudget(best.item, ctx, text)
    return text
  }
}
