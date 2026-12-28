// A LayerFS checkpoint is a file snapshot. Only a Git object ID can name a delivery.
export const LAYERFS_PROTOCOL = 1 as const
export const LAYERFS_RELEASE = '2.0.1'
export const LAYER_READ_TTL_MS = 300_000

export const LAYER_REASONS = [
  'disabled',
  'unsupported',
  'root',
  'cli',
  'version',
  'fuse',
  'filesystem',
  'space',
  'pressure',
  'home',
  'git',
  'repository',
  'unsafe',
  'base',
  'unverified',
  'probe',
  'mount',
  'busy',
  'dirty',
  'conflict',
  'stale',
  'unknown',
  'index',
  'denied',
  'missing',
  'expired',
  'empty',
  'limit',
  'history',
  'dispatch',
  'cancelled',
] as const
export type LayerReason = (typeof LAYER_REASONS)[number]

export type LayerPhase =
  | 'preparing'
  | 'mounting'
  | 'ready'
  | 'saving'
  | 'draining'
  | 'suspended'
  | 'reconciling'
  | 'blocked'
  | 'broken'

export interface LayerCapability {
  protocol: typeof LAYERFS_PROTOCOL
  enabled: boolean
  verified: boolean
  version?: string
  reason?: LayerReason
  baseOid?: string
  baseBranch?: string
}

export type LayerSummary = {
  generation: number
  gitBaseOid: string
  gitBranch: string
  checkpoint?: string
  savedAt?: number
  fsDirty: boolean | 'unknown'
  gitDirty?: boolean | 'unknown'
  gitHead?: string
  autoSave?: boolean
  reason?: LayerReason
  deliveredBranch?: string
  dispatchPending?: true
} & ({ phase: 'ready'; cwd: string } | { phase: Exclude<LayerPhase, 'ready'>; cwd?: never })

export type LayerOperation =
  LayerReservation | { intentId: string; stage: 'cancelled'; sessionId?: never; reason?: never }

export interface LayerReservation {
  intentId: string
  sessionId: string
  stage:
    | 'reserved'
    | 'mounted'
    | 'sessionSaved'
    | 'dispatching'
    | 'accepted'
    | 'cancelled'
    | 'uncertain'
    | 'reviewed'
  reason?: LayerReason
}

export interface LayerCheckpoint {
  commit: string
  parent: string | null
  gitHead: string
  savedAt: number
}

export interface LayerDelivery {
  token: string
  base: string
  tip: string
  branch: string
  sourceBranch?: string
  sourceHead: string
  diverged: boolean
  files: LayerChange[]
  expiresAt: number
}

export interface LayerChange {
  path: string
  change: 'added' | 'modified' | 'deleted' | 'mode'
}

export type LayerAttribution = 'session-batch' | 'mixed' | 'unknown' | 'controlled-tool'

export interface LayerEvent {
  grantId: string
  eventId: string
  seq: number
  sessionId: string
  commit: string
  parent: string
  savedAt: number
  attribution: LayerAttribution
  turnId?: string
  toolCallIds?: string[]
  paths: LayerChange[]
  complete: boolean
}

export interface LayerGrant {
  id: string
  source: string
  target: string
  paths: string[]
  expiresAt: number
  details: boolean
  fork: boolean
  history: boolean
  /** A single authorized personal Bot work record, never an entire Room. */
  requestId?: string
}

export interface LayerComparison {
  source: string
  target: string
  paths: LayerChange[]
  complete: boolean
}

export interface LayerSubscription {
  grantId: string
  paths: string[]
}

export interface LayerQuery {
  sessionId: string
  paths?: string[]
  grantId?: string
  cursor?: string
  unread?: boolean
}

export interface LayerPage {
  /** Use the host clock to interpret the grant expiry on remote clients. */
  hostTimeMs?: number
  events: LayerEvent[]
  complete: boolean
  next?: string
  unread: number
  watermark: string
  brief?: string
  expiresAt?: number
}

export interface LayerAccess {
  hostTimeMs?: number
  issued: LayerGrant[]
  received: LayerGrant[]
  subscriptions: LayerSubscription[]
}

export interface LayerFile {
  path: string
  before: string | null
  after: string | null
  summaryOnly: boolean
  origins?: { start: number; end: number; commit: string }[]
  revisions?: string[]
}

export interface LayerStart {
  requestId: string
  intentId: string
  projectPath: string
  baseOid: string
  baseBranch?: string
  agentId: import('./agents').AgentId
  options?: Record<string, string | boolean>
  provider?: import('./thread').SessionProviderView | null
  prompt?: import('./thread').UserContent[]
  role?: string
  language?: string
}

export interface LayerFork extends LayerStart {
  sessionId: string
  checkpoint: string
  grantId?: string
}

export interface LayerMutation {
  sessionId: string
  generation: number
  operationId: string
}

export type ShareInput =
  | { sessionId: string; revoke: string }
  | {
      sessionId: string
      target: string
      paths: string[]
      details: boolean
      fork: boolean
      history: boolean
      durationMs: number
      requestId?: string
    }

type Read = { sessionId: string }
type Update<P = unknown> = { params: LayerMutation & P; result: LayerSummary }

export interface LayerContract {
  'layerfs.capabilities': {
    params: { protocol: 1; verify?: boolean; projectPath?: string; baseBranch?: string }
    result: LayerCapability
  }
  'sessions.createLayerfs': { params: LayerStart; result: import('./agent-host').SessionSummary }
  'layerfs.fork': { params: LayerFork; result: import('./agent-host').SessionSummary }
  'layerfs.operation': { params: { intentId: string }; result: LayerOperation | null }
  'layerfs.cancel': { params: { intentId: string }; result: LayerOperation | null }
  'layerfs.status': { params: Read; result: LayerSummary }
  'layerfs.history': {
    params: Read & { before?: string }
    result: { items: LayerCheckpoint[]; next?: string }
  }
  'layerfs.save': Update<{ expectedCommit: string }>
  'layerfs.reviewDispatch': Update
  'layerfs.autoSave': Update<{ enabled: boolean }>
  'layerfs.suspend': Update
  'layerfs.resume': Update
  'layerfs.previewDelivery': { params: Read & { generation: number }; result: LayerDelivery }
  'layerfs.deliver': Update<{ token: string }>
  'layerfs.access': { params: Read; result: LayerAccess }
  'layerfs.share': { params: ShareInput; result: LayerAccess }
  'layerfs.subscribe': { params: Read & LayerSubscription; result: LayerAccess }
  'layerfs.query': { params: LayerQuery; result: LayerPage }
  'layerfs.compare': {
    params: Read & { grantId: string; eventId: string }
    result: LayerComparison
  }
  'layerfs.file': {
    params: Read & { grantId: string; eventId: string; path: string }
    result: LayerFile
  }
  'layerfs.ack': { params: Read & { watermark: string }; result: void }
}

export type LayerMethod = keyof LayerContract
