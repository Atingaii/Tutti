import { randomUUID } from 'node:crypto'
import type { BotRequest } from '@shared/bots'
import type { FromSession } from '@shared/thread'
import { estimatedTokens } from './context-budget'
import type { BotWorkWait } from './storage'

export interface BotReport {
  text: string
  from: FromSession
  requestIds?: readonly string[]
  /** The owner entry shared by this batch, scoped to the receiving chat. */
  opening?: string
}

export interface BotReportReceipt {
  delivered: boolean
  reviewed: boolean
  requestIds?: readonly string[]
}

export const REPORT_BATCH_SIZE = 6

// Bound the encoded value too. Whitespace, escaped controls and large logs can be
// arbitrarily cheap in an estimate of the original plain text.
export function reportExcerpt(text: string, budget: number, edge = Math.floor(budget / 2)): string {
  const fits = (s: string, limit: number) =>
    s.length <= 4 * limit && estimatedTokens(JSON.stringify(s), limit + 1) <= limit
  if (fits(text, budget)) return text
  function excerpt(end: boolean): string {
    const sample = Array.from(end ? text.slice(-4 * edge) : text.slice(0, 4 * edge))
    const take = (n: number) =>
      sample.slice(end ? sample.length - n : 0, end ? undefined : n).join('')
    let low = 0
    let high = sample.length
    while (low < high) {
      const mid = Math.ceil((low + high) / 2)
      if (fits(take(mid), edge)) low = mid
      else high = mid - 1
    }
    return take(low)
  }
  return excerpt(false) + ' [...] ' + excerpt(true)
}

export function reportSnapshot(r: BotRequest, count: number): string {
  const a = r.acceptance
  const batch = r.delivery?.results?.[0]
  const rules = [...(a?.constraints ?? []), ...(r.itemConstraints ?? [])]
  const budget = Math.floor(4000 / count)
  const reply = r.status === 'cancelled' ? null : r.summary
  const result = batch?.requestId === r.id && batch.sessionId === r.sessionId ? batch : undefined
  // Share the reply allowance across a coalesced wake. Keep the original on
  // the request for read_bot_work, including after a later turn in that worker.
  return JSON.stringify({
    requestId: r.id,
    initiator: r.source.kind,
    sessionId: r.sessionId,
    hostId: r.targetHostId,
    itemId: r.itemId,
    attempt: r.attempt ?? 1,
    status: r.status,
    goal: reportExcerpt(r.prompt, 220),
    constraints: rules
      .slice(0, 8)
      .map((s) => reportExcerpt(s, Math.max(30, Math.floor(240 / rules.length)))),
    omittedConstraints: Math.max(0, rules.length - 8),
    review: a && {
      revision: a.revision,
      version: a.proof?.version,
      state: a.state,
      criteria: a.criteria.map(({ id, required, text, outcome }) => ({
        id,
        required,
        text: reportExcerpt(text, Math.min(140, Math.floor(640 / a.criteria.length))),
        outcome,
      })),
    },
    result: result && {
      revision: result.revision,
      materials: result.materials.map((m) => ({
        role: m.role,
        state: m.state,
        ref: m.kind === 'file' ? reportExcerpt(m.path, 96) : { artifact: m.id, version: m.version },
      })),
    },
    reply: reply ? reportExcerpt(reply, budget, Math.min(800, Math.floor(budget / 2))) : null,
  })
}

function priority(r: BotRequest): number {
  if (r.status === 'failed' || r.cutAt !== undefined || r.acceptance?.state === 'blocked') return 0
  if (r.acceptance || r.delivery) return 1
  return 2
}

export function compareReportPriority(a: BotRequest, b: BotRequest): number {
  return priority(a) - priority(b) || (a.endedAt ?? a.updatedAt) - (b.endedAt ?? b.updatedAt)
}

export function newReportId(): string {
  return `bot-report-${randomUUID()}`
}

export function isBotReportId(id: string | null): id is string {
  return !!id && id.startsWith('bot-report-') && /^bot-report-[a-f0-9-]{36}$/.test(id)
}

export interface ReportMember {
  requestId: string
  botId: string
  sessionId: string
  hostId: string | null
  worker: string | null
  revision: number
  phase: 'watching' | 'collecting' | 'ready' | 'queued' | 'uncertain' | 'sent' | 'suppressed'
  batchId?: string
  since?: number
  deliveredAt?: number
  reviewedAt?: number
  ownerSeenAt?: number
}

export interface ReportLedger {
  members: ReportMember[]
  waits: BotWorkWait[]
  rounds: Record<string, number>
}

export function reportMember(r: BotRequest, sessionId: string): ReportMember {
  return {
    requestId: r.id,
    botId: r.botId,
    sessionId,
    hostId: r.targetHostId,
    worker: r.sessionId,
    revision: r.acceptance?.revision ?? 0,
    phase: 'watching',
  }
}

export function reportMatches(member: ReportMember, r: BotRequest): boolean {
  return (
    member.requestId === r.id &&
    member.botId === r.botId &&
    r.source.kind === 'main' &&
    r.source.hostId == null &&
    member.sessionId === r.source.sessionId &&
    member.hostId === r.targetHostId &&
    (member.worker === r.sessionId || (member.phase === 'watching' && !member.worker)) &&
    member.revision === (r.acceptance?.revision ?? 0) &&
    !r.parentRequestId &&
    !r.handedOff &&
    !r.supersededBy &&
    r.archivedAt === null &&
    r.status !== 'cancelled'
  )
}

export function reportPending(member: ReportMember): boolean {
  return member.phase === 'collecting' || member.phase === 'ready' || member.phase === 'queued'
}
