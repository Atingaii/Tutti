import { isAgentId, harnessOf, type AgentId } from './agents'
import type { BotTargetRef } from './bots'
import { isTimeLimit, type TimeLimitMinutes } from './routines'

/** A personal Home Host grant. A project allows sharing an assignment, never a checkout. */
export interface BotDelegationPolicy {
  categories: string[]
  projects: BotTargetRef[]
  tools: 'none' | 'create_artifact'
  agentId: AgentId
  model: string
  maxRoles: number
  maxConcurrent: number
  maxDaily: number
  timeLimitMinutes: TimeLimitMinutes
}

export const DELEGATION_LIMITS = {
  categories: 12,
  categoryChars: 80,
  projects: 24,
  roles: 12,
  concurrent: 6,
  daily: 50,
} as const

export interface BotSpecialistView {
  id: string
  botId: string
  botName: string
  category: string
  responsibility: string
  project: BotTargetRef | null
  status: 'active' | 'paused' | 'revoked'
  active: number
  lastHandoffId?: string
  lastStatus?: 'pending' | 'running' | 'completed' | 'failed' | 'uncertain'
  updatedAt: number
}

export type BotDelegationAction =
  | { action: 'save'; policy: BotDelegationPolicy }
  | { action: 'clear' }
  | { action: 'pause' | 'resume' | 'revoke'; roleId: string }
  | { action: 'reassign'; roleId: string; targetBotId: string }

export type BotDelegationParams = { botId: string; revision: number } & BotDelegationAction

export interface BotDelegationView {
  revision: number
  policy: BotDelegationPolicy | null
  roles: BotSpecialistView[]
  active: number
  today: number
  /** Handoff targets eligible under the current model and privacy settings. */
  alternatives: { botId: string; name: string }[]
}

export interface BotSpecialistJob {
  category: string
  responsibility: string
  ownerQuote: string
  task: string
  expected: string
  project: BotTargetRef | null
  itemId: string
  itemRevision: number
  agentId?: AgentId
  model?: string
}

function fields(value: unknown, keys: string[]): value is Record<string, unknown> {
  return (
    !!value &&
    typeof value === 'object' &&
    !Array.isArray(value) &&
    Object.keys(value).every((key) => keys.includes(key))
  )
}

function label(value: unknown, max = 160): value is string {
  return (
    typeof value === 'string' &&
    value.trim() === value &&
    value.length > 0 &&
    value.length <= max &&
    !/[\p{Cc}]/u.test(value)
  )
}

function multiline(value: unknown, max: number): value is string {
  return (
    typeof value === 'string' &&
    value.trim() === value &&
    value.length > 0 &&
    value.length <= max &&
    !value.includes('\0')
  )
}

function integer(value: unknown, max: number, min = 1): value is number {
  return typeof value === 'number' && Number.isSafeInteger(value) && value >= min && value <= max
}

function project(value: unknown): value is BotTargetRef {
  return (
    fields(value, ['hostId', 'projectPath', 'projectName']) &&
    (value.hostId === null || label(value.hostId, 256)) &&
    label(value.projectPath, 4096) &&
    (value.projectName === undefined || label(value.projectName, 512))
  )
}

export function delegationKey(text: string): string {
  return text.normalize('NFKC').toLowerCase().replace(/\s+/g, ' ').trim()
}

export function isDelegationPolicy(value: unknown): value is BotDelegationPolicy {
  const limits = DELEGATION_LIMITS
  if (
    !fields(value, [
      'categories',
      'projects',
      'tools',
      'agentId',
      'model',
      'maxRoles',
      'maxConcurrent',
      'maxDaily',
      'timeLimitMinutes',
    ])
  )
    return false
  const { categories, projects } = value
  return (
    Array.isArray(categories) &&
    categories.length > 0 &&
    categories.length <= limits.categories &&
    categories.every((s) => label(s, limits.categoryChars) && !!delegationKey(s)) &&
    new Set(categories.map(delegationKey)).size === categories.length &&
    Array.isArray(projects) &&
    projects.length <= limits.projects &&
    projects.every(project) &&
    new Set(projects.map((p) => JSON.stringify([p.hostId, p.projectPath]))).size ===
      projects.length &&
    (value.tools === 'none' || value.tools === 'create_artifact') &&
    isAgentId(value.agentId) &&
    harnessOf(value.agentId) === 'codex' &&
    label(value.model, 512) &&
    integer(value.maxRoles, limits.roles) &&
    integer(value.maxConcurrent, limits.concurrent) &&
    integer(value.maxDaily, limits.daily) &&
    isTimeLimit(value.timeLimitMinutes)
  )
}

export function parseDelegationChange(value: unknown): BotDelegationParams | null {
  if (!fields(value, ['botId', 'revision', 'action', 'roleId', 'targetBotId', 'policy']))
    return null
  const { botId, revision, action, roleId, targetBotId, policy } = value
  if (!label(botId, 256) || !integer(revision, Number.MAX_SAFE_INTEGER, 0)) return null
  const size = Object.keys(value).length
  if (action === 'save' && size === 4 && isDelegationPolicy(policy))
    return { botId, revision, action, policy }
  if (action === 'clear' && size === 3) return { botId, revision, action }
  if (!label(roleId, 256)) return null
  if (action === 'reassign' && size === 5 && label(targetBotId, 256))
    return { botId, revision, action, roleId, targetBotId }
  if ((action === 'pause' || action === 'resume' || action === 'revoke') && size === 4)
    return { botId, revision, action, roleId }
  return null
}

export function parseSpecialistJob(value: unknown): BotSpecialistJob | null {
  if (
    !fields(value, [
      'category',
      'responsibility',
      'ownerQuote',
      'task',
      'expected',
      'project',
      'itemId',
      'itemRevision',
      'agentId',
      'model',
    ])
  )
    return null
  const {
    category,
    responsibility,
    ownerQuote,
    task,
    expected,
    project: scope,
    itemId,
    itemRevision,
    agentId,
    model,
  } = value
  if (
    !label(category, DELEGATION_LIMITS.categoryChars) ||
    !label(responsibility, 60) ||
    !multiline(ownerQuote, 2000) ||
    !multiline(task, 6000) ||
    !multiline(expected, 1500) ||
    (scope !== null && !project(scope)) ||
    !label(itemId, 256) ||
    !integer(itemRevision, Number.MAX_SAFE_INTEGER) ||
    (agentId !== undefined && (!isAgentId(agentId) || harnessOf(agentId) !== 'codex')) ||
    (model !== undefined && !label(model, 512)) ||
    (agentId === undefined) !== (model === undefined)
  )
    return null
  return {
    category,
    responsibility,
    ownerQuote,
    task,
    expected,
    project: scope,
    itemId,
    itemRevision,
    ...(model && agentId ? { model, agentId } : {}),
  }
}

export interface BotSpecialistCard {
  key: string
  job: BotSpecialistJob
  minutes: TimeLimitMinutes
  tools: BotDelegationPolicy['tools']
  constraints: string[]
}

export function isBotSpecialistCard(value: unknown): value is BotSpecialistCard {
  return (
    fields(value, ['key', 'job', 'minutes', 'tools', 'constraints']) &&
    typeof value.key === 'string' &&
    /^[0-9a-f]{64}$/.test(value.key) &&
    !!parseSpecialistJob(value.job) &&
    isTimeLimit(value.minutes) &&
    (value.tools === 'none' || value.tools === 'create_artifact') &&
    Array.isArray(value.constraints) &&
    value.constraints.every((c) => typeof c === 'string')
  )
}
