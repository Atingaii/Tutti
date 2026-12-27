import { randomUUID } from 'node:crypto'
import type { BotRequest } from '@shared/bots'
import type { FromSession } from '@shared/thread'
import type { BotWorkWait } from './storage'

export interface BotReport {
  text: string
  from: FromSession
  requestIds?: readonly string[]
}

export interface BotReportReceipt {
  delivered: boolean
  reviewed: boolean
  requestIds?: readonly string[]
}

export const REPORT_BATCH_SIZE = 6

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
