// What the usage database stores and what the log readers hand it: one row per request (a log
// message) or per turn and model (Tutti's record), and a cursor per log file read.

import type { Platform } from '@shared/platform'
import type { AgentId } from '@shared/thread'
import type { UsageSource } from '@shared/usage'
export {
  PRICES,
  applyPriceSnapshot,
  estimateRowCost,
  priceFor,
  type ModelPrice,
  type PriceList,
} from '@shared/usage-pricing'

export type { UsageSource }

export interface UsageRow {
  /** Unique across sources; importing the same request again changes nothing. */
  key: string
  source: UsageSource
  agentId: AgentId
  /** The agent's own session id. */
  sessionId: string | null
  /** The working folder, when known. */
  project: string | null
  /** Normalized with `normalizeModel`; '' when unknown. */
  model: string
  /** ms since the epoch: the request's time, or the turn's end. */
  at: number
  /** Input tokens without the cached part. */
  input: number
  output: number
  /** Only where the agent reports it apart from output. */
  reasoning: number | null
  cacheRead: number
  /** All cache writes; the hour's part is also counted in `cacheWrite1h`. */
  cacheWrite: number
  cacheWrite1h: number
  /** 1 on one row of each of Tutti's turns, else 0. */
  turn: number
  /** Confirmed USD cost reported by the agent's own log; null or omitted to estimate from PRICES. */
  cost?: number | null
}

/** How far a log file, or a reader's database, has been read. */
export interface FileCursor {
  /** The file's path, or a name that survives the file moving (Codex rollouts). */
  id: string
  agentId: AgentId
  size: number
  mtimeNs: bigint
  /** Processed byte prefix, including any oversized record currently being skipped. */
  offset: number
  /** 32 bits of a hash of the 4 KB before `offset`; null at offset 0. */
  tail: number | null
  /** A reader's own state, such as Codex's running totals. */
  state: string | null
}

/** What a reader is given for one scan. Everything it writes goes through `commit`. */
export interface ScanContext {
  /** The environment the agents run with, so CLAUDE_CONFIG_DIR and the like are honored. */
  readonly env: Readonly<Record<string, string | undefined>>
  readonly home: string
  readonly platform: Platform
  readonly signal: AbortSignal
  /** Optional user-configured custom log directories or files to scan alongside default paths. */
  readonly extraPaths?: readonly string[]
  cursor(id: string): FileCursor | null
  /** Stores a file's new rows and its cursor in one transaction. */
  commit(rows: UsageRow[], cursor: FileCursor): void
  /** Announces how much this scan will read, once the files are listed. */
  plan(files: number, bytes: number): void
  /** Reports a file done, with the bytes it accounted for in `plan`. */
  done(bytes: number): void
  log(level: 'info' | 'warn' | 'error', message: string): void
}

export interface LogReader {
  readonly agentId: AgentId
  /** The folders or files it reads, for Settings. */
  locations(
    env: ScanContext['env'],
    home: string,
    platform?: Platform,
    extraPaths?: readonly string[],
  ): string[]
  /** Reads what changed since the cursors; resolves false when the agent's logs were not found. */
  scan(context: ScanContext): Promise<boolean>
  /** Creates an independent reader bound to an added instance of this harness. */
  forAgent?(agentId: AgentId): LogReader
}

/** A row's total, counting reasoning only where it is reported apart from output. */
export function rowTotal(
  row: Pick<UsageRow, 'input' | 'output' | 'reasoning' | 'cacheRead' | 'cacheWrite'>,
): number {
  return row.input + row.output + (row.reasoning ?? 0) + row.cacheRead + row.cacheWrite
}

export { canonicalModel, normalizeModel } from '@shared/usage-pricing'
