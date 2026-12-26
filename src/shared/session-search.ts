import type { SessionSummary } from './agent-host'
import { foldBulk } from './search-fold'

export interface SessionSearchFilters {
  agent?: string
  model?: string
  /** Session update time in milliseconds. The client resolves local calendar dates. */
  after?: number
  before?: number
  state?: 'waiting' | 'running' | 'unread' | 'error'
}

export function isSearchState(value: unknown): value is NonNullable<SessionSearchFilters['state']> {
  return value === 'waiting' || value === 'running' || value === 'unread' || value === 'error'
}

type SessionFields = Pick<SessionSummary, 'agentId' | 'updatedAt'> &
  Partial<Pick<SessionSummary, 'model' | 'provider'>>

export function matchesSessionFields(
  record: SessionFields,
  filters: SessionSearchFilters,
  updatedAt = record.updatedAt,
): boolean {
  if (filters.after !== undefined && updatedAt < filters.after) return false
  if (filters.before !== undefined && updatedAt >= filters.before) return false
  if (filters.agent && !foldBulk(record.agentId).includes(foldBulk(filters.agent))) return false
  const model = record.provider?.model ?? record.model ?? ''
  return !filters.model || foldBulk(model).includes(foldBulk(filters.model))
}

export function matchesSessionState(
  session: Pick<SessionSummary, 'status' | 'phase' | 'attention'>,
  state: SessionSearchFilters['state'],
): boolean {
  if (!state) return true
  const waiting = session.attention === 'permission' || session.status === 'awaiting_permission'
  if (state === 'waiting') return waiting
  if (state === 'running')
    return !waiting && session.status === 'running' && session.phase !== 'waiting_background'
  return session.attention === state
}

export function matchesSessionFilters(
  summary: SessionSummary,
  filters?: SessionSearchFilters,
): boolean {
  return (
    !filters ||
    (matchesSessionFields(summary, filters) && matchesSessionState(summary, filters.state))
  )
}
