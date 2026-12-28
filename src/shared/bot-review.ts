import { harnessOf, isAgentId, type AgentId } from './agents'

export interface BotAssignment {
  agentId: AgentId
  model?: string
  effort?: string
}

export const BOT_REVIEW_LIMIT = 10
export const BOT_UPDATE_MINUTES = [0, 15, 30, 60, 240, 1440] as const

export interface BotCoordination {
  enabled: boolean
  maxRework?: number
  maxSupplements?: number
  batchReports?: boolean
  batchMinutes?: number
  independentReview?: boolean
  releaseApproval?: boolean
  briefs?: boolean
  briefMinutes?: number
  semanticSearch?: boolean
  executor?: BotAssignment
  reviewer?: BotAssignment
}

export const DEFAULT_BOT_COORDINATION = {
  enabled: true,
  maxRework: 2,
  maxSupplements: 2,
  batchReports: true,
  batchMinutes: 15,
  independentReview: false,
  releaseApproval: true,
  briefs: true,
  briefMinutes: 0,
  semanticSearch: true,
} as const satisfies BotCoordination

/** Only fill missing preferences. A saved false, zero or model survives an upgrade. */
export function coordinationDefaults(saved?: BotCoordination): BotCoordination {
  return saved?.enabled === false ? saved : { ...DEFAULT_BOT_COORDINATION, ...saved }
}

export function hasCoordinationOverrides(saved: BotCoordination): boolean {
  const defaults: BotCoordination = DEFAULT_BOT_COORDINATION
  const keys = Object.keys(saved) as (keyof BotCoordination)[]
  return keys.some(
    (key) => key !== 'enabled' && saved[key] !== undefined && saved[key] !== defaults[key],
  )
}

export function supportsReadOnlyReview(agentId: AgentId): boolean {
  return ['codex', 'deepseek'].includes(harnessOf(agentId))
}

export type BotEvidence = {
  id: string
  entryId: string
  method: 'command' | 'document' | 'artifact'
  outcome: 'passed' | 'failed' | 'unverified'
  label: string
  version: string
  at: number
}

export interface BotProof {
  followUp?: string
  version: string
  hostId: string | null
  sessionId: string
  requestId: string
  project: string
  evidence: BotEvidence[]
  coverage?: 'truncated'
  result?: { revision: number; state: 'verified' | 'failed' | 'unverified' }
}

export interface BotRequirements {
  constraints?: string[]
  user_words?: string
  message_id?: string
  source_quotes?: string[]
  done_when: { text: string; required?: boolean; evidence: string }[]
}

export interface BotCriterion {
  id: string
  text: string
  required: boolean
  evidence: string
  outcome: 'passed' | 'failed' | 'unverified'
  evidenceRefs: string[]
  reason?: string
}

export const BOT_REVIEW_STATES = [
  'pending',
  'reviewing',
  'needs_rework',
  'blocked',
  'passed',
] as const
export type BotReviewState = (typeof BOT_REVIEW_STATES)[number]
export interface BotRound {
  revision: number
  state: BotReviewState
  criteria: BotCriterion[]
  constraints: string[]
  itemConstraints?: string[]
  proof?: BotProof
  verification?: {
    requestId: string
    hostId: string | null
    proof?: BotProof
    unavailable?: 'version_mismatch' | 'truncated'
  }
  reviewerProof?: BotProof
  conflict?: string
  since: number
}

export interface BotAcceptance extends BotRound {
  history: BotRound[]
  reworks: number
  supplements: number
  summary?: string
  messageId?: string
  sourceQuotes?: string[]
  lastFollowUp?: string
  reviewerId?: string
  pendingSend?: boolean
  pendingReceipt?: { since: number; fingerprint: string }
  itemId?: string
}

export interface BotGate {
  after: string
  phase: 'held' | 'claiming' | 'unknown' | 'started' | 'affected'
  basis?: { requestId: string; revision: number; version: string }
}

export type BotReviewAction =
  | { kind: 'verify'; requestId: string; revision: number; verificationRequestId: string }
  | { kind: 'result'; requestId: string; revision: number; materialKey?: string }
  | {
      kind: 'inspect' | 'recheck' | 'supplement' | 'rework' | 'review'
      requestId: string
      revision: number
    }
  | { kind: 'revise'; requestId: string; revision: number; acceptance: BotRequirements }
  | {
      kind: 'assess'
      requestId: string
      revision: number
      version: string
      findings: {
        criterionId: string
        outcome: BotCriterion['outcome']
        evidenceRefs: string[]
        reason: string
      }[]
      conflict?: string
    }

function fields(value: unknown, keys: string[]): value is Record<string, unknown> {
  return (
    typeof value === 'object' &&
    value !== null &&
    !Array.isArray(value) &&
    Object.keys(value).every((key) => keys.includes(key))
  )
}

function text(s: unknown, max = 512): s is string {
  return typeof s === 'string' && s.trim().length > 0 && s.length <= max && !s.includes('\0')
}

function limit(n: unknown) {
  return typeof n === 'number' && Number.isInteger(n) && n >= 0 && n <= BOT_REVIEW_LIMIT
}

function assignment(value: unknown): value is BotAssignment {
  return (
    fields(value, ['agentId', 'model', 'effort']) &&
    isAgentId(value.agentId) &&
    (value.model === undefined || text(value.model, 256)) &&
    (value.effort === undefined || text(value.effort, 64))
  )
}

export function parseBotCoordination(value: unknown): BotCoordination | null {
  const switches = [
    'batchReports',
    'independentReview',
    'releaseApproval',
    'briefs',
    'semanticSearch',
  ]
  if (
    !fields(value, [
      'enabled',
      'maxRework',
      'maxSupplements',
      'batchMinutes',
      'briefMinutes',
      'executor',
      'reviewer',
      ...switches,
    ]) ||
    typeof value.enabled !== 'boolean' ||
    switches.some((key) => value[key] !== undefined && typeof value[key] !== 'boolean') ||
    [value.maxRework, value.maxSupplements].some((n) => n !== undefined && !limit(n)) ||
    [value.batchMinutes, value.briefMinutes].some(
      (n) => n !== undefined && !BOT_UPDATE_MINUTES.some((minutes) => minutes === n),
    ) ||
    [value.executor, value.reviewer].some((s) => s !== undefined && !assignment(s))
  )
    return null
  return { ...value, enabled: value.enabled }
}

function list(v: unknown, max: number): v is string[] {
  return (
    Array.isArray(v) && v.length <= max && v.every((s) => text(s)) && new Set(v).size === v.length
  )
}

export function validSourceQuotes(quotes: unknown): quotes is string[] {
  return (
    Array.isArray(quotes) &&
    quotes.length > 0 &&
    quotes.length <= 8 &&
    quotes.every((quote) => text(quote, 2000) && quote.trim() === quote) &&
    quotes.join('').length <= 2000
  )
}

export function parseBotRequirements(value: unknown): BotRequirements | null {
  if (
    !fields(value, ['done_when', 'constraints', 'user_words', 'message_id', 'source_quotes']) ||
    (value.constraints !== undefined && !list(value.constraints, 16)) ||
    (value.user_words !== undefined && !text(value.user_words, 2000)) ||
    (value.message_id !== undefined && !text(value.message_id, 256)) ||
    (value.source_quotes !== undefined &&
      (!value.message_id || !validSourceQuotes(value.source_quotes))) ||
    !Array.isArray(value.done_when) ||
    value.done_when.length > 16
  )
    return null
  const keys = new Set<string>()
  const done: BotRequirements['done_when'] = []
  for (const v of value.done_when) {
    if (
      !fields(v, ['text', 'evidence', 'required']) ||
      !text(v.text) ||
      !text(v.evidence) ||
      (v.required !== undefined && typeof v.required !== 'boolean')
    )
      return null
    const key = v.text.trim().replace(/\s+/g, ' ').toLowerCase()
    if (keys.has(key)) return null
    keys.add(key)
    done.push({ text: v.text.trim(), evidence: v.evidence.trim(), required: v.required !== false })
  }
  if (!done.some((c) => c.required)) return null
  return {
    done_when: done,
    ...(value.constraints ? { constraints: value.constraints } : {}),
    ...(value.message_id ? { message_id: value.message_id } : {}),
    ...(value.source_quotes ? { source_quotes: [...value.source_quotes] } : {}),
    ...(value.user_words ? { user_words: value.user_words.trim() } : {}),
  }
}

export function parseBotReviewAction(input: unknown): BotReviewAction | null {
  const base = ['kind', 'requestId', 'revision']
  if (
    !fields(input, [
      ...base,
      'acceptance',
      'version',
      'findings',
      'conflict',
      'verificationRequestId',
      'materialKey',
    ])
  )
    return null
  const { kind, requestId, revision } = input
  if (
    !text(requestId, 256) ||
    typeof revision !== 'number' ||
    !Number.isSafeInteger(revision) ||
    revision < 1
  )
    return null
  if (
    kind === 'result' &&
    fields(input, [...base, 'materialKey']) &&
    (input.materialKey === undefined || text(input.materialKey, 1024))
  )
    return {
      kind,
      requestId,
      revision,
      ...(input.materialKey ? { materialKey: input.materialKey } : {}),
    }
  if (
    kind === 'verify' &&
    fields(input, [...base, 'verificationRequestId']) &&
    text(input.verificationRequestId, 256) &&
    input.verificationRequestId !== requestId
  )
    return { kind, requestId, revision, verificationRequestId: input.verificationRequestId }
  if (kind === 'revise' && fields(input, [...base, 'acceptance'])) {
    const acceptance = parseBotRequirements(input.acceptance)
    return acceptance ? { kind, requestId, revision, acceptance } : null
  }
  if (kind === 'assess' && fields(input, [...base, 'version', 'findings', 'conflict'])) {
    const { version, conflict, findings } = input
    if (
      !text(version) ||
      (conflict !== undefined && !text(conflict)) ||
      !Array.isArray(findings) ||
      findings.length > 16 ||
      (!conflict && !findings.length)
    )
      return null
    const seen = new Set<string>()
    const checked: Extract<BotReviewAction, { kind: 'assess' }>['findings'] = []
    for (const f of findings) {
      if (
        !fields(f, ['criterionId', 'outcome', 'evidenceRefs', 'reason']) ||
        !text(f.criterionId, 128) ||
        seen.has(f.criterionId) ||
        !text(f.reason) ||
        !list(f.evidenceRefs, 16) ||
        (f.outcome !== 'passed' && f.outcome !== 'failed' && f.outcome !== 'unverified')
      )
        return null
      seen.add(f.criterionId)
      checked.push({
        criterionId: f.criterionId,
        outcome: f.outcome,
        evidenceRefs: f.evidenceRefs,
        reason: f.reason.trim(),
      })
    }
    return {
      kind,
      requestId,
      revision,
      version,
      findings: checked,
      ...(conflict ? { conflict } : {}),
    }
  }
  if (
    fields(input, base) &&
    (kind === 'recheck' ||
      kind === 'inspect' ||
      kind === 'rework' ||
      kind === 'supplement' ||
      kind === 'review')
  ) {
    return { kind, requestId, revision }
  }
  return null
}

export function botReviewProgress(review: BotRound): { passed: number; required: number } {
  const required = review.criteria.filter((c) => c.required)
  return {
    passed: required.filter((c) => c.outcome === 'passed').length,
    required: required.length,
  }
}
