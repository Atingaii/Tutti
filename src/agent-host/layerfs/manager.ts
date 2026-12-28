import { randomUUID } from 'node:crypto'
import { sortKeys } from '@shared/sort-keys'
import type { SessionSummary } from '@shared/agent-host'
import type {
  LayerFork,
  LayerMutation,
  LayerOperation,
  LayerReason,
  LayerStart,
} from '@shared/layerfs'
import type { SessionRecord } from '../storage'
import type { Sends } from '../sends'
import { LayerRuntime, actualMount } from './environment'
import { layerReason, LayerError, requireLayer } from './failure'
import { LayerIndex, type Binding, type LayerAction } from './index'
import { bindWorkspace, LayerRoots, viewOf } from './roots'
import { digest, SeedPool } from './seed'

type Intent = LayerFork | LayerStart
export interface LayerHooks {
  project: (path: string) => boolean
  busy: (id: string) => boolean
  quiesce: (binding: Binding, mode: 'inspect' | 'save' | 'close') => Promise<void>
  changed: (id: string) => void
  session: (id: string) => SessionSummary | undefined
  forkAllowed?: (fork: LayerFork, owner: string) => boolean
  checkpoint?: (binding: Binding) => void
}
type Action = LayerMutation & { expectedCommit?: string; token?: string; enabled?: boolean }
function id(prefix: string) {
  return prefix + '-' + randomUUID().replaceAll('-', '')
}

export class LayerManager {
  readonly index: LayerIndex
  readonly roots: LayerRoots
  readonly runtime: LayerRuntime
  private pool?: SeedPool
  private readonly queues = new Map<string, Promise<unknown>>()
  private readonly batch = new Map<
    string,
    { turn?: string; tools: Set<string>; active: Set<string>; mixed: boolean }
  >()

  private stopping = false
  constructor(
    data: string,
    private readonly env: () => NodeJS.ProcessEnv,
    private readonly hooks: LayerHooks,
  ) {
    this.index = new LayerIndex(data, () => {
      for (const b of this.index.bindings.values()) this.block(b, 'index')
    })
    this.runtime = new LayerRuntime(data, env)
    this.roots = new LayerRoots(this.runtime.root, this.index, (b) => {
      this.block(b, 'mount')
      this.index.defer()
    })
  }
  get enabled() {
    return !this.stopping && this.env().TUTTI_LAYERFS === '1'
  }
  get visible() {
    return this.enabled || this.index.present
  }
  async load(record: (id: string) => SessionRecord | undefined, legacy: Iterable<string>) {
    this.index.records(() => this.index.sessionRows(record))
    const saved = await this.index.load(legacy)
    const recorded = new Set(saved.map((row) => row.id))
    for (const row of saved) {
      const b = this.index.binding(row.id)
      requireLayer(b, 'index')
      bindWorkspace(row, b)
    }
    for (const b of this.index.bindings.values()) {
      if (b.cancel && (b.stage !== 'cancelled' || recorded.has(b.sessionId))) {
        this.settleCancellation(b, recorded.has(b.sessionId))
        this.index.defer()
      }
      if (b.stage === 'dispatching') {
        b.stage = 'uncertain'
        b.reason = 'dispatch'
        this.index.defer()
      }
      if (b.phase !== 'suspended' && b.phase !== 'broken') {
        b.phase = 'reconciling'
        b.changed = 'unknown'
      }
    }
    return saved
  }
  recover() {
    // Never delay the legacy session list on a CLI call.
    void (async () => {
      for (const b of this.index.bindings.values()) {
        if (this.stopping) return
        if (b.phase !== 'reconciling') continue
        await this.serial(b, () => this.reconcile(b)).catch(async (error: unknown) => {
          this.block(b, layerReason(error, 'mount'))
          await this.index.commit().catch(() => {})
        })
      }
    })()
  }
  private async reconcile(b: Binding) {
    await this.runtime.ensure()
    requireLayer(this.hooks.project(b.source.path) && !b.retired, 'denied')
    requireLayer(b.mount && b.project && b.last, 'mount')
    const source = await this.runtime.git.source(b.source.path)
    requireLayer(source.repoKey === b.source.repoKey, 'repository')
    const cli = this.runtime.cli
    requireLayer((await actualMount(b.mount.path)) === b.mount.identity, 'mount')
    await cli.verifyMount(b.project, b.mount)
    const head = await cli.head(b.project, b.branch)
    if (b.saving && head !== b.last) {
      await this.confirm(b, head)
    } else {
      requireLayer(head === b.last, 'conflict')
      // No evidence of a receipt. Do not repeat an interrupted write.
      requireLayer(!b.saving, 'unknown')
    }
    await this.inspect(b)
    if (b.opening) {
      // An interrupted resume can be recognized by the persisted mount and the saved Git tip.
      requireLayer(
        b.opening.name === b.mount.handle.slice(5) &&
          b.opening.commit === b.last &&
          b.opening.head === b.gitHead &&
          b.checkpoints.at(-1)?.commit === b.last,
        'unknown',
      )
      delete b.opening
    }
    requireLayer(b.checkpoints.length, 'history')
    if (b.stage === 'reserved') b.stage = 'mounted'
    if (b.stage === 'mounted' && this.hooks.session(b.sessionId)) b.stage = 'sessionSaved'
    for (const action of b.actions) {
      if (action.complete || action.failed) continue
      if (action.kind === 'save' && action.checkpointed) action.complete = true
      if (action.kind === 'resume' && action.generation + 1 === b.generation) action.complete = true
      if (!action.complete && action.ref && action.tip) {
        // An interrupted fetch can leave objects without a review ref. Never publish
        // from a journal entry. A new preview must use a new, unoccupied name.
        try {
          await this.checkReview(b, action.ref, action.tip)
        } catch (error) {
          if (layerReason(error) !== 'stale') throw error
          action.failed = 'stale'
          continue
        }
        action.complete = true
        b.delivered = action.ref
      }
    }
    await this.ready(b)
    if (b.cancel && !b.changed && !this.hooks.busy(b.sessionId)) await this.park(b)
  }
  private settleCancellation(b: Binding, saved: boolean) {
    if (saved) {
      // The harness may already have made a session. Keep its history without auto-sending.
      delete b.cancel
      b.stage = 'uncertain'
      b.reason = 'dispatch'
    } else b.stage = 'cancelled'
  }
  private async serial<T>(b: Binding, task: () => Promise<T>): Promise<T> {
    const key = b.bindingId
    const run = (this.queues.get(key) ?? Promise.resolve())
      .catch(() => {})
      .then(async () => {
        requireLayer(!this.stopping && !this.index.broken, 'index')
        return task()
      })
    this.queues.set(key, run)
    try {
      return await run
    } finally {
      if (this.queues.get(key) === run) this.queues.delete(key)
    }
  }
  private notify(b: Binding) {
    this.roots.publish(b)
    this.hooks.changed(b.sessionId)
  }
  private block(b: Binding, reason: LayerReason) {
    b.reason = reason
    b.changed = 'unknown'
    b.phase = reason === 'mount' || reason === 'index' ? 'broken' : 'blocked'
    this.notify(b)
  }
  private clearIssue(b: Binding) {
    // A successful disk check cannot confirm delivery of a prompt.
    if (b.stage === 'uncertain') b.reason = 'dispatch'
    else delete b.reason
  }
  private async ready(b: Binding) {
    requireLayer(b.mount && !b.opening && !b.saving, 'mount')
    b.phase = 'ready'
    this.clearIssue(b)
    await this.index.commit()
    this.notify(b)
  }
  private async inspect(b: Binding) {
    requireLayer(b.mount && b.project && b.last === b.mount.commit, 'mount')
    const { dirty } = await this.runtime.check(b.project, b.mount)
    const state = await this.runtime.git.status(b.mount.path)
    requireLayer(state.branch === b.gitBranch, 'base')
    b.gitHead = state.head
    b.gitDirty = state.dirty
    b.changed = dirty
    return state.head
  }
  async capabilities(params: { verify?: boolean; projectPath?: string; baseBranch?: string }) {
    const { projectPath, baseBranch, verify } = params
    if (projectPath) requireLayer(this.hooks.project(projectPath), 'repository')
    if (this.index.broken)
      return { protocol: 1 as const, enabled: false, verified: false, reason: 'index' as const }
    if (verify && this.enabled && process.platform === 'linux' && process.getuid?.())
      await this.index.own()
    return this.runtime.capabilities(this.enabled, verify === true, projectPath, baseBranch)
  }
  private existing(owner: string, intent: string) {
    return [...this.index.bindings.values()].find(
      (b) => (b.creator ?? b.owner) === owner && b.intentId === intent,
    )
  }
  operation(actor: string, intent: string): LayerOperation | null {
    requireLayer(!this.index.broken, 'index')
    const owner = digest(this.index.host, actor)
    if (this.index.isCancelled(owner, intent)) return { intentId: intent, stage: 'cancelled' }
    const b = this.existing(owner, intent)
    if (!b) return null
    return { intentId: intent, sessionId: b.sessionId, stage: b.stage, reason: b.reason }
  }
  async receipt(actor: string, intent: string) {
    const operation = this.operation(actor, intent)
    if (!operation) return null
    // The stage can advance again during the write. Only return the snapshot behind this barrier.
    await this.index.flush()
    requireLayer(!this.index.broken, 'index')
    return operation
  }
  async cancel(actor: string, intent: string) {
    if (this.enabled) await this.index.own()
    const owner = digest(this.index.host, actor)
    const b = this.existing(owner, intent)
    if (!b) {
      if (!this.enabled) return this.operation(actor, intent)
      await this.index.cancelUnreserved(owner, intent)
      return this.operation(actor, intent)
    }
    if (b.stage === 'cancelled') return this.receipt(actor, intent)
    requireLayer(b.stage === 'mounted' || b.stage === 'reserved', 'dispatch')
    b.cancel = true
    await this.index.commit()
    await this.serial(b, async () => {
      if (
        b.cancel &&
        (b.stage === 'mounted' || b.stage === 'reserved' || b.stage === 'cancelled')
      ) {
        this.settleCancellation(b, !!this.hooks.session(b.sessionId))
        if (b.cancel && b.phase === 'ready' && !this.hooks.busy(b.sessionId) && !b.changed)
          await this.park(b)
        await this.index.commit()
        if (!b.cancel) this.notify(b)
      }
    })
    return this.operation(actor, intent)
  }
  private checkStart(b: Binding, p: Intent) {
    requireLayer(
      !b.cancel && !this.stopping && !this.index.isCancelled(b.creator ?? b.owner, b.intentId),
      'cancelled',
    )
    requireLayer(this.enabled && this.runtime.verified, 'unverified')
    requireLayer(this.hooks.project(p.projectPath), 'repository')
    if ('sessionId' in p) {
      const parent = this.index.bindings.get(p.sessionId)
      requireLayer(
        parent &&
          parent.source.path === p.projectPath &&
          parent.source.oid === p.baseOid &&
          parent.checkpoints.some((c) => c.commit === p.checkpoint) &&
          !parent.retired &&
          (p.grantId ? this.hooks.forkAllowed?.(p, b.owner) : parent.owner === b.owner),
        'denied',
      )
    }
  }
  async create(
    params: Intent,
    actor: string,
    sendId: string,
    sends: Sends,
    start: (b: Binding) => Promise<SessionSummary>,
    viewer = actor,
  ) {
    requireLayer(
      this.hooks.project(params.projectPath) && this.runtime.accepts(params.projectPath),
      'repository',
    )
    requireLayer(this.enabled && this.runtime.verified, 'unverified')
    await this.index.own()
    const creator = digest(this.index.host, actor)
    const owner = viewer === actor ? creator : digest(this.index.host, viewer)
    const request = digest(creator, sendId)
    requireLayer(!this.index.isCancelled(creator, params.intentId), 'cancelled')
    const fingerprint = digest(creator, sortKeys(params))
    const prior = this.existing(creator, params.intentId)
    if (prior)
      requireLayer(prior.request === request && prior.fingerprint === fingerprint, 'conflict')
    const again = (answer: string | null) => {
      const b = this.existing(creator, params.intentId)
      requireLayer(
        b &&
          b.sessionId === answer &&
          b.request === request &&
          b.fingerprint === fingerprint &&
          !b.cancel,
        'conflict',
      )
      this.checkStart(b, params)
      const value = this.hooks.session(b.sessionId)
      requireLayer(value, b.reason ?? 'dispatch')
      return value
    }
    if (prior && this.hooks.session(prior.sessionId)) return again(prior.sessionId)
    return sends.onceFor(
      'sessionId' in params ? 'layerfs.fork' : 'sessions.createLayerfs',
      sendId,
      async () => {
        const before = this.existing(creator, params.intentId)
        if (before) return again(before.sessionId)
        await this.runtime.ensure()
        await this.runtime.checkCapacity()
        const current = await this.runtime.git.source(params.projectPath, params.baseBranch)
        const parent = 'sessionId' in params ? this.index.bindings.get(params.sessionId) : undefined
        const source = parent?.source ?? current
        requireLayer(source.oid === params.baseOid && source.repoKey === current.repoKey, 'base')
        const bindingId = randomUUID()
        const b: Binding = {
          bindingId,
          owner,
          ...(creator === owner ? {} : { creator }),
          request,
          fingerprint,
          source,
          sessionId: randomUUID(),
          intentId: params.intentId,
          agentId: params.agentId,
          stage: 'reserved',
          phase: 'preparing',
          generation: 0,
          changed: 'unknown',
          branch: 's-' + bindingId.replaceAll('-', ''),
          gitBranch: 'tutti/' + bindingId,
          checkpoints: [],
          actions: [],
          ...('sessionId' in params
            ? { parent: { sessionId: params.sessionId, commit: params.checkpoint } }
            : {}),
        }
        this.checkStart(b, params)
        requireLayer(
          !this.existing(creator, params.intentId) &&
            ![...this.index.bindings.values()].some((other) => other.request === request),
          'conflict',
        )
        this.index.bindings.set(b.sessionId, b)
        await this.index.commit()
        return this.serial(b, async () => {
          try {
            await this.provision(b, params, parent)
            this.checkStart(b, params)
            const result = await start(b)
            await this.sessionSaved(b.sessionId)
            return result
          } catch (error) {
            if (b.stage === 'dispatching') b.stage = 'uncertain'
            if (b.cancel) this.settleCancellation(b, !!this.hooks.session(b.sessionId))
            if (b.phase !== 'ready') this.block(b, layerReason(error))
            else if (!this.hooks.session(b.sessionId)) {
              b.reason = layerReason(error, 'dispatch')
              if (!b.changed) await this.park(b)
            }
            await this.index.commit()
            if (b.stage === 'uncertain') this.notify(b)
            throw error
          }
        })
      },
      again,
      (value) => value.id,
      undefined,
      fingerprint,
    )
  }
  private async provision(b: Binding, params: Intent, parent?: Binding) {
    const { cli, git, staging } = this.runtime
    let head = b.source.oid
    if (parent && b.parent) {
      const cp = parent.checkpoints.find((c) => c.commit === b.parent?.commit)
      requireLayer(cp && parent.project && parent.seedKey, 'history')
      b.seedKey = parent.seedKey
      b.project = parent.project
      b.base = cp.commit
      head = cp.gitHead
    } else {
      this.pool ??= new SeedPool(
        this.index.host,
        staging,
        (key) => this.index.seeds.get(key),
        async (seed) => {
          this.index.seeds.set(seed.key, seed)
          await this.index.commit()
        },
      )
      const seed = await this.pool.prepare(git, cli, b.source)
      b.seedKey = seed.key
      b.project = seed.project
      b.base = seed.base
    }
    b.last = b.base
    await this.index.commit()
    this.checkStart(b, params)
    await cli.as('tutti-' + b.bindingId).fork(b.project, b.branch, parent?.branch ?? 'main', b.base)
    requireLayer((await cli.head(b.project, b.branch)) === b.base, 'conflict')
    this.checkStart(b, params)
    await this.open(b, head, true)
    b.stage = 'mounted'
    await this.ready(b)
  }
  private async open(b: Binding, head: string, creating = false) {
    requireLayer(b.project && b.last && !b.mount && !b.opening, 'mount')
    const name = id('m')
    b.phase = 'mounting'
    b.generation++
    b.opening = { name, commit: b.last, head }
    await this.index.commit()
    const cli = this.runtime.cli.as('tutti-' + b.bindingId)
    const mount = await this.runtime.mount(cli, b.project, b.branch, b.last, name)
    b.mount = mount
    await this.index.commit()
    if (creating) {
      await this.runtime.git.startBranch(mount.path, b.gitBranch, head)
      // The seed has stat data from another filesystem. Refresh it once on a new clean
      // branch so read-only status checks need not read every blob over FUSE.
      if (!b.parent) await this.runtime.git.run(mount.path, ['update-index', '--refresh'])
    }
    const actual = await this.inspect(b)
    requireLayer(actual === head, 'base')
    delete b.opening
    if (creating) await this.checkpoint(b, actual)
    requireLayer(b.last === mount.commit && b.checkpoints.length > 0, 'history')
  }
  async sessionSaved(sessionId: string) {
    const b = this.index.bindings.get(sessionId)
    if (!b || b.stage !== 'mounted') return
    requireLayer(!b.cancel, 'cancelled')
    b.stage = 'sessionSaved'
    await this.index.commit()
  }
  async dispatch(sessionId: string) {
    const b = this.index.bindings.get(sessionId)
    if (!b) return
    await this.sessionSaved(sessionId)
    requireLayer(!b.cancel && b.phase === 'ready' && !this.index.broken, 'mount')
    if (b.stage === 'accepted' || b.stage === 'reviewed') return
    requireLayer(b.stage === 'sessionSaved', 'dispatch')
    b.stage = 'dispatching'
    await this.index.commit()
    return true
  }
  async unsent(sessionId: string) {
    const b = this.index.bindings.get(sessionId)
    if (!b || b.stage !== 'dispatching') return
    b.stage = 'sessionSaved'
    await this.index.commit()
  }
  accepted(sessionId: string) {
    const b = this.index.bindings.get(sessionId)
    if (!b || b.stage !== 'dispatching') return
    b.stage = 'accepted'
    void this.index.commit().catch(() => {})
  }
  uncertain(sessionId: string) {
    const b = this.index.bindings.get(sessionId)
    if (!b || b.stage !== 'dispatching') return
    b.stage = 'uncertain'
    b.reason = 'dispatch'
    void this.index.commit().catch(() => {})
    this.notify(b)
  }

  private async confirm(b: Binding, commit: string) {
    const attempt = b.saving
    requireLayer(b.project && b.mount && attempt, 'index')
    const cli = this.runtime.cli
    requireLayer((await cli.head(b.project, b.branch)) === commit, 'conflict')
    if (commit !== attempt.expected) {
      const receipt = await cli.receipt(b.project, commit)
      requireLayer(
        receipt.branch === b.branch &&
          receipt.parent === attempt.expected &&
          receipt.caller === attempt.label &&
          receipt.message === attempt.label,
        'conflict',
      )
      const { attribution, turnId, toolCallIds } = attempt
      b.checkpoints.push({
        seq: ++this.index.seq,
        commit,
        parent: attempt.expected,
        gitHead: attempt.head,
        savedAt: Date.now(),
        attribution,
        turnId,
        toolCallIds,
      })
      b.last = commit
      b.mount.commit = commit
    }
    if (attempt.operationId) {
      const entry = b.actions.find((a) => a.id === attempt.operationId)
      requireLayer(entry, 'index')
      if (entry.kind === 'save') entry.checkpointed = true
    }
    delete b.saving
    this.batch.delete(b.sessionId)
    await this.index.commit()
    if (commit !== attempt.expected) this.hooks.checkpoint?.(b)
  }
  // Both callers have just inspected the binding under its queue. Recheck after saving,
  // including the Git tip, before the workspace becomes available again.
  private async checkpoint(b: Binding, head: string, operationId?: string) {
    requireLayer(b.mount && b.project && b.last && !b.saving, 'mount')
    requireLayer(b.gitHead === head, 'stale')
    const expected = b.last
    const label = 'tutti-' + randomUUID()
    const batch = this.batch.get(b.sessionId)
    b.saving = {
      operationId,
      label,
      expected,
      head,
      attribution: batch?.mixed ? 'mixed' : batch?.turn ? 'session-batch' : 'unknown',
      turnId: batch?.turn,
      toolCallIds: batch ? [...batch.tools].slice(0, 32) : undefined,
    }
    await this.index.commit()
    try {
      const commit = await this.runtime.cli
        .as(label)
        .save(b.mount.handle, b.branch, expected, label)
      await this.confirm(b, commit)
    } catch (error) {
      const reason = layerReason(error)
      if (reason === 'busy' || reason === 'dirty' || reason === 'space') {
        // A reported refusal is retryable only after checking that the workspace did not move.
        await this.runtime.check(b.project, b.mount)
        delete b.saving
        await this.index.commit()
        throw error
      }
      if (reason !== 'unknown') throw error
      const live = await this.runtime.cli.head(b.project, b.branch)
      requireLayer(live !== expected, 'unknown')
      await this.confirm(b, live)
    }
    await this.inspect(b)
    requireLayer(b.gitHead === head, 'stale')
  }
  private async drain(b: Binding, closing: boolean) {
    requireLayer(!this.writing(b), 'busy')
    requireLayer(b.phase === 'ready' && b.mount, 'mount')
    b.phase = closing ? 'draining' : 'saving'
    this.notify(b)
    await this.index.commit()
    await this.hooks.quiesce(b, closing ? 'close' : 'save')
    requireLayer(!this.writing(b), 'busy')
    return this.inspect(b)
  }
  private async park(b: Binding) {
    try {
      await this.suspend(b)
    } catch (error) {
      this.block(b, layerReason(error))
    }
  }
  private async suspend(b: Binding, entry?: LayerAction) {
    await this.drain(b, true)
    requireLayer(!b.changed && !b.saving, 'dirty')
    requireLayer(b.project && b.mount, 'mount')
    await this.runtime.unmount(b.project, b.mount)
    delete b.mount
    b.phase = 'suspended'
    if (entry) {
      entry.complete = true
      this.clearIssue(b)
    }
    await this.index.commit()
    this.notify(b)
  }
  private async resume(b: Binding, entry: LayerAction) {
    requireLayer(b.phase === 'suspended' && !b.mount && b.last && b.project, 'mount')
    await this.runtime.ensure()
    requireLayer(
      (await this.runtime.git.source(b.source.path)).repoKey === b.source.repoKey,
      'repository',
    )
    requireLayer((await this.runtime.cli.head(b.project, b.branch)) === b.last, 'conflict')
    const latest = b.checkpoints.at(-1)
    requireLayer(latest && latest.commit === b.last, 'history')
    await this.open(b, latest.gitHead)
    entry.complete = true
    await this.ready(b)
  }
  private deliveryInput(b: Binding, actor: string) {
    requireLayer(b.mount, 'mount')
    return {
      owner: actor,
      binding: b.bindingId,
      generation: b.generation,
      target: b.mount.path,
      branch: b.gitBranch,
      source: b.source,
    }
  }
  private get(sessionId: string) {
    const b = this.index.bindings.get(sessionId)
    requireLayer(b && !b.retired && this.hooks.project(b.source.path), 'denied')
    return b
  }
  async preview(sessionId: string, generation: number, actor: string) {
    const b = this.get(sessionId)
    return this.serial(b, async () => {
      requireLayer(generation === b.generation && b.phase === 'ready', 'stale')
      requireLayer(!this.writing(b), 'busy')
      await this.inspect(b)
      return this.runtime.delivery.preview(this.deliveryInput(b, actor))
    })
  }
  async mutate(kind: LayerAction['kind'], params: Action, actor: string, viewer = actor) {
    const b = this.get(params.sessionId)
    const key = digest(kind, sortKeys(params), actor)
    return this.serial(b, async () => {
      requireLayer(!b.retired && this.hooks.project(b.source.path), 'denied')
      const prior = b.actions.find((a) => a.id === params.operationId)
      if (prior) {
        requireLayer(prior.key === key && prior.actor === digest(actor), 'conflict')
        requireLayer(prior.complete, prior.failed ?? 'unknown')
        if (kind === 'deliver') {
          requireLayer(prior.ref && prior.tip && b.delivered === prior.ref, 'stale')
          await this.runtime.ensure()
          await this.checkReview(b, prior.ref, prior.tip)
        }
        return viewOf(b)
      }
      requireLayer(params.generation === b.generation, 'stale')
      if (kind === 'reviewDispatch') {
        requireLayer(b.owner === digest(this.index.host, viewer), 'denied')
        requireLayer(b.stage === 'uncertain', 'dispatch')
        requireLayer(!this.hooks.busy(b.sessionId), 'busy')
      }
      requireLayer(!b.cancel, 'cancelled')
      if (kind === 'save') requireLayer(params.expectedCommit === b.last, 'stale')
      const entry: LayerAction = {
        id: params.operationId,
        key,
        kind,
        actor: digest(actor),
        generation: params.generation,
      }
      b.actions.push(entry)
      await this.index.commit()
      try {
        if (kind === 'reviewDispatch') {
          b.stage = 'reviewed'
          if (b.reason === 'dispatch') delete b.reason
        } else if (kind === 'autoSave') {
          requireLayer(
            params.enabled !== undefined && (!params.enabled || this.enabled),
            'disabled',
          )
          b.autoSave = params.enabled
        } else if (kind === 'resume') {
          await this.resume(b, entry)
        } else if (kind === 'archive' || kind === 'suspend') {
          if (b.phase !== 'suspended') await this.suspend(b, entry)
        } else {
          const head = await this.drain(b, false)
          const input = this.deliveryInput(b, actor)
          const delivery = this.runtime.delivery
          const candidate = kind === 'deliver' ? delivery.claim(input, params.token ?? '') : null
          await this.checkpoint(b, head, entry.id)
          if (candidate) {
            requireLayer(!b.changed && b.gitHead === candidate.tip && !b.gitDirty, 'dirty')
            await delivery.publish(input, candidate, async () => {
              requireLayer(
                !this.stopping &&
                  this.hooks.project(b.source.path) &&
                  !this.hooks.busy(b.sessionId),
                'denied',
              )
              entry.ref = candidate.branch
              entry.tip = candidate.tip
              await this.index.commit()
            })
            b.delivered = candidate.branch
            await this.inspect(b)
          }
          await this.ready(b)
        }
        entry.complete = true
        await this.index.commit()
        this.notify(b)
        return viewOf(b)
      } catch (error) {
        const reason = layerReason(error)
        if (entry.ref && entry.ref !== b.delivered && reason === 'stale' && !entry.complete) {
          // A rejected Git transaction did not publish this operation.
          delete entry.ref
          delete entry.tip
        }
        if (
          !b.saving &&
          !b.opening &&
          !entry.ref &&
          !entry.complete &&
          reason !== 'unknown' &&
          reason !== 'index'
        )
          entry.failed = reason
        if (
          b.phase !== 'suspended' &&
          (b.saving ||
            b.opening ||
            entry.ref ||
            reason === 'mount' ||
            reason === 'index' ||
            reason === 'unknown')
        ) {
          this.block(b, reason)
        } else if (b.phase === 'saving' || b.phase === 'draining') {
          b.phase = 'ready'
          b.reason = reason
          this.notify(b)
        }
        await this.index.commit()
        throw new LayerError(reason)
      }
    })
  }
  history(sessionId: string, before?: string) {
    const b = this.get(sessionId)
    const end = before ? b.checkpoints.findIndex((c) => c.commit === before) : b.checkpoints.length
    requireLayer(end >= 0, 'history')
    const start = Math.max(0, end - 40)
    const items = b.checkpoints
      .slice(start, end)
      .reverse()
      .map(({ commit, parent, gitHead, savedAt }) => ({ commit, parent, gitHead, savedAt }))
    return { items, ...(start ? { next: items.at(-1)?.commit } : {}) }
  }
  async status(sessionId: string) {
    const b = this.get(sessionId)
    return this.serial(b, async () => {
      if (b.phase === 'ready') {
        try {
          await this.runtime.ensure()
          await this.inspect(b)
          if (b.reason !== 'busy' || !(await this.stillBusy(b))) this.clearIssue(b)
          this.index.defer()
        } catch (error) {
          const reason = layerReason(error)
          if (reason === 'busy') {
            b.changed = 'unknown'
            b.reason = reason
          } else this.block(b, reason)
          await this.index.commit()
        }
        this.notify(b)
      } else if (b.mount && b.phase === 'blocked' && !this.index.broken) {
        await this.reconcile(b).catch(async (error: unknown) => {
          this.block(b, layerReason(error))
          await this.index.commit()
        })
      }
      return viewOf(b)
    })
  }
  private writing(b: Binding) {
    return this.hooks.busy(b.sessionId) || this.roots.busy(b)
  }
  private async stillBusy(b: Binding) {
    if (this.writing(b)) return true
    // A clean Git or filesystem check says nothing about an open terminal.
    try {
      await this.hooks.quiesce(b, 'inspect')
    } catch (error) {
      if (layerReason(error) === 'busy') return true
      throw error
    }
    return this.writing(b)
  }
  async archive(sessionId: string) {
    const b = this.index.bindings.get(sessionId)
    if (b && b.phase !== 'suspended')
      await this.mutate(
        'archive',
        { sessionId, generation: b.generation, operationId: randomUUID() },
        'archive',
      )
  }
  private async checkReview(b: Binding, branch: string, tip: string) {
    const delivered = await this.runtime.git
      .source(b.source.path, branch)
      .catch((error: unknown) => {
        requireLayer(layerReason(error) !== 'base', 'stale')
        throw error
      })
    requireLayer(delivered.repoKey === b.source.repoKey, 'repository')
    requireLayer(delivered.oid === tip, 'stale')
  }
  async retire(sessionId: string) {
    const b = this.index.bindings.get(sessionId)
    if (!b) return
    await this.serial(b, async () => {
      requireLayer(
        !b.cancel && !b.retired && b.stage !== 'uncertain' && this.hooks.project(b.source.path),
        'denied',
      )
      await this.runtime.ensure()
      if (b.phase === 'ready') await this.inspect(b)
      requireLayer(
        (b.phase === 'suspended' || b.phase === 'ready') &&
          b.delivered &&
          !b.gitDirty &&
          !b.changed &&
          b.gitHead &&
          b.actions.some((a) => a.complete && a.ref === b.delivered && a.tip === b.gitHead),
        'dirty',
      )
      const tip = b.gitHead
      await this.checkReview(b, b.delivered, tip)
      if (b.phase !== 'suspended') {
        await this.park(b)
        await this.checkReview(b, b.delivered, tip)
      }
      requireLayer(
        b.phase === 'suspended' && b.gitHead === tip && !b.gitDirty && !b.changed,
        b.reason ?? 'dirty',
      )
      b.retired = true
      await this.index.commit()
    })
  }
  tool(sessionId: string, turn: string | undefined, tool: string, started: boolean) {
    const b = this.index.binding(sessionId)
    if (!b) return
    const key = b.sessionId
    let batch = this.batch.get(key)
    if (!batch) {
      batch = { turn, tools: new Set(), active: new Set(), mixed: false }
      this.batch.set(key, batch)
    }
    if (batch.turn !== turn || sessionId !== key || batch.tools.size >= 32) batch.mixed = true
    if (started) {
      if (batch.active.size) batch.mixed = true
      batch.active.add(tool)
      if (batch.tools.size < 32) batch.tools.add(tool)
      b.changed = 'unknown'
    } else batch.active.delete(tool)
  }
  externalWrite(b: Binding) {
    const tracking = this.batch.get(b.sessionId)
    if (tracking) tracking.mixed = true
    else this.batch.set(b.sessionId, { tools: new Set(), active: new Set(), mixed: true })
    b.changed = 'unknown'
  }
  turnEnded(sessionId: string) {
    const b = this.index.bindings.get(sessionId)
    if (!b || b.phase !== 'ready' || this.stopping) return
    const batch = this.batch.get(sessionId)
    if (batch?.active.size) batch.mixed = true
    if (b.autoSave && b.last && !batch?.active.size && this.enabled) {
      void this.mutate(
        'save',
        { sessionId, expectedCommit: b.last, generation: b.generation, operationId: randomUUID() },
        'after-turn',
      ).catch(() => {
        b.changed = 'unknown'
        this.notify(b)
      })
    } else void this.status(sessionId).catch(() => {})
  }
  async close() {
    this.stopping = true
    await Promise.allSettled(this.queues.values())
    this.runtime.close()
    await this.index.close()
  }
}
