// Format references: https://github.com/junhoyeo/tokscale/tree/main/crates/tokscale-core/src/sessions
// and https://github.com/doggy8088/TokenUsageInsights/blob/main/src/mcode.rs

import type { AgentId } from '@shared/thread'
import { normalizeModel, rowTotal, type UsageRow } from '../model'

export type SessionFormat = 'zcode' | 'codebuddy' | 'qoder' | 'minimax' | 'deepseek'
type RecordFields = Record<string, unknown>
export interface SessionState {
  session: string
  project?: string
  model?: string
  seed?: number
}

function fields(value: unknown): RecordFields {
  return value && typeof value === 'object' && !Array.isArray(value) ? (value as RecordFields) : {}
}

export function parseFields(line: string): RecordFields {
  try {
    return fields(JSON.parse(line))
  } catch {
    return {}
  }
}

export function firstText(...values: unknown[]): string | undefined {
  for (const value of values) if (typeof value === 'string' && value.trim()) return value.trim()
  return undefined
}

function count(...values: unknown[]): number {
  for (const value of values) {
    const n = typeof value === 'string' && /^\d+$/.test(value) ? Number(value) : value
    if (typeof n === 'number' && Number.isSafeInteger(n) && n >= 0) return n
  }
  return 0
}

function timestamp(value: unknown): number {
  const n = count(value)
  const ms = n > 0 ? (n < 1e11 ? n * 1000 : n) : typeof value === 'string' ? Date.parse(value) : 0
  return ms > 0 && ms < 8.64e15 ? ms : 0
}

function tokens(format: SessionFormat, u: RecordFields) {
  const raw = count(
    u.cachedMissTokens,
    u.cacheMissTokens,
    u.input_tokens,
    u.inputTokens,
    u.input,
    u.prompt_tokens,
    u.promptTokenCount,
  )
  const output = count(
    u.output_tokens,
    u.outputTokens,
    u.output,
    u.completion_tokens,
    u.candidatesTokenCount,
  )
  const cacheRead = count(
    u.cache_read_input_tokens,
    u.cacheReadInputTokens,
    u.cacheReadTokens,
    u.cacheRead,
    u.cache_read,
    u.input_cache_read,
    u.cache_read_tokens,
    u.prompt_cache_hit_tokens,
    u.cached_tokens,
    u.cache_tokens,
    u.cacheTokens,
    u.cachedContentTokenCount,
    fields(u.prompt_tokens_details).cached_tokens,
  )
  const cacheWrite1h = count(fields(u.cache_creation).ephemeral_1h_input_tokens)
  const cacheWrite = count(
    u.cache_creation_input_tokens,
    u.cacheCreationInputTokens,
    u.cachedWriteTokens,
    u.prompt_cache_write_tokens,
    u.cacheWriteTokens,
    u.cacheCreationTokens,
    u.cacheWrite,
    u.cache_write,
    u.input_cache_creation,
    u.cache_write_tokens,
    cacheWrite1h,
  )
  const thinking = count(
    u.reasoning_tokens,
    u.reasoningTokens,
    u.reasoning,
    u.completionThinkingTokens,
    u.completion_thinking_tokens,
    u.thinkingTokens,
    u.thinking_tokens,
    u.thoughtsTokenCount,
  )
  const total = count(
    u.computed_total_tokens,
    u.totalTokens,
    u.total_tokens,
    u.total,
    u.totalTokenCount,
  )
  const cache = cacheRead + cacheWrite
  // ZCode's database includes cache and thinking in its input/output totals except in
  // older additive records. DeepSeek reports thinking as a subset of output.
  const additive = total > 0 && total === raw + output + cache + thinking
  const legacyDb = format === 'zcode' && 'model_id' in u && !('computed_total_tokens' in u)
  const explicitMiss = u.cachedMissTokens !== undefined || u.cacheMissTokens !== undefined
  const inclusive =
    !explicitMiss &&
    (legacyDb ||
      u.promptTokenCount !== undefined ||
      (format !== 'deepseek' && format !== 'minimax' && total > 0 && total === raw + output))
  const separate =
    format !== 'deepseek' &&
    (additive ||
      u.thoughtsTokenCount !== undefined ||
      (!total && !legacyDb && format !== 'minimax'))
  return {
    input: inclusive ? Math.max(0, raw - cache) : raw,
    output,
    cacheRead,
    cacheWrite,
    cacheWrite1h,
    reasoning: separate && thinking ? thinking : null,
  }
}

function deepseekUsage(data: RecordFields): unknown {
  if (data.usage) return data.usage
  // Stream samples are cumulative. Only the last usage event settles the call.
  if (Array.isArray(data.stream)) {
    for (let i = data.stream.length - 1; i >= 0; i--) {
      const chunk = fields(fields(data.stream[i]).chunk)
      if (chunk.type === 'usage' && chunk.usage) return chunk.usage
    }
  }
  return undefined
}

export function sessionRow(
  format: SessionFormat,
  agentId: AgentId,
  r: RecordFields,
  state: SessionState,
  fallbackId: string,
  fallbackAt: number,
): UsageRow | null {
  const message = fields(r.message)
  const provider = fields(r.providerData)
  const data = fields(r.data)
  const ids = fields(r.ids)
  let usage: unknown
  let model = firstText(message.model, provider.model, provider.requestModelId, r.model)
  let id = firstText(
    r.requestId,
    r.request_id,
    provider.messageId,
    message.id,
    r.message_id,
    r.id,
    r.uuid,
    provider.traceId,
  )
  const role = r.role ?? message.role
  if (format === 'deepseek') {
    if (r.type === 'session') {
      state.session = firstText(r.id) ?? state.session
      state.project = firstText(r.cwd)
      state.seed = count(r.seedLength)
      return null
    }
    if (r.type === 'request/header') {
      state.model = firstText(fields(fields(data.header).config).model)
      return null
    }
    if (
      r.type !== 'assistant/message' &&
      r.type !== 'assistant/attempt' &&
      r.type !== 'compaction/summary'
    )
      return null
    if (typeof r.seq === 'number') {
      if (r.seq < (state.seed ?? 0)) return null
      id = String(r.seq)
    }
    id ??= firstText(fields(data.message).id)
    const src = fields(fields(data.message).source)
    model = firstText(
      fields(fields(src.replayState).response).responseModel,
      src.model,
      state.model,
    )
    usage = deepseekUsage(data)
  } else if (format === 'qoder' && r.type === 'model.response.completed') {
    id = firstText(ids.request_id, data.request_id, id)
    model = firstText(data.model, model)
    usage = data.usage ?? data
  } else if (format === 'zcode' && 'model_id' in r && !role) {
    model = firstText(r.model_id)
    usage = r
  } else {
    if (
      role !== undefined
        ? role !== 'assistant'
        : r.type !== 'assistant' && !(format === 'codebuddy' && r.type === 'function_call')
    )
      return null
    if (format === 'codebuddy' && r.status && r.status !== 'completed') return null
    usage = message.usage ?? provider.usage ?? provider.rawUsage ?? r.token_usage ?? r.usage
    if (format === 'zcode' && !usage) usage = r
  }
  if (!usage) return null
  const u = fields(usage)
  const amounts = tokens(format, u)
  if (rowTotal(amounts) === 0) return null
  const sessionId =
    firstText(r.sessionId, r.session_id, ids.session_id, data.session_id) ?? state.session
  const cost = format === 'minimax' ? fields(u.cost).total : null
  return {
    key: JSON.stringify([agentId, sessionId, id ?? fallbackId]),
    source: 'log',
    agentId,
    sessionId,
    model: normalizeModel(model),
    turn: 0,
    project: firstText(r.cwd, r.directory, state.project) ?? null,
    at:
      timestamp(r.timestamp ?? message.timestamp ?? r.time ?? r.ts ?? r.completed_at) ||
      timestamp(r.started_at) ||
      fallbackAt,
    cost: typeof cost === 'number' && Number.isFinite(cost) && cost > 0 ? cost : null,
    ...amounts,
  }
}
