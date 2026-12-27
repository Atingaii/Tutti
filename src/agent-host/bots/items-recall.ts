import { createHash } from 'node:crypto'
import { estimatedTokens } from './context-budget'
import type {
  BotItem,
  BotItemDecision,
  BotItemMessage,
  BotItemSuggestion,
  BotItemTurn,
} from '@shared/bot-items'
import { botReviewProgress, type BotProof } from '@shared/bot-review'
import { BOT_TERMINAL_STATUSES, botTaskIdOf, type BotRequest } from '@shared/bots'
import type { ItemEvent, StoredItem, StoredList } from './items-store'
import { passed } from './review'

export function effective(decision: BotItemDecision, now: number): boolean {
  return (
    (decision.state === 'confirmed' || decision.state === 'constraint') &&
    (decision.expiresAt === undefined || decision.expiresAt > now)
  )
}

export function stage(request: BotRequest): string {
  const review = request.acceptance
  if (!review) return request.status
  const { passed, required } = botReviewProgress(review)
  return [request.status, review.state, passed + '/' + required].join(' ')
}

export function history(item: StoredItem): ItemEvent[] {
  return [...(item.checkpoint?.events ?? []), ...item.events]
}

export function taskKey(request: BotRequest): string {
  return JSON.stringify([request.source.sessionId, botTaskIdOf(request)])
}

function currentAttempts(requests: BotRequest[]): Map<string, string> {
  const latest = new Map(requests.filter((r) => !r.supersededBy).map((r) => [taskKey(r), r.id]))
  return new Map(requests.map((r) => [r.id, latest.get(taskKey(r)) ?? r.id]))
}

function suggestions(item: StoredItem, requests: BotRequest[]): BotItemSuggestion[] {
  const groups = new Map<string, BotRequest[]>()
  for (const request of requests) {
    const review = request.acceptance
    if (request.status !== 'delivered' || !review || !passed(review) || request.reviewOf) continue
    const key = JSON.stringify([
      request.targetHostId,
      request.projectPath,
      request.scope,
      request.level,
      request.permissionMode,
      request.agentId,
      request.worktree,
      review.constraints,
      review.itemConstraints,
      review.criteria.map((c) => [c.text.trim().toLowerCase(), c.required, c.evidence]),
    ])
    const id = createHash('sha256').update(key).digest('hex')
    if (item.ignored.includes(id)) continue
    const group = groups.get(id) ?? []
    if (!group.some((r) => botTaskIdOf(r) === botTaskIdOf(request))) group.push(request)
    groups.set(id, group)
  }
  const result: BotItemSuggestion[] = []
  for (const [id, group] of groups) {
    if (group.length < 2) continue
    const first = group[0]!
    const review = first.acceptance!
    const draft = item.drafts.find((d) => d.id === id)?.draft ?? {
      kind: review.criteria.length > 1 ? 'workflow' : 'skill',
      trigger: first.title.slice(0, 200),
      parameters: JSON.stringify({ project: first.projectPath, host: first.targetHostId }).slice(
        0,
        2000,
      ),
      steps: review.criteria
        .map((c) => c.evidence)
        .join('\n')
        .slice(0, 2000),
      permissions: JSON.stringify({
        scope: first.scope,
        level: first.level,
        conditions: review.constraints,
        itemConditions: review.itemConstraints,
      }).slice(0, 2000),
      criteria: review.criteria
        .map((c) => c.text)
        .join('\n')
        .slice(0, 2000),
    }
    result.push({ id, draft, requestIds: group.map((r) => r.id) })
  }
  return result
}

export function sourceRefs({ item, requests }: Candidate): BotItem['sources'] {
  const sources: BotItem['sources'] = []
  for (const decision of item.decisions) {
    if (decision.messageId)
      sources.push({
        sessionId: decision.sessionId,
        messageId: decision.messageId,
        decisionId: decision.id,
      })
  }
  const seen = new Set<string>()
  function add(requestId: string, sessionId: string, messageId: string) {
    const key = JSON.stringify([requestId, sessionId, messageId])
    if (seen.has(key)) return
    seen.add(key)
    sources.push({ sessionId, messageId, requestId })
  }
  for (const r of requests) {
    if (r.acceptance?.messageId) add(r.id, r.source.sessionId!, r.acceptance.messageId)
  }
  for (const { requestId, source } of history(item)) {
    if (source) add(requestId, source.sessionId, source.messageId)
  }
  return sources
}

export function project(item: StoredItem, requests: BotRequest[], now: number): BotItem {
  const active = item.decisions.filter((d) => effective(d, now))
  const current = requests.filter((r) => !r.supersededBy).sort((a, b) => b.updatedAt - a.updatedAt)
  const work = current.filter((r) => !BOT_TERMINAL_STATUSES.has(r.status))
  const pending = current.filter(
    (r) => r.status === 'delivered' && r.acceptance && r.acceptance.state !== 'passed',
  )
  const latest = current[0]
  const questions = item.decisions.filter(
    (d) => d.state === 'pending' && (d.expiresAt ?? Infinity) > now,
  )
  const attempts = currentAttempts(requests)
  const describe = (d: BotItemDecision) =>
    d.requestId ? '[' + attempts.get(d.requestId) + '] ' + d.text : d.text
  const progress = history(item)
  return {
    id: item.id,
    title: item.title,
    revision: item.revision,
    createdAt: item.createdAt,
    updatedAt: item.updatedAt,
    archived: item.archived,
    sessionIds: item.sessionIds,
    requestIds: item.requestIds,
    sources: sourceRefs({ item, requests }),
    decisions: item.decisions,
    manual: item.manual,
    automatic: {
      latest: latest
        ? [
            latest.title,
            stage(latest),
            latest.targetHostId ?? 'local',
            latest.acceptance?.proof?.version,
          ]
            .filter(Boolean)
            .join(' | ')
        : '',
      advice: pending.length
        ? 'Check missing evidence in the original work session.'
        : work.length
          ? 'Check existing sessions before starting more work.'
          : '',
      agreements: [
        ...active.filter((d) => d.state === 'constraint').map(describe),
        ...current.flatMap(
          (r) => r.acceptance?.constraints.map((text) => '[' + r.id + '] ' + text) ?? [],
        ),
      ].join('\n'),
      decisions: active
        .filter((d) => d.state === 'confirmed')
        .map(describe)
        .join('\n'),
      progress: progress
        .slice(-20)
        .map((e) => [e.requestId, 'r' + e.round, e.status].join(' '))
        .join('\n'),
      questions: [
        ...questions.map(describe),
        ...work
          .filter((r) => r.status === 'waiting_user' || r.status === 'approval_timeout')
          .map((r) => r.waitingTitle || r.title),
      ].join('\n'),
      next: [...work, ...pending].map((r) => r.title + ' | ' + stage(r)).join('\n'),
    },
    suggestions: suggestions(item, current),
  }
}

export interface Candidate {
  item: StoredItem
  requests: BotRequest[]
  originals?: BotItemMessage[]
}

export function activeDuring({ item, requests }: Candidate, since = 0, until = Infinity): boolean {
  const includes = (at: number) => since <= at && at <= until
  return (
    includes(item.updatedAt) ||
    includes(item.createdAt) ||
    requests.some((r) => includes(r.createdAt) || includes(r.updatedAt)) ||
    item.decisions.some((decision) => includes(decision.at)) ||
    history(item).some((event) => includes(event.at))
  )
}

function searchText({ item, requests, originals }: Candidate, now: number): string {
  return [
    item.title,
    ...Object.values(item.manual),
    ...item.decisions.filter((d) => effective(d, now)).map((d) => d.text),
    ...(originals?.slice(-8).map((message) => message.text.slice(0, 500)) ?? []),
    ...requests.flatMap((r) => [
      r.title,
      r.projectName,
      r.projectPath,
      r.targetHostId,
      r.targetHostName,
      r.acceptance?.proof?.version,
      ...(r.acceptance?.proof?.evidence.map((entry) => entry.label) ?? []),
      ...(r.acceptance?.constraints ?? []),
      ...(r.acceptance?.criteria.map((c) => c.text) ?? []),
    ]),
  ]
    .filter(Boolean)
    .join('\n')
    .toLowerCase()
}

export function forEachToken(text: string, add: (term: string, offset: number) => void): void {
  for (const match of text.matchAll(/\p{Script=Han}+|[\p{L}\p{N}_-]+/gu)) {
    const word = match[0]
    if (/^\p{Script=Han}/u.test(word) && word.length > 1) {
      for (let i = 1; i < word.length; i++) add(word.slice(i - 1, i + 1), match.index + i - 1)
    } else add(word, match.index)
  }
}

function tokens(text: string): Set<string> {
  const result = new Set<string>()
  forEachToken(text, (term) => result.add(term))
  return result
}

function proofRefs(proof?: BotProof): string[] {
  return proof
    ? [proof.requestId, proof.sessionId, ...proof.evidence.flatMap((e) => [e.id, e.entryId])]
    : []
}

export function reference(candidate: Candidate, needle: string) {
  const { item, requests } = candidate
  const referenced = (ref?: string | null) =>
    ref && (ref.toLowerCase() === needle || (ref.length >= 8 && needle.includes(ref.toLowerCase())))
  const request = requests.find((r) =>
    [
      r.id,
      r.taskId,
      r.sessionId,
      r.acceptance?.messageId,
      ...proofRefs(r.acceptance?.proof),
      ...proofRefs(r.acceptance?.verification?.proof),
      ...proofRefs(r.acceptance?.reviewerProof),
    ].some(referenced),
  )
  if (request) return { requestId: request.id }
  if (
    referenced(item.id) ||
    item.sessionIds.some(referenced) ||
    item.decisions.some((d) => referenced(d.id)) ||
    sourceRefs(candidate).some((ref) => referenced(ref.messageId))
  )
    return { requestId: undefined }
}

export function rank(
  candidates: Candidate[],
  query: string,
  sessionId: string,
  now: number,
  semantic?: ReadonlyMap<string, number>,
) {
  const needle = query.trim().toLowerCase()
  const all = !needle || needle === '*'
  const terms = [...tokens(needle)]
  const yesterday = /\byesterday\b|昨天/u.test(needle)
  const day = new Date(now)
  day.setHours(0, 0, 0, 0)
  if (yesterday) day.setDate(day.getDate() - 1)
  const since = day.getTime()
  const until = day.setDate(day.getDate() + 1) - 1
  const dated = yesterday || /\btoday\b|今天/u.test(needle)
  const matches = candidates
    .map((candidate) => {
      const { item } = candidate
      const explicit = !all && reference(candidate, needle)
      const body = all || explicit ? '' : searchText(candidate, now)
      const words = tokens(body)
      const keywords = terms.filter((term) => words.has(term)).length
      const date = dated && activeDuring(candidate, since, until)
      const exact = !all && body.includes(needle)
      const matches = explicit || exact || date || keywords > 0 || all
      const relevance = explicit ? Infinity : (exact ? terms.length + 1 : keywords) + Number(date)
      const score = matches ? relevance : (semantic?.get(item.id) ?? -1)
      return {
        candidate,
        score,
        current: item.sessionIds.includes(sessionId),
      }
    })
    .filter((m) => m.score >= 0)
    .sort(
      (a, b) =>
        b.score - a.score ||
        Number(b.current) - Number(a.current) ||
        b.candidate.item.updatedAt - a.candidate.item.updatedAt,
    )
  return {
    hits: matches.map((m) => m.candidate),
    ambiguous: matches.length > 1 && matches[0]!.score === matches[1]!.score,
  }
}

export function turnQueries(text: string): string[] {
  const clauses = text
    .split(/[\n。！？!?；;]+|[，,]\s*|\.\s+/u)
    .map((clause) => clause.trim())
    .filter(Boolean)
    .flatMap((clause) =>
      clause.length <= 500 ? [clause] : [clause.slice(0, 500), clause.slice(-500)],
    )
  const distinct = [...new Set(clauses)]
  return distinct.length <= 6 ? distinct : [...distinct.slice(0, 3), ...distinct.slice(-3)]
}

export interface RecallMatch {
  candidate: Candidate
  via: 'reference' | 'focus' | 'search' | 'blocker' | 'recent'
  requestIds: Set<string>
}

export function blocked(request: BotRequest): boolean {
  return (
    !request.supersededBy &&
    (!!request.approvalWait ||
      !!request.acceptance?.conflict ||
      request.acceptance?.state === 'blocked' ||
      request.status === 'waiting_user' ||
      (request.status === 'approval_timeout' && !!request.escalatedEntryId) ||
      request.status === 'failed' ||
      !!request.cutAt)
  )
}

export function recall(
  matches: RecallMatch[],
  now: number,
  limit: number,
  turn?: BotItemTurn,
  shown?: StoredList,
  visibleItems?: ReadonlySet<string>,
  tokenLimit = Infinity,
  shares?: import('./context-budget').RebuildShares,
  delivery?: import('./context-delivery').ContextDelivery,
): string {
  const header =
    'These records contain private item references. Read details and original sources before acting. Search matches are clues. Use the current owner message to distinguish each goal and its limits. '
  const records: string[] = []
  let remaining = limit - Buffer.byteLength(header) - 2
  let tokenRoom = tokenLimit - estimatedTokens(header) - 2
  const add = (value: unknown, cap = Infinity) => {
    const record = JSON.stringify(value).replaceAll('<', '\\u003c').replaceAll('>', '\\u003e')
    const bytes = Buffer.byteLength(record) + Number(records.length > 0)
    const tokens = estimatedTokens(record) + Number(records.length > 0)
    if (bytes > remaining || tokens > tokenRoom || tokens > cap) return false
    remaining -= bytes
    tokenRoom -= tokens
    records.push(record)
    return true
  }
  if (turn) add({ ownerMessage: { sessionId: turn.sessionId, messageId: turn.messageId } })
  if (shown) add({ listId: shown.id, listRevision: shown.revision })
  const details: { id: string; info: unknown[]; explicit: boolean }[] = []
  const blockers: unknown[] = []
  const handoffs: unknown[] = []
  const rules: unknown[] = []
  const extra: unknown[] = []
  for (const {
    candidate: { item, requests },
    via,
    requestIds,
  } of matches) {
    const attempts = currentAttempts(requests)
    const targets = new Set([...requestIds].map((id) => attempts.get(id)))
    const current = requests
      .filter((r) => !r.supersededBy)
      .sort(
        (a, b) =>
          Number(targets.has(b.id)) - Number(targets.has(a.id)) ||
          Number(blocked(b)) - Number(blocked(a)) ||
          Number(BOT_TERMINAL_STATUSES.has(a.status)) -
            Number(BOT_TERMINAL_STATUSES.has(b.status)) ||
          b.updatedAt - a.updatedAt,
      )
    const locator = (r: BotRequest) => ({
      request: r.id,
      session: r.sessionId,
      status: stage(r),
      revision: r.acceptance?.revision,
      control: r.taskControl,
      result: r.delivery?.results?.[0]?.revision,
    })
    const main = current[0]
    const minimum = { itemId: item.id, revision: item.revision, via, readDetails: true }
    if (
      !add({ ...minimum, goal: item.title, work: main && locator(main) }) &&
      !add({ ...minimum, work: main && locator(main) }) &&
      !add(minimum)
    )
      continue
    const decisions = item.decisions
      .toReversed()
      .filter((d) => !targets.size || !d.requestId || targets.has(attempts.get(d.requestId)))
    const scope = (d: BotItemDecision) => d.requestId && attempts.get(d.requestId)
    const info: unknown[] = []
    const detail = (value: object) => ({ itemId: item.id, ...value })
    for (const d of decisions
      .filter((d) => d.state === 'pending' && (d.expiresAt ?? Infinity) > now)
      .slice(0, 2)) {
      if (Buffer.byteLength(d.text) <= 240)
        blockers.push(detail({ question: d.text, decisionId: d.id, requestId: scope(d) }))
      else blockers.push(detail({ questionId: d.id, requestId: scope(d), readDetails: true }))
    }
    for (const r of current.filter(blocked).slice(0, 2))
      blockers.push(detail({ ...locator(r), question: r.waitingTitle || undefined, blocker: true }))
    const ledger = rules
    for (const d of decisions) {
      if (effective(d, now))
        ledger.push(detail({ [d.state]: d.text, requestId: scope(d), replaces: d.replaces }))
      else if (d.state === 'revoked')
        ledger.push(detail({ revoked: d.replaces, correction: d.text, requestId: scope(d) }))
    }
    if (shares) {
      const latest = current[0]
      handoffs.push(
        detail({
          revision: item.revision,
          goal: item.title,
          lastResult: latest && {
            request: latest.id,
            status: stage(latest),
            version: latest.acceptance?.proof?.version,
          },
          unfinished: current
            .filter(
              (r) =>
                !BOT_TERMINAL_STATUSES.has(r.status) ||
                (r.status === 'delivered' && r.acceptance && !passed(r.acceptance)),
            )
            .slice(0, 4)
            .map((r) => r.id),
          pending: decisions
            .filter((d) => d.state === 'pending' && (d.expiresAt ?? Infinity) > now)
            .map((d) => d.id)
            .slice(0, 4),
          readDetails: true,
        }),
      )
    }
    const relevant = targets.size ? current.filter((r) => targets.has(r.id) || blocked(r)) : current
    for (const r of relevant.slice(0, 4)) {
      const review = r.acceptance
      if (review?.constraints.length)
        rules.push(detail({ request: r.id, conditions: review.constraints }))
      info.push(
        detail({
          ...locator(r),
          host: r.targetHostId ?? 'local',
          version: review?.proof?.version,
          task: r.title,
          project: r.projectPath,
          source: review?.messageId
            ? { sessionId: r.source.sessionId, messageId: review.messageId }
            : undefined,
        }),
      )
    }
    for (const key of ['questions', 'next', 'latest'] as const) {
      if (item.manual[key]) info.push(detail({ [key]: item.manual[key] }))
    }
    for (const r of relevant.slice(0, 4)) {
      const review = r.acceptance
      if (!review) continue
      const verification = review.verification?.proof
      const reviewer = review.reviewerProof
      const evidence = (proof?: BotProof) => proof?.evidence.map((e) => [e.id, e.entryId])
      const index = {
        request: r.id,
        evidence: evidence(review.proof),
        verifiedOn: verification?.hostId,
        verifierSession: verification?.sessionId,
        verification: evidence(verification),
        independent: reviewer?.requestId,
        reviewerSession: reviewer?.sessionId,
        review: evidence(reviewer),
      }
      const results = review.criteria.map((c) => [c.id, c.text, c.outcome, c.evidenceRefs])
      info.push(detail({ ...index, readEvidence: true }), detail({ request: r.id, results }))
    }
    if (item.checkpoint)
      info.push(detail({ checkpoint: item.checkpoint.through, changes: item.events.length }))
    details.push({ id: item.id, info, explicit: via === 'reference' })
  }
  if (shares) {
    // Reserve space for live decisions before filling spare room with summaries or evidence.
    const allocate = (rows: unknown[], tokens: number) => {
      for (const value of rows) {
        const before = tokenRoom
        if (!add(value, tokens)) extra.push(value)
        tokens -= before - tokenRoom
      }
    }
    const ruleShare = Math.floor(shares.decisions * 0.7)
    allocate(rules, ruleShare)
    allocate(blockers, shares.decisions - ruleShare)
    allocate(handoffs, shares.handoff)
    for (const row of extra) add(row)
  } else {
    for (const blocker of blockers) add(blocker)
    for (const rule of rules) add(rule)
  }
  if (shown)
    add({
      listId: shown.id,
      positions: shown.items.map((ref) => (visibleItems?.has(ref.itemId) ? ref : null)),
    })
  const rounds = Math.max(...details.map(({ info }) => info.length), 0)
  for (let i = 0; i < rounds; i++)
    for (const { id, info, explicit } of details) {
      if (i >= info.length) continue
      const row = info[i]
      const slot = 'brief:' + id + ':' + i
      const fingerprint = JSON.stringify(row)
      if (
        !explicit &&
        delivery?.seen(slot, fingerprint) &&
        !(row && typeof row === 'object' && 'questions' in row)
      )
        continue
      if (add(row)) delivery?.note(slot, fingerprint)
    }
  return records.length ? header + '[' + records.join(',') + ']' : ''
}
