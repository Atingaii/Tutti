// The usage page's data, as the agent host serves it.

import type { AgentId } from './thread'

export type UsageSource = 'kettu' | 'log'

/** Which numbers the page counts: the logs where they are on, or Tutti's record alone. */
export type UsageScope = 'computer' | 'kettu'

/** Optional breakdown drill-down filters applied when computing a usage summary. */
export interface UsageSummaryFilter {
  byWorkflow?: boolean
  workflowTaskId?: string
  workflowStepId?: string
  botId?: string
  /** Request just the Bot ranking for this range, on demand. */
  byBot?: boolean
  sessions?: { offset: number; agentId?: AgentId }
  /** Exact model id, or '' for rows without a recorded model. */
  model?: string
  /** Canonical project path, or '' for no-project and scratch folders. */
  project?: string
}

/** What a token sum carries beside the tokens: how many rows, turns, and what they cost. */
export interface UsageFigures {
  /** The rows summed: one per request in an agent's log, or Tutti's rows. */
  requests: number
  /** Tutti's turns, one per turn whatever its models; 0 for imported logs. */
  turns: number
  /** Dollars over the models with a price; null when none of them is priced. */
  cost: number | null
  /** Tokens of the models without a price, which no cost counts. */
  unpricedTokens: number
  /** Dollars the cache reads saved: cache reads times the input price less the cache read price. */
  cacheSaved: number
}

/** Token counts; `reasoning` is 0 for agents whose output already includes it. */
export interface TokenParts extends UsageFigures {
  input: number
  output: number
  reasoning: number
  cacheRead: number
  cacheWrite: number
}

/** Ledger rows since the selected user message. A missing split means no later dispatch. */
export interface UsageSegment extends TokenParts {
  model: string
  afterDispatch: boolean
  estimated: boolean
}
export interface UsageWindow {
  since: number
  splitAt?: number
}

export interface DayUsage extends TokenParts {
  /** Index into the request's days. */
  day: number
  agentId: AgentId
}

export interface ModelUsage extends TokenParts {
  agentId: AgentId
  model: string
}

export interface ProjectUsage extends TokenParts {
  agentId: AgentId
  /** The working folder, or null when the agent recorded none. */
  project: string | null
  /** The folder is one of Tutti's No project folders. */
  scratch: boolean
}

/** A stretch of the asking page's clocks on one UTC offset, until the next zone starts. */
export interface ClockZone {
  from: number
  /** Minutes east of UTC, a multiple of 15. */
  offset: number
}

/**
 * The range to sum by hour of the day, and the page's zones over it, ascending, the first from
 * at or before `from`, so each quarter hour counts into the local hour it began in.
 */
export interface ClockRequest {
  from: number
  to: number
  zones: ClockZone[]
}

export interface HourUsage extends TokenParts {
  /** The local hour of the day, 0 to 23. */
  hour: number
  agentId: AgentId
}

export const SESSION_PAGE_SIZE = 20

export interface SessionUsageFigures {
  workflowStep?: string
  botRole?: 'main' | 'work'
  cost?: number | null
  agentId: AgentId
  acpSessionId: string | null
  project: string | null
  source: UsageSource
  last: number
  requests: number
  turns: number
  input: number
  cacheRead: number
  cacheWrite: number
  output: number
  reasoning: number | null
}

export interface BotUsageFigures extends TokenParts {
  botId: string
  agentId: AgentId
  name: string
}

export interface ApiSample {
  at: number
  agentId: string
  providerId: string
  model: string
  returned: string | null
  status: number
  duration: number
  firstMs: number | null
  retry: boolean | null
}
export interface UsageSummary {
  apiHealth?: ApiSample[]
  /** Echoed only when the host actually applied the filter. */
  botId?: string
  bots?: BotUsageFigures[]
  workflowTaskId?: string
  workflowStepId?: string
  workflows?: (Omit<BotUsageFigures, 'botId'> & { id: string })[]
  /** Only requested while the session drill-down is open. */
  sessions?: { rows: SessionUsageFigures[]; more: boolean }
  days: DayUsage[]
  /** The clock request's range by hour of the day; empty when none was asked. */
  clock: HourUsage[]
  models: ModelUsage[]
  projects: ProjectUsage[]
  /** The source each agent counted from; an agent left out has nothing to count. */
  sources: Partial<Record<AgentId, UsageSource>>
  /** The first quarter hour with usage under those sources, or null with none. */
  first: number | null
  /** The agents with usage under either scope, at any time, so both offer the same agent filter. */
  agents: AgentId[]
  /** The date of the price list the cost was computed with. */
  pricesAsOf: string
}

export interface UsageTotal extends UsageFigures {
  total: number
  byAgent: Partial<Record<AgentId, number>>
}

export interface ScanProgress {
  files: number
  bytes: number
  doneFiles: number
  doneBytes: number
}

/** One agent's logs, as Settings shows them. */
export interface UsageLogStatus {
  agentId: AgentId
  /** The folders or files its reader looks at. */
  locations: string[]
  /** null until a scan this run succeeds, or when the latest scan failed. */
  found: boolean | null
  /** Requests imported, and the first and last moments they cover. */
  rows: number
  first: number | null
  last: number | null
  syncedAt: number | null
  error: string | null
  /** Present when an earlier instance of the same harness already scans these canonical folders. */
  sharedWith?: AgentId
  /** True when the user turned off local log scanning for this agent in Settings. */
  disabled?: boolean
}

export interface UsageStatus {
  fromComputer: boolean
  /** The scan running now, or null. */
  scanning: ScanProgress | null
  /** When Tutti's own record starts, or null while it is empty. */
  recordSince: number | null
  logs: UsageLogStatus[]
  /** The database could not be opened, or a newer app wrote it. */
  unavailable: boolean
}

/** A row's total, counting reasoning only where it is reported apart from output. */
export function partsTotal(parts: TokenParts): number {
  return parts.input + parts.output + parts.reasoning + parts.cacheRead + parts.cacheWrite
}
