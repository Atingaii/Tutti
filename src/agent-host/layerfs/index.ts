import { randomUUID } from 'node:crypto'
import { chmod, lstat, mkdir, open, readFile, realpath, rename, rm } from 'node:fs/promises'
import { createServer, type Server } from 'node:net'
import { isAbsolute, join } from 'node:path'
import { LAYER_REASONS, type LayerReason } from '@shared/layerfs'
import type {
  LayerAttribution,
  LayerCheckpoint,
  LayerGrant,
  LayerOperation,
  LayerReservation,
  LayerPhase,
  LayerSubscription,
} from '@shared/layerfs'
import { parseSessionsFile, writeFileAtomic, type SessionRecord } from '../storage'
import type { Mounted } from './environment'
import { layerId, isCommit, isOid, isRow, LayerError, layerReason, requireLayer } from './failure'
import { shareable } from './paths'
import { digest, exists, type Seed, type Source } from './seed'

export interface Checkpoint extends LayerCheckpoint {
  seq: number
  attribution: LayerAttribution
  turnId?: string
  toolCallIds?: string[]
}

const actions = [
  'save',
  'suspend',
  'resume',
  'deliver',
  'autoSave',
  'archive',
  'reviewDispatch',
] as const
export interface LayerAction {
  id: string
  key: string
  kind: (typeof actions)[number]
  actor: string
  generation: number
  complete?: true
  failed?: LayerReason
  checkpointed?: true
  ref?: string
  tip?: string
}

export interface Binding extends LayerReservation {
  bindingId: string
  owner: string
  /** Present when multiple independently authenticated browsers can view this workspace. */
  creator?: string
  request: string
  fingerprint: string
  source: Source
  agentId: string
  phase: LayerPhase
  generation: number
  gitBranch: string
  branch: string
  seedKey?: string
  base?: string
  project?: string
  last?: string
  mount?: Mounted
  parent?: { sessionId: string; commit: string }
  opening?: { name: string; commit: string; head: string }
  saving?: {
    operationId?: string
    label: string
    expected: string
    head: string
    attribution: LayerAttribution
    turnId?: string
    toolCallIds?: string[]
  }
  checkpoints: Checkpoint[]
  actions: LayerAction[]
  changed: boolean | 'unknown'
  gitDirty?: boolean | 'unknown'
  gitHead?: string
  autoSave?: boolean
  delivered?: string
  cancel?: boolean
  retired?: boolean
}

export interface GrantRecord extends LayerGrant {
  since: number
  anchor: string
  owner: string
  itemId?: string
}

export interface Subscription extends LayerSubscription {
  ack: number
  created: number
}

interface Contents {
  schema: 1
  host: string
  seeds: Seed[]
  bindings: Binding[]
  sessions: SessionRecord[]
  seq: number
  accessRevision: number
  grants: GrantRecord[]
  subscriptions: Subscription[]
  cancelled?: string[]
}

const maxBytes = 128 * 1024 * 1024
const maxCancellations = 65_536
const hash = (value: unknown) => typeof value === 'string' && /^[a-f0-9]{64}$/.test(value)
const positive = (value: unknown) =>
  typeof value === 'number' && Number.isSafeInteger(value) && value >= 0
const phases: LayerPhase[] = [
  'preparing',
  'mounting',
  'ready',
  'saving',
  'draining',
  'suspended',
  'reconciling',
  'blocked',
  'broken',
]
const stages: LayerOperation['stage'][] = [
  'reserved',
  'mounted',
  'sessionSaved',
  'dispatching',
  'accepted',
  'uncertain',
  'reviewed',
  'cancelled',
]
function valid(value: unknown): asserts value {
  requireLayer(value, 'index')
}

function validate(state: Contents, host: string, views: string, legacy: ReadonlySet<string>) {
  valid(
    state.schema === 1 &&
      state.host === host &&
      positive(state.seq) &&
      positive(state.accessRevision),
  )
  for (const records of [
    state.bindings,
    state.seeds,
    state.grants,
    state.subscriptions,
    state.sessions,
  ])
    valid(Array.isArray(records) && records.every(isRow))
  const cancelled = state.cancelled === undefined ? [] : state.cancelled
  valid(Array.isArray(cancelled) && cancelled.length <= maxCancellations && cancelled.every(hash))
  const cancelledKeys = new Set(cancelled)
  valid(cancelledKeys.size === cancelled.length)
  const seeds = new Set<string>()
  for (const seed of state.seeds) {
    valid(
      hash(seed.key) &&
        !seeds.has(seed.key) &&
        seed.project === 'tutti/p-' + seed.key.slice(0, 30) &&
        hash(seed.repoKey) &&
        isOid(seed.oid) &&
        (seed.base === undefined || isCommit(seed.base)) &&
        (seed.checkout === undefined || (seed.checkout === true && seed.base === undefined)),
    )
    seeds.add(seed.key)
  }
  const owners = new Set<string>(),
    ids = new Set<string>(),
    keys = new Set<string>(),
    requests = new Set<string>(),
    sequences = new Set<number>()
  for (const b of state.bindings) {
    valid(
      layerId(b.bindingId) &&
        layerId(b.sessionId) &&
        !legacy.has(b.sessionId) &&
        !ids.has(b.sessionId) &&
        !keys.has(b.bindingId),
    )
    valid(
      layerId(b.intentId) &&
        hash(b.owner) &&
        (b.creator === undefined || hash(b.creator)) &&
        hash(b.fingerprint) &&
        hash(b.request) &&
        !cancelledKeys.has(digest(b.creator ?? b.owner, b.intentId)) &&
        !owners.has((b.creator ?? b.owner) + b.intentId) &&
        !requests.has(b.request),
    )
    valid(
      phases.includes(b.phase) &&
        stages.includes(b.stage) &&
        (b.autoSave === undefined || typeof b.autoSave === 'boolean') &&
        (b.cancel === undefined ||
          (b.cancel === true &&
            (b.stage === 'reserved' || b.stage === 'mounted' || b.stage === 'cancelled'))) &&
        positive(b.generation) &&
        b.source &&
        isAbsolute(b.source.path) &&
        isOid(b.source.oid) &&
        hash(b.source.repoKey),
    )
    valid(
      b.branch === 's-' + b.bindingId.replaceAll('-', '') &&
        b.gitBranch === 'tutti/' + b.bindingId &&
        typeof b.agentId === 'string',
    )
    const operations = new Set<string>()
    valid(
      Array.isArray(b.actions) &&
        b.actions.every((action) => {
          if (!layerId(action.id) || operations.has(action.id)) return false
          operations.add(action.id)
          return (
            actions.includes(action.kind) &&
            (action.complete === undefined || action.complete === true) &&
            (action.failed === undefined ||
              (!action.complete && LAYER_REASONS.includes(action.failed))) &&
            (action.checkpointed === undefined ||
              (action.checkpointed === true && action.kind === 'save')) &&
            action.generation <= b.generation &&
            (action.tip === undefined || !!action.ref) &&
            hash(action.actor) &&
            hash(action.key) &&
            positive(action.generation) &&
            (action.ref === undefined ||
              (action.kind === 'deliver' &&
                /^tutti-review\/[a-f0-9-]{36}$/.test(action.ref) &&
                isOid(action.tip)))
          )
        }),
    )
    if (b.project !== undefined) {
      const seed = state.seeds.find((s) => s.key === b.seedKey)
      valid(
        seed &&
          seed.base &&
          b.project === seed.project &&
          seed.oid === b.source.oid &&
          seed.repoKey === b.source.repoKey &&
          isCommit(b.base) &&
          isCommit(b.last),
      )
    }
    if (b.parent) valid(layerId(b.parent.sessionId) && isCommit(b.parent.commit))
    if (b.mount) {
      const m = b.mount
      valid(
        b.project &&
          m.branch === b.branch &&
          /^host:m-[a-f0-9]{32}$/.test(m.handle) &&
          m.path === join(views, m.handle.slice(5)) &&
          hash(m.id) &&
          m.commit === b.last &&
          /^\d+:\d+:\d+$/.test(m.identity) &&
          /^\d+:\d+$/.test(m.bottom),
      )
    }
    if (b.phase === 'ready' || b.phase === 'saving' || b.phase === 'draining') valid(b.mount)
    if (b.phase === 'suspended') valid(!b.mount && !b.opening && !b.saving && b.last)
    if (b.opening)
      valid(
        /^m-[a-f0-9]{32}$/.test(b.opening.name) &&
          isCommit(b.opening.commit) &&
          isOid(b.opening.head),
      )
    if (b.saving)
      valid(
        b.mount &&
          b.last === b.saving.expected &&
          (b.saving.operationId === undefined ||
            b.actions.some(
              (a) =>
                a.id === b.saving?.operationId &&
                !a.complete &&
                !a.failed &&
                (a.kind === 'save' || a.kind === 'deliver'),
            )) &&
          isOid(b.saving.head) &&
          /^tutti-[a-f0-9-]{36}$/.test(b.saving.label),
      )
    valid(Array.isArray(b.checkpoints))
    let parent = b.base
    for (const c of b.checkpoints) {
      valid(
        isCommit(c.commit) &&
          isCommit(c.parent) &&
          c.parent === parent &&
          isOid(c.gitHead) &&
          positive(c.seq) &&
          c.seq > 0 &&
          c.seq <= state.seq &&
          !sequences.has(c.seq) &&
          positive(c.savedAt),
      )
      parent = c.commit
      sequences.add(c.seq)
    }
    valid(parent === b.last)
    ids.add(b.sessionId)
    keys.add(b.bindingId)
    owners.add((b.creator ?? b.owner) + b.intentId)
    requests.add(b.request)
  }
  const parsed = parseSessionsFile({ sessions: state.sessions })
  valid(typeof parsed !== 'string' && parsed.sessions.length === state.sessions.length)
  const known = new Set<string>()
  for (const row of parsed.sessions) {
    valid(
      !legacy.has(row.id) &&
        !known.has(row.id) &&
        !row.scratch &&
        !row.worktree &&
        !row.drivePath &&
        !row.bot &&
        !row.task,
    )
    if (row.origin === 'user') valid(!row.parentId && ids.has(row.id))
    else valid(row.origin === 'subagent' && row.parentId)
    known.add(row.id)
  }
  for (const b of state.bindings) {
    if (
      !b.retired &&
      ['accepted', 'sessionSaved', 'dispatching', 'uncertain', 'reviewed'].includes(b.stage)
    )
      valid(known.has(b.sessionId))
  }
  const grants = new Map<string, GrantRecord>()
  for (const grant of state.grants) {
    const source = state.bindings.find((b) => b.sessionId === grant.source)
    valid(
      layerId(grant.id) &&
        !grants.has(grant.id) &&
        source &&
        source.owner === grant.owner &&
        typeof grant.target === 'string' &&
        grant.target.length > 0 &&
        grant.target !== grant.source &&
        typeof grant.details === 'boolean' &&
        typeof grant.fork === 'boolean' &&
        typeof grant.history === 'boolean' &&
        (grant.requestId === undefined
          ? ids.has(grant.target)
          : typeof grant.requestId === 'string' &&
            grant.requestId.length > 0 &&
            !grant.fork &&
            !grant.details) &&
        (grant.itemId === undefined || typeof grant.itemId === 'string') &&
        isCommit(grant.anchor) &&
        (grant.anchor === source.base ||
          source.checkpoints.some((c) => c.commit === grant.anchor)) &&
        positive(grant.since) &&
        grant.since <= state.seq &&
        positive(grant.expiresAt) &&
        Array.isArray(grant.paths) &&
        grant.paths.length > 0 &&
        grant.paths.length <= 24 &&
        grant.paths.every((path) => typeof path === 'string' && shareable(path)),
    )
    grants.set(grant.id, grant)
  }
  const subs = new Set<string>()
  for (const sub of state.subscriptions) {
    const grant = grants.get(sub.grantId)
    valid(
      grant &&
        !grant.requestId &&
        !subs.has(sub.grantId) &&
        positive(sub.ack) &&
        sub.ack <= state.seq &&
        positive(sub.created) &&
        sub.created <= sub.ack &&
        Array.isArray(sub.paths) &&
        sub.paths.length > 0 &&
        sub.paths.length <= 24 &&
        sub.paths.every(
          (p) =>
            typeof p === 'string' &&
            shareable(p) &&
            grant.paths.some((prefix) => p === prefix || p.startsWith(prefix + '/')),
        ),
    )
    subs.add(sub.grantId)
  }
  return parsed.sessions
}

/** Resource transitions use confirmed barriers. Conversation updates can share one deferred write. */
export class LayerIndex {
  readonly bindings = new Map<string, Binding>()
  readonly seeds = new Map<string, Seed>()
  readonly grants = new Map<string, GrantRecord>()
  readonly subscriptions = new Map<string, Subscription>()
  private readonly cancelled = new Set<string>()
  private readonly children = new Map<string, string>()
  private readonly directory: string
  private readonly file: string
  private readonly views: string
  private hostKey = ''
  private lock?: Server
  private locking?: Promise<void>
  private writes: Promise<void> = Promise.resolve()
  private deferred?: ReturnType<typeof setTimeout>
  private queued?: Promise<void>
  private closing?: Promise<void>
  private problem = false
  private sessions: () => SessionRecord[] = () => []
  seq = 0
  accessRevision = 0

  constructor(
    private readonly data: string,
    private readonly failed: () => void = () => {},
  ) {
    this.directory = join(data, 'state')
    this.file = join(this.directory, 'layerfs-sessions.v1.json')
    this.views = join(data, 'layerfs', 'views')
  }

  get host() {
    return this.hostKey
  }
  get broken() {
    return this.problem
  }
  get present() {
    return this.problem || this.bindings.size > 0 || this.seeds.size > 0
  }
  isCancelled(owner: string, intent: string) {
    return this.cancelled.has(digest(owner, intent))
  }
  // A cancel can overtake its create on a reconnect. Never acknowledge it without a durable fence.
  async cancelUnreserved(owner: string, intent: string) {
    const key = digest(owner, intent)
    requireLayer(this.cancelled.has(key) || this.cancelled.size < maxCancellations, 'busy')
    this.cancelled.add(key)
    await this.commit()
  }
  records(source: () => SessionRecord[]) {
    this.sessions = source
  }
  sessionRows(get: (id: string) => SessionRecord | undefined): SessionRecord[] {
    const rows: SessionRecord[] = []
    for (const ids of [this.bindings.keys(), this.children.keys()]) {
      for (const id of ids) {
        // Reservations can predate the first durable session record.
        const row = get(id)
        if (row) rows.push(row)
      }
    }
    return rows
  }
  binding(id: string) {
    return this.bindings.get(this.children.get(id) ?? id)
  }
  terminalRoots(root: string): import('@shared/layerfs-mount').LayerTerminalRoots | undefined {
    if (!this.present) return
    const mounts: Array<{ cwd: string; identity: string }> = []
    const sessions = new Map<string, string | null>()
    for (const b of this.bindings.values()) {
      const mount = b.phase === 'ready' && b.mount && !b.retired ? b.mount : null
      if (mount) mounts.push({ cwd: mount.path, identity: mount.identity })
      sessions.set(b.sessionId, mount?.path ?? null)
    }
    for (const [child, id] of this.children) sessions.set(child, sessions.get(id) ?? null)
    return { root, sessions: [...sessions], mounts }
  }

  registerChild(id: string, parent: string) {
    const b = this.binding(parent)
    if (b) {
      valid(id !== parent && !this.bindings.has(id))
      this.children.set(id, b.sessionId)
    }
  }

  private fault() {
    if (!this.problem) {
      this.problem = true
      this.failed()
    }
  }
  private async acquire(loading: boolean) {
    requireLayer(process.platform === 'linux' && !!process.getuid?.(), 'unsupported')
    const data = await realpath(this.data)
    const stat = await lstat(data)
    this.hostKey = digest('v1', data, process.getuid?.(), stat.dev, stat.ino)
    // An abstract Unix socket is released by the kernel on process death, including SIGKILL.
    const server = createServer((socket) => socket.destroy())
    await new Promise<void>((resolve, reject) => {
      server.once('error', () => reject(new LayerError('busy')))
      server.listen('\0tutti-layerfs-' + this.hostKey, () => resolve())
    })
    this.lock = server
    server.unref()
    if (!loading && (await exists(this.file))) {
      this.fault()
      throw new LayerError('index')
    }
  }
  async own(loading = false) {
    valid(!this.problem && !this.closing)
    if (!this.locking && !this.lock)
      this.locking = this.acquire(loading).finally(() => {
        this.locking = undefined
      })
    await this.locking
    valid(this.lock && !this.problem && !this.closing)
  }
  async load(legacy: Iterable<string>): Promise<SessionRecord[]> {
    try {
      if (!(await exists(this.file))) return []
      await this.own(true)
      const info = await lstat(this.file)
      valid(info.isFile() && info.uid === process.getuid?.() && info.size <= maxBytes)
      const raw: unknown = JSON.parse(await readFile(this.file, 'utf8'))
      valid(isRow(raw) && isRow(raw.contents) && raw.checksum === digest(raw.contents))
      const state = raw.contents as unknown as Contents
      // Only a host with a recovery index needs the legacy ID set for collision checks.
      const sessions = validate(state, this.hostKey, this.views, new Set(legacy))
      for (const b of state.bindings) this.bindings.set(b.sessionId, b)
      const rows = new Map(sessions.map((row) => [row.id, row]))
      for (const row of sessions) {
        let root = row
        const seen = new Set<string>()
        while (root.origin === 'subagent') {
          valid(!seen.has(root.id))
          seen.add(root.id)
          const parent = root.parentId && rows.get(root.parentId)
          valid(parent)
          root = parent
        }
        const b = this.bindings.get(root.id)
        valid(b && b.source.path === root.projectPath && b.agentId === root.agentId)
        if (root !== row) this.registerChild(row.id, root.id)
      }
      for (const seed of state.seeds) this.seeds.set(seed.key, seed)
      for (const grant of state.grants) this.grants.set(grant.id, grant)
      for (const sub of state.subscriptions) this.subscriptions.set(sub.grantId, sub)
      for (const key of state.cancelled ?? []) this.cancelled.add(key)
      this.seq = state.seq
      this.accessRevision = state.accessRevision
      return sessions
    } catch {
      this.bindings.clear()
      this.children.clear()
      this.fault()
      return []
    }
  }
  defer() {
    if (this.closing || this.problem || this.deferred || !this.present) return
    this.deferred = setTimeout(() => {
      this.deferred = undefined
      void this.commit().catch(() => {})
    }, 180)
    this.deferred.unref()
  }
  async commit() {
    clearTimeout(this.deferred)
    this.deferred = undefined
    valid(this.lock && !this.problem && !this.closing)
    // A queued snapshot includes every change up to the instant serialization starts.
    // Later writers need the next barrier, even while the previous file is still syncing.
    if (this.queued) return this.queued
    const write = this.writes.then(async () => {
      this.queued = undefined
      valid(!this.problem)
      const contents: Contents = {
        schema: 1,
        host: this.host,
        bindings: [...this.bindings.values()],
        sessions: this.sessions(),
        seeds: [...this.seeds.values()],
        grants: [...this.grants.values()],
        subscriptions: [...this.subscriptions.values()],
        ...(this.cancelled.size ? { cancelled: [...this.cancelled] } : {}),
        seq: this.seq,
        accessRevision: this.accessRevision,
      }
      const payload = JSON.stringify({ contents, checksum: digest(contents) })
      valid(Buffer.byteLength(payload) <= maxBytes)
      const temp = this.file + '.' + randomUUID()
      await mkdir(this.directory, { recursive: true, mode: 0o700 })
      try {
        await writeFileAtomic(temp, payload)
        await chmod(temp, 0o600)
        await rename(temp, this.file)
        const directory = await open(this.directory, 'r')
        try {
          await directory.sync()
        } finally {
          await directory.close()
        }
      } finally {
        await rm(temp, { force: true }).catch(() => {})
      }
    })
    this.queued = write.catch((error: unknown) => {
      this.fault()
      throw new LayerError(layerReason(error, 'index'))
    })
    this.writes = this.queued.catch(() => {})
    return this.queued
  }
  async flush() {
    if (this.deferred) await this.commit()
    await this.writes
  }
  close(): Promise<void> {
    return (this.closing ??= this.finish())
  }
  private async finish() {
    try {
      await this.flush()
    } finally {
      // A concurrent own() can finish binding the socket after flush has returned.
      await this.locking?.catch(() => {})
      if (this.lock?.listening) await new Promise<void>((done) => this.lock?.close(() => done()))
    }
  }
}
