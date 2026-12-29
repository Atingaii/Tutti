import { createHash } from 'node:crypto'
import { readFile } from 'node:fs/promises'
import { join } from 'node:path'
import { isAgentId, type AgentId } from '@shared/agents'
import { isBotGrantLevel, type BotGrantLevel, type BotTargetRef } from '@shared/bots'
import { isTimeLimit } from '@shared/routines'
import {
  delegationKey,
  isDelegationPolicy,
  type BotDelegationPolicy,
  type BotSpecialistView,
} from '@shared/bot-delegation'
import { HostError } from '../errors'
import { writeFileAtomic } from '../storage'

export type SpecialistRole = Pick<
  BotSpecialistView,
  'id' | 'category' | 'botId' | 'project' | 'responsibility' | 'status' | 'updatedAt'
> & {
  slot: string
  creatorId: string
  createdAt: number
}

export interface SpecialistJob {
  id: string
  roleId: string
  botId: string
  sessionId: string
  messageId: string
  itemId: string
  fingerprint: string
  basis: string
  owner: string
  /** Absent on receipts from the Codex-only ledger. */
  agentId?: AgentId
  model: string | null
  /** This execution follows the owner. Older and individually approved jobs remain read-only. */
  follow?: { level: BotGrantLevel; effort: string | null }
  tools: BotDelegationPolicy['tools']
  minutes: BotDelegationPolicy['timeLimitMinutes']
  phase: 'reserved' | 'claiming' | 'started' | 'refused'
  handoffId: string
  entryId?: string
  outcome?: 'completed' | 'failed'
  at: number
}

export interface SpecialistState {
  botId: string
  revision: number
  // Owner edits invalidate in-flight proposals. Unrelated job receipts do not.
  settingsRevision?: number
  // Older ledgers with a cleared policy stay in confirmation mode.
  automatic?: boolean
  policy: BotDelegationPolicy | null
  roles: SpecialistRole[]
  jobs: SpecialistJob[]
}

export function digest(value: unknown): string {
  return createHash('sha256').update(JSON.stringify(value)).digest('hex')
}

export function roleKey(
  category: string,
  project: BotTargetRef | null,
  responsibility: string,
): string {
  return digest([
    delegationKey(category),
    delegationKey(responsibility),
    project?.hostId ?? null,
    project?.projectPath ?? null,
  ])
}

export function jobKey(
  owner: string,
  session: string,
  message: string,
  slot: string,
  item: string,
): string {
  return digest([owner, session, message, slot, item])
}

function record(v: unknown): v is Record<string, unknown> {
  return !!v && typeof v === 'object' && !Array.isArray(v)
}

function id(v: unknown): v is string {
  return typeof v === 'string' && !!v.trim() && v.length <= 256
}

function natural(v: unknown): v is number {
  return typeof v === 'number' && Number.isSafeInteger(v) && v >= 0
}

function validRole(v: unknown): v is SpecialistRole {
  if (
    !record(v) ||
    !id(v.id) ||
    !id(v.category) ||
    !id(v.botId) ||
    !id(v.responsibility) ||
    !id(v.creatorId) ||
    !natural(v.createdAt) ||
    !natural(v.updatedAt) ||
    (v.status !== 'active' && v.status !== 'paused' && v.status !== 'revoked')
  )
    return false
  const p = v.project
  if (p === null) return v.slot === roleKey(v.category, null, v.responsibility)
  if (
    !record(p) ||
    (p.hostId !== null && !id(p.hostId)) ||
    typeof p.projectPath !== 'string' ||
    !p.projectPath ||
    p.projectPath.length > 4096 ||
    (p.projectName !== undefined && typeof p.projectName !== 'string')
  )
    return false
  return (
    v.slot ===
    roleKey(v.category, { hostId: p.hostId, projectPath: p.projectPath }, v.responsibility)
  )
}

function validJob(v: unknown): v is SpecialistJob {
  return (
    record(v) &&
    id(v.id) &&
    id(v.roleId) &&
    id(v.botId) &&
    id(v.sessionId) &&
    id(v.messageId) &&
    id(v.owner) &&
    id(v.basis) &&
    (v.follow === undefined ||
      (record(v.follow) &&
        isBotGrantLevel(v.follow.level) &&
        (v.follow.effort === null || typeof v.follow.effort === 'string'))) &&
    (v.agentId === undefined || isAgentId(v.agentId)) &&
    ((v.agentId !== undefined && v.model === null) || (typeof v.model === 'string' && !!v.model)) &&
    id(v.itemId) &&
    id(v.handoffId) &&
    (v.entryId === undefined || id(v.entryId)) &&
    (v.outcome === undefined || v.outcome === 'completed' || v.outcome === 'failed') &&
    id(v.fingerprint) &&
    natural(v.at) &&
    isTimeLimit(v.minutes) &&
    (v.tools === 'none' || v.tools === 'create_artifact') &&
    (v.phase === 'reserved' ||
      v.phase === 'claiming' ||
      v.phase === 'started' ||
      v.phase === 'refused')
  )
}

function validState(v: unknown): v is SpecialistState {
  if (
    !record(v) ||
    !id(v.botId) ||
    !natural(v.revision) ||
    (v.settingsRevision !== undefined &&
      (!natural(v.settingsRevision) || v.settingsRevision > v.revision)) ||
    (v.automatic !== undefined && typeof v.automatic !== 'boolean') ||
    (v.automatic === true && v.policy !== null) ||
    (v.policy !== null && !isDelegationPolicy(v.policy)) ||
    !Array.isArray(v.roles) ||
    !v.roles.every(validRole) ||
    !Array.isArray(v.jobs) ||
    !v.jobs.every(validJob)
  )
    return false
  const roles = new Map(v.roles.map((r) => [r.id, r]))
  const active = v.roles.filter((r) => r.status !== 'revoked')
  const owner = v.botId
  return (
    roles.size === v.roles.length &&
    new Set(active.map((r) => r.slot)).size === active.length &&
    new Set(v.jobs.map((j) => j.id)).size === v.jobs.length &&
    v.jobs.every((j) => {
      const role = roles.get(j.roleId)
      return (
        !!role &&
        j.owner === owner &&
        j.id === jobKey(owner, j.sessionId, j.messageId, role.slot, j.itemId)
      )
    })
  )
}

/** Home-only links to the normal Bot and handoff ledgers. No copies of private transcripts. */
export class SpecialistLedger {
  private readonly file: string
  private readonly owners = new Map<string, SpecialistState>()
  private readonly handoffs = new Map<string, SpecialistJob>()
  private readonly children = new Map<string, string>()
  private writes = Promise.resolve()
  private loading?: Promise<void>
  available = false

  constructor(root: string) {
    this.file = join(root, 'state', 'bot-delegation.json')
  }

  load(): Promise<void> {
    return (this.loading ??= this.restore())
  }

  private async restore() {
    try {
      const raw: unknown = JSON.parse(await readFile(this.file, 'utf8'))
      if (
        !record(raw) ||
        raw.version !== 1 ||
        !Array.isArray(raw.owners) ||
        !raw.owners.every(validState)
      )
        return
      for (const owner of raw.owners) {
        if (
          this.owners.has(owner.botId) ||
          owner.roles.some((r) => this.children.has(r.creatorId)) ||
          owner.jobs.some((j) => this.handoffs.has(j.handoffId))
        )
          return
        this.index(owner)
      }
      this.available = true
    } catch (error) {
      this.available = (error as NodeJS.ErrnoException).code === 'ENOENT'
    }
  }

  private index(record: SpecialistState) {
    const previous = this.owners.get(record.botId)
    if (previous) for (const j of previous.jobs) this.handoffs.delete(j.handoffId)
    this.owners.set(record.botId, record)
    for (const role of record.roles) this.children.set(role.creatorId, record.botId)
    for (const job of record.jobs) this.handoffs.set(job.handoffId, job)
  }

  async settle(handoffId: string, entryId: string, outcome: 'completed' | 'failed') {
    const job = this.forHandoff(handoffId)
    if (!job || job.outcome) return
    await this.change(job.owner, undefined, (draft) => {
      const sent = draft.jobs.find((j) => j.handoffId === handoffId)
      if (!sent || sent.outcome) return
      sent.entryId = entryId
      sent.outcome = outcome
    })
  }

  createdBy(botId: string) {
    return this.children.get(botId)
  }
  forHandoff(id?: string) {
    return id ? this.handoffs.get(id) : undefined
  }
  read(botId: string): SpecialistState {
    return (
      this.owners.get(botId) ?? {
        botId,
        revision: 0,
        automatic: true,
        policy: null,
        roles: [],
        jobs: [],
      }
    )
  }

  /** Only the small receipt write is serialized. A model response never holds this queue. */
  change(
    botId: string,
    revision: number | undefined,
    mutate: (draft: SpecialistState) => void,
  ): Promise<void> {
    const pending = this.writes.then(async () => {
      if (!this.available)
        throw new HostError('unavailable', 'The Home Host could not read delegation settings.')
      const current = this.read(botId)
      if (revision !== undefined && revision !== current.revision)
        throw new HostError(
          'conflict',
          'Delegation changed. Reload and review the current settings.',
        )
      const next = structuredClone(current)
      mutate(next)
      next.revision++
      if (!validState(next)) throw new HostError('invalid_params', 'Invalid delegation record.')
      const owners = [...this.owners.values()].filter((o) => o.botId !== botId)
      owners.push(next)
      await writeFileAtomic(this.file, JSON.stringify({ version: 1, owners }) + '\n')
      this.index(next)
    })
    this.writes = pending.catch(() => {})
    return pending
  }
}
