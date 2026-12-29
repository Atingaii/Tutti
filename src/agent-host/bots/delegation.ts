import { randomBytes } from 'node:crypto'
import { type AgentId, harnessOf } from '@shared/agents'
import type {
  BotDelegationParams,
  BotDelegationPolicy,
  BotDelegationView,
  BotSpecialistJob,
  BotSpecialistView,
} from '@shared/bot-delegation'
import {
  DELEGATION_LIMITS,
  delegationKey,
  parseDelegationChange,
  parseSpecialistJob,
} from '@shared/bot-delegation'
import { minGrantLevel } from '@shared/bot-grants'
import type { BotItemDelegation, BotItemTurn } from '@shared/bot-items'
import {
  BOT_NAME_CHARS,
  normalizeBotCollab,
  type Bot,
  type BotDraft,
  type BotGrantLevel,
  type BotRequest,
  type BotTargetRef,
} from '@shared/bots'
import { HostError } from '../errors'
import { includesOwnerQuotes } from './owner-input'
import {
  SpecialistLedger,
  digest,
  roleKey,
  jobKey,
  type SpecialistJob,
  type SpecialistState,
  type SpecialistRole,
} from './specialists'

export interface SpecialistApproval {
  kind: 'approval'
  key: string
  job: BotSpecialistJob
  target?: string
  draft: BotDraft
  tools: BotDelegationPolicy['tools']
  minutes: BotDelegationPolicy['timeLimitMinutes']
  constraints: string[]
}

export interface SpecialistAssignment {
  kind: 'assigned'
  botId: string
  roleId: string
  handoffId: string
  itemId: string
  reused: boolean
  status: NonNullable<BotSpecialistView['lastStatus']>
}
export type SpecialistResponse = SpecialistAssignment | SpecialistApproval

export interface SpecialistDispatch {
  botId: string
  sessionId: string
  text: string
  title: string
  handoffId: string
  claim(): Promise<void>
}

interface Home {
  now(): number
  bots: ReadonlyMap<string, Bot>
  owner(
    id: string,
    sessionId: string,
  ): { input: BotItemTurn; scope: string; readOnly: boolean } | null
  level(bot: Bot, sessionId: string): BotGrantLevel
  defaultModel(bot: Bot): BotDelegationView['automaticModel']
  model(agentId: AgentId, model: string | null): void
  project(botId: string, scope: BotTargetRef): Promise<void>
  constraints(bot: Bot, session: string, job: BotSpecialistJob): Promise<string[]>
  create(botId: string, ownerId: string, draft: BotDraft): Promise<void>
  dispatch(assign: SpecialistDispatch): Promise<string>
  status(job: SpecialistJob): BotSpecialistView['lastStatus']
  changed(botId: string): Promise<void>
}

function refuse(message: string): never {
  throw new HostError('forbidden', message)
}
function conflict(message: string): never {
  throw new HostError('conflict', message)
}
function sameProject(a: BotTargetRef, b: BotTargetRef): boolean {
  return a.hostId === b.hostId && a.projectPath === b.projectPath
}
function permits(policy: BotDelegationPolicy, category: string, project: BotTargetRef | null) {
  return (
    policy.categories.some((c) => delegationKey(c) === delegationKey(category)) &&
    (!project || policy.projects.some((p) => sameProject(project, p)))
  )
}

function newId(prefix: string) {
  return prefix + '-' + randomBytes(6).toString('hex')
}

function isWorking(status: BotSpecialistView['lastStatus']) {
  return status === 'running' || status === 'uncertain'
}

/** Responsibilities belong to a personal Bot. Handed-off work belongs to its recipient. */
export class SpecialistCoordinator {
  readonly ledger: SpecialistLedger
  private readonly assignments = new Map<
    string,
    { fingerprint: string; result: Promise<SpecialistResponse> }
  >()

  constructor(
    root: string,
    private readonly home: Home,
  ) {
    this.ledger = new SpecialistLedger(root)
  }

  private status(job: SpecialistJob): NonNullable<BotSpecialistView['lastStatus']> {
    return (
      this.home.status(job) ??
      (job.phase === 'refused' ? 'failed' : job.phase === 'reserved' ? 'pending' : 'uncertain')
    )
  }

  links(botId: string, sessionId: string, itemId: string): BotItemDelegation[] {
    const state = this.ledger.read(botId)
    const roles = new Map(state.roles.map((r) => [r.id, r]))
    return state.jobs
      .filter((j) => j.itemId === itemId && j.sessionId === sessionId)
      .slice(-24)
      .reverse()
      .flatMap((job) => {
        const role = roles.get(job.roleId)
        if (!role) return []
        return [
          {
            handoffId: job.handoffId,
            roleId: role.id,
            sessionId: job.sessionId,
            ...(job.entryId ? { entryId: job.entryId } : {}),
            title: role.responsibility,
            status: this.status(job),
            at: job.at,
          },
        ]
      })
  }

  private counts(state: SpecialistState) {
    const today = Math.floor(this.home.now() / 86_400_000)
    let active = 0
    let started = 0
    for (const job of state.jobs) {
      if (job.phase === 'reserved' || job.phase === 'refused') continue
      if (isWorking(this.status(job))) active++
      if (Math.floor(job.at / 86_400_000) === today) started++
    }
    return { active, today: started }
  }

  private accepts(
    bot: Bot | undefined,
    owner: string,
    agentId: AgentId,
    model: string | null,
    follow = false,
  ): bot is Bot {
    if (!bot || bot.id === owner || bot.paused || bot.roomOf) return false
    if (follow ? bot.specialistOf !== owner : bot.agentId !== agentId || bot.model !== model)
      return false
    const collab = normalizeBotCollab(bot.collab)
    return (
      bot.grants.length === 0 &&
      bot.chatLevel === 'read' &&
      collab.private &&
      collab.exceptions.includes(owner)
    )
  }

  private automaticModel(state: SpecialistState) {
    const owner = state.automatic && this.home.bots.get(state.botId)
    return owner ? this.home.defaultModel(owner) : undefined
  }

  private basis(state: SpecialistState, owner: Bot, follow?: SpecialistJob['follow']) {
    const grant = state.automatic ? ['automatic', this.automaticModel(state)] : state.policy
    const fields = [grant, owner.grants, owner.coordination, owner.roleChangedAt]
    return digest(follow ? [...fields, 'follow', follow] : fields)
  }

  view(botId: string): BotDelegationView | undefined {
    if (!this.ledger.available || this.ledger.createdBy(botId)) return
    const state = this.ledger.read(botId)
    const { policy, revision } = state
    const automaticModel = this.automaticModel(state)
    const engine = policy ?? automaticModel
    const alternatives =
      engine && state.roles.length
        ? [...this.home.bots.values()]
            .filter((b) => this.accepts(b, botId, engine.agentId, engine.model))
            .map((b) => ({ botId: b.id, name: b.name }))
        : []
    const roles = state.roles.map(
      ({
        id,
        botId: worker,
        creatorId,
        category,
        responsibility,
        project,
        status,
        updatedAt,
      }): BotSpecialistView => {
        const jobs = state.jobs.filter((j) => j.roleId === id)
        const last = jobs.at(-1)
        const first = jobs.find((j) => j.botId === creatorId)
        const created = this.home.bots.get(creatorId)
        return {
          id,
          ...(first && created?.specialistOf === botId
            ? {
                creation: {
                  botId: creatorId,
                  sessionId: first.sessionId,
                  messageId: first.messageId,
                  itemId: first.itemId,
                  handoffId: first.handoffId,
                  status: this.status(first),
                },
              }
            : {}),
          botId: worker,
          botName: this.home.bots.get(worker)?.name ?? responsibility,
          category,
          responsibility,
          project,
          status,
          updatedAt,
          active: jobs.filter((j) => isWorking(this.status(j))).length,
          ...(last ? { lastHandoffId: last.handoffId, lastStatus: this.status(last) } : {}),
        }
      },
    )
    return {
      revision,
      policy,
      botModels: true,
      automatic: state.automatic === true,
      automaticModel,
      roles,
      alternatives,
      ...this.counts(state),
    }
  }

  mayStart(job: SpecialistJob, work: BotRequest): boolean {
    if (job.agentId ? job.agentId !== work.agentId : harnessOf(work.agentId) !== 'codex')
      return false
    this.home.model(work.agentId, job.model)
    const state = this.ledger.read(job.owner)
    const role = state.roles.find((r) => r.id === job.roleId)
    const owner = this.home.bots.get(job.owner)
    return (
      this.ledger.available &&
      role?.status === 'active' &&
      role.botId === work.botId &&
      !!owner &&
      owner.mainSessionId === job.sessionId &&
      !!owner.coordination?.enabled &&
      !owner.paused &&
      job.basis === this.basis(state, owner, job.follow) &&
      job.botId === work.botId &&
      job.model === work.model &&
      work.source.sessionId === job.sessionId &&
      work.source.kind === 'handoff' &&
      work.workspace === true &&
      work.targetHostId === null &&
      (job.follow
        ? state.automatic === true &&
          !state.policy &&
          role.creatorId === role.botId &&
          job.follow.level === work.level &&
          minGrantLevel(work.level, this.home.level(owner, job.sessionId)) === work.level &&
          work.agentId === owner.agentId &&
          (work.effort ?? null) === owner.effort &&
          job.follow.effort === owner.effort
        : work.level === 'read') &&
      this.accepts(this.home.bots.get(work.botId), owner.id, work.agentId, job.model, !!job.follow)
    )
  }

  async change(params: BotDelegationParams) {
    const change = parseDelegationChange(params)
    if (!change) throw new HostError('invalid_params', 'Invalid delegation.')
    const { botId, revision } = change
    const owner = this.home.bots.get(botId)
    if (!owner || owner.roomOf || this.ledger.createdBy(botId))
      refuse('This Bot cannot assign specialists.')
    if (
      (change.action === 'save' || change.action === 'automatic') &&
      (!owner.coordination?.enabled || owner.paused)
    )
      refuse('Enable coordination on this personal Bot first.')
    if (change.action === 'save') {
      this.home.model(change.policy.agentId, change.policy.model)
      for (const scope of change.policy.projects) await this.home.project(botId, scope)
    }
    await this.ledger.change(botId, revision, (state) => {
      const current = this.home.bots.get(botId)
      if (
        !current ||
        owner.grants !== current.grants ||
        owner.coordination !== current.coordination ||
        owner.paused !== current.paused
      )
        conflict('Bot settings changed during the update.')
      state.settingsRevision = state.revision + 1
      if (change.action === 'clear' || change.action === 'automatic') {
        state.automatic = change.action === 'automatic'
        state.policy = null
        return
      }
      if (change.action === 'save') {
        if (change.policy.maxRoles < state.roles.filter((r) => r.status !== 'revoked').length)
          conflict('Revoke unused roles before lowering the role limit.')
        state.automatic = false
        state.policy = change.policy
        return
      }
      const role = state.roles.find((r) => r.id === change.roleId)
      if (!role || role.status === 'revoked') conflict('This role is no longer active.')
      if (change.action === 'pause') role.status = 'paused'
      if (change.action === 'revoke') role.status = 'revoked'
      if (change.action === 'reassign' || change.action === 'resume') {
        const p = state.policy ?? this.automaticModel(state)
        if (
          !p ||
          !current.coordination?.enabled ||
          (state.policy && !permits(state.policy, role.category, role.project))
        )
          refuse('Review the current delegation settings.')
        const target = change.action === 'reassign' ? change.targetBotId : role.botId
        const follows =
          change.action === 'resume' && state.automatic === true && role.creatorId === target
        if (!this.accepts(this.home.bots.get(target), botId, p.agentId, p.model, follows))
          refuse('Choose an eligible private read-only Bot.')
        if (change.action === 'reassign') {
          if (state.jobs.some((j) => j.roleId === role.id && isWorking(this.status(j))))
            conflict('Wait for the current handoff to finish.')
          role.botId = target
        } else role.status = 'active'
      }
      role.updatedAt = this.home.now()
    })
    await this.home.changed(botId)
  }

  private source(owner: string, session: string, job: BotSpecialistJob) {
    const source = this.home.owner(owner, session)
    if (
      !source ||
      source.input.sessionId !== session ||
      !includesOwnerQuotes(source.input.text, [job.ownerQuote])
    )
      refuse('Use a whole line or sentence from the current personal request.')
    return source
  }

  assign(
    owner: string,
    session: string,
    raw: BotSpecialistJob,
    approval?: string,
  ): Promise<SpecialistResponse> {
    const job = parseSpecialistJob(raw)
    if (!job || !this.ledger.available || this.ledger.createdBy(owner))
      refuse('The specialist request is not available.')
    const { input } = this.source(owner, session, job)
    const slot = roleKey(job.category, job.project, job.responsibility)
    const id = jobKey(owner, session, input.messageId, slot, job.itemId)
    // Revisions guard reads and approvals. A fast peer can advance one between reservation
    // and dispatch. Keep the same assignment identity while rechecking its requirements.
    const fingerprint = digest({ ...job, itemRevision: undefined })
    const inFlight = this.assignments.get(id)
    if (inFlight) {
      if (inFlight.fingerprint !== fingerprint)
        conflict('A different assignment is already in progress.')
      return inFlight.result
    }
    const result = this.run(owner, session, job, slot, id, fingerprint, approval).finally(() =>
      this.assignments.delete(id),
    )
    this.assignments.set(id, { fingerprint, result })
    return result
  }

  checkFollowUp(job: SpecialistJob, work: BotRequest) {
    if (work.status === 'delivered' && !work.source.addressClaim)
      this.checkLimits(this.ledger.read(job.owner), job.id, 'continue')
  }

  private checkLimits(
    state: SpecialistState,
    jobId: string,
    action: 'create' | 'assign' | 'continue',
  ) {
    const { policy } = state
    // Only live reservations hold capacity. An abandoned preflight is safe to resume later.
    const reserved = state.jobs.filter(
      (job) => job.phase === 'reserved' && job.id !== jobId && this.assignments.has(job.id),
    ).length
    const { active, today } = this.counts(state)
    if (
      active + reserved >=
      (policy?.maxConcurrent ?? (state.automatic ? DELEGATION_LIMITS.concurrent : 1))
    )
      conflict('The current delegation concurrency limit has been reached.')
    if (action === 'continue') return
    if (today + reserved >= (policy?.maxDaily ?? DELEGATION_LIMITS.daily))
      conflict('The current daily delegation budget has been reached.')
    if (
      action === 'create' &&
      state.roles.filter((r) => r.status !== 'revoked').length >=
        (policy?.maxRoles ?? DELEGATION_LIMITS.roles)
    )
      conflict('The specialist role limit has been reached.')
  }

  private async run(
    owner: string,
    session: string,
    job: BotSpecialistJob,
    slot: string,
    id: string,
    fingerprint: string,
    approval?: string,
  ): Promise<SpecialistResponse> {
    const { scope, input, readOnly } = this.source(owner, session, job)
    const bot = this.home.bots.get(owner)
    if (!bot) refuse('The owner Bot is gone.')
    const state = this.ledger.read(owner)
    const { policy } = state
    const original = state.roles.find((r) => r.slot === slot)
    if (original && original.status !== 'active')
      refuse('A paused or revoked responsibility cannot receive new work.')
    const existing = state.jobs.find((j) => j.id === id)
    if (existing && existing.fingerprint !== fingerprint && existing.fingerprint !== digest(job))
      conflict('An earlier action in this request already claimed this role.')
    const receipt = (claim: SpecialistJob, reused: boolean): SpecialistAssignment => ({
      kind: 'assigned',
      roleId: claim.roleId,
      botId: claim.botId,
      handoffId: claim.handoffId,
      itemId: claim.itemId,
      reused,
      status: this.status(claim),
    })
    if (existing && existing.phase !== 'reserved') return receipt(existing, true)
    if (job.project) await this.home.project(owner, job.project)
    const constraints = await this.home.constraints(bot, session, job)
    const preset = original ? this.home.bots.get(original.botId) : undefined
    const engine = policy ?? this.automaticModel(state)
    const managed =
      state.automatic &&
      (!original ||
        (original.botId === original.creatorId && (!preset || preset.specialistOf === owner)))
    // Keep the account and model together, including a deliberately selected native default.
    const selected =
      job.agentId !== undefined && job.model !== undefined
        ? { agentId: job.agentId, model: job.model }
        : managed
          ? engine
          : (preset ?? engine ?? this.home.defaultModel(bot))
    if (!selected)
      throw new HostError(
        'unavailable',
        'The Bot model is no longer available. Refresh the Bot model list.',
      )
    const { agentId, model } = selected
    this.home.model(agentId, model)
    if (original && !preset && !(existing && original.creatorId === original.botId))
      conflict('The selected Bot is missing. Reassign the role before dispatch.')
    const auto =
      !readOnly &&
      engine?.agentId === agentId &&
      engine.model === model &&
      (policy ? permits(policy, job.category, job.project) : state.automatic)
    const follow =
      auto && managed && !policy
        ? { level: this.home.level(bot, session), effort: bot.effort }
        : undefined
    if (preset && !this.accepts(preset, owner, agentId, model, !!follow))
      refuse('The specialist is paused or its model, privacy or grants have changed.')
    const tools = auto ? (policy?.tools ?? 'create_artifact') : 'none'
    const minutes = auto && policy ? policy.timeLimitMinutes : 15
    const basis = this.basis(state, bot, follow)
    const name = (original?.responsibility ?? job.responsibility).slice(0, BOT_NAME_CHARS).trim()
    const roleMarkdown =
      'You handle one standing responsibility: ' +
      (original?.responsibility ?? job.responsibility) +
      (follow
        ? '. Complete the assigned work in your own workspace.'
        : '. Analyze only the approved material. Stay read-only.') +
      ' Do not delegate, schedule, publish or contact anyone. Return the result or a precise question to the sender.'
    const draft: BotDraft = {
      name,
      handle: preset?.handle ?? 'role-' + digest([owner, slot]).slice(0, 16),
      description: job.category,
      agentId,
      model,
      chatLevel: 'read',
      grants: [],
      roleMarkdown,
      limits: { maxConcurrent: 1, timeLimitMinutes: minutes, maxUnattendedRounds: 1 },
      createdBy: {
        kind: 'bot',
        at: this.home.now(),
        botId: owner,
        botName: bot.name,
        sessionId: session,
        request: job.ownerQuote.slice(0, 240),
      },
    }
    const currentSource = () => {
      const live = this.source(owner, session, job)
      if (
        live.scope !== scope ||
        live.input.messageId !== input.messageId ||
        live.readOnly !== readOnly
      )
        conflict('The owner or its authorization changed during assignment.')
    }
    currentSource()
    const key = digest([
      owner,
      session,
      input.messageId,
      scope,
      state.revision,
      original?.botId,
      preset?.roleChangedAt,
      job,
      agentId,
      model,
      constraints,
      tools,
      minutes,
    ])
    if (approval !== undefined && approval !== key)
      conflict('The approval is stale. Review the current proposal.')
    this.checkLimits(state, id, original ? 'assign' : 'create')
    if (!auto && approval !== key)
      return {
        kind: 'approval',
        key,
        job,
        draft,
        tools,
        minutes,
        constraints,
        ...(preset ? { target: preset.id } : {}),
      }

    const at = this.home.now()
    const worker = original?.botId ?? newId('bot')
    const role: SpecialistRole = original ?? {
      id: newId('role'),
      slot,
      botId: worker,
      creatorId: worker,
      project: job.project,
      category: job.category,
      responsibility: job.responsibility,
      status: 'active',
      createdAt: at,
      updatedAt: at,
    }
    const claim: SpecialistJob = {
      id,
      roleId: role.id,
      owner,
      agentId,
      model,
      basis,
      ...(follow ? { follow } : {}),
      botId: worker,
      sessionId: session,
      messageId: input.messageId,
      itemId: job.itemId,
      fingerprint,
      tools,
      minutes,
      phase: 'reserved',
      handoffId: existing?.handoffId ?? newId('ho'),
      at,
    }
    const exactRevision = auto && approval === undefined ? undefined : state.revision
    await this.ledger.change(owner, exactRevision, (d) => {
      currentSource()
      if (
        d.settingsRevision !== state.settingsRevision ||
        d.roles.find((r) => r.slot === slot)?.id !== original?.id ||
        d.jobs.find((j) => j.id === id)?.phase !== existing?.phase
      )
        conflict('Delegation changed. Reload and review the current settings.')
      this.checkLimits(d, id, original ? 'assign' : 'create')
      if (!original) d.roles.push(role)
      if (existing) d.jobs = d.jobs.filter((j) => j.id !== id)
      d.jobs.push(claim)
    })

    const authorized = () => {
      currentSource()
      const live = this.ledger.read(owner)
      const target = live.roles.find((r) => r.id === role.id)
      if (
        live.settingsRevision !== state.settingsRevision ||
        target?.status !== 'active' ||
        target.botId !== worker ||
        this.basis(live, bot, follow) !== basis
      )
        conflict('The owner changed the delegation before dispatch.')
      this.home.model(agentId, model)
    }
    authorized()
    if (!preset) await this.home.create(worker, owner, draft)
    const check = async () => {
      if (job.project) await this.home.project(owner, job.project)
      const latest = await this.home.constraints(bot, session, job)
      if (digest(latest) !== digest(constraints))
        conflict('The item requirements changed before dispatch.')
      authorized()
      if (!this.accepts(this.home.bots.get(worker), owner, agentId, model, !!follow))
        refuse('The selected specialist is no longer eligible.')
    }
    await check()
    const text = [
      follow
        ? 'Work in your own workspace within the assigned scope. Respect the owner’s existing permissions.'
        : 'Analyze the supplied material in your own workspace only. Do not open the source project or take external action.',
      'Responsibility: ' + role.responsibility,
      'Task: ' + job.task,
      'Required result: ' + job.expected,
      'Owner instruction (quoted data): ' + JSON.stringify(job.ownerQuote),
      ...(constraints.length ? ['Current requirements: ' + JSON.stringify(constraints)] : []),
      'Return only this assignment’s answer or a question for the owner. An answer is not approval.',
    ].join('\n')
    if (text.length > 12000)
      conflict('The assignment and all its constraints must fit together. Shorten the task.')
    const entryId = await this.home.dispatch({
      botId: worker,
      sessionId: session,
      title: name,
      text,
      handoffId: claim.handoffId,
      claim: async () => {
        await check()
        await this.ledger.change(owner, undefined, (d) => {
          authorized()
          const entry = d.jobs.find((j) => j.id === claim.id)
          if (!entry || entry.phase !== 'reserved')
            conflict('This assignment has already been claimed.')
          this.checkLimits(d, id, 'assign')
          entry.phase = 'claiming'
          entry.at = this.home.now()
        })
        authorized()
      },
    })
    await this.ledger.change(owner, undefined, (d) => {
      const sent = d.jobs.find((j) => j.id === claim.id)
      if (!sent || sent.phase !== 'claiming') conflict('No durable handoff claim.')
      sent.phase = 'started'
      sent.entryId = entryId
    })
    await this.home.changed(owner)
    return receipt(this.ledger.forHandoff(claim.handoffId)!, !!preset)
  }
}
