/** Member hosts are relative to the chair's home. A membership never grants access. */
export interface BotMember {
  hostId: string | null
  botId: string
}

// Personal IDs are random hex. Reserve a distinct namespace for room-owned identities.
export function isRoomBotId(value: unknown): boolean {
  return typeof value === 'string' && /^bot-room[a-f0-9]{20}$/.test(value)
}

export interface BotSessionLink {
  sessionId: string
  hostId: string | null
}

export function isBotSessionLink(v: unknown): v is BotSessionLink {
  return (
    record(v) &&
    only(v, 'sessionId', 'hostId') &&
    id(v.sessionId) &&
    (v.hostId === null || id(v.hostId))
  )
}

export interface BotOrigin {
  sessionId: string
  messageId: string
}

export interface BotRoom {
  revision: number
  /** The last edit that changed context scope. Absent on older rooms and on a scope change. */
  contextRevision?: number
  members: BotMember[]
  pinned: boolean
  archived: boolean
  itemId?: string
  origins?: BotOrigin[]
  /** Removed members require an explicit invitation from the owner. */
  removed?: BotMember[]
}

export type BotRoomAction =
  | { kind: 'create'; title: string; members: BotMember[]; itemId?: string; origin?: BotOrigin }
  | {
      kind: 'update'
      chatId: string
      revision: number
      members?: BotMember[]
      title?: string
      pinned?: boolean
      archived?: boolean
    }

export const ROOM_MEMBER_LIMIT = 24
export const ADDRESS_LIMIT = 6

export function memberKey(member: BotMember): string {
  return JSON.stringify([member.hostId, member.botId])
}

function record(value: unknown): value is Record<string, unknown> {
  return (
    !!value &&
    typeof value === 'object' &&
    !Array.isArray(value) &&
    (Object.getPrototypeOf(value) === Object.prototype || Object.getPrototypeOf(value) === null)
  )
}
function only(value: object, ...keys: string[]): boolean {
  return Object.keys(value).every((k) => keys.includes(k))
}
function id(v: unknown): v is string {
  return typeof v === 'string' && v.length > 0 && v.length <= 256 && !/[\s\p{Cc}]/u.test(v)
}
function title(v: unknown): v is string {
  return typeof v === 'string' && !!v.trim() && v.length <= 120 && !/\p{Cc}/u.test(v)
}
function revision(v: unknown): v is number {
  return typeof v === 'number' && Number.isSafeInteger(v) && v > 0
}
export function isBotOrigin(v: unknown): v is BotOrigin {
  return record(v) && only(v, 'sessionId', 'messageId') && id(v.sessionId) && id(v.messageId)
}
function member(v: unknown): v is BotMember {
  return (
    record(v) &&
    (v.hostId === null || (id(v.hostId) && !isRoomBotId(v.botId))) &&
    typeof v.botId === 'string' &&
    /^bot-[a-z0-9]{6,24}$/.test(v.botId)
  )
}
export function isBotMembers(v: unknown): v is BotMember[] {
  return Array.isArray(v) && v.length <= ROOM_MEMBER_LIMIT && uniqueMembers(v)
}

// The exclusion history can span several rosters. An active member must always be removable.
function uniqueMembers(v: unknown): v is BotMember[] {
  return (
    Array.isArray(v) &&
    v.every((m) => member(m) && only(m, 'hostId', 'botId')) &&
    new Set(v.map(memberKey)).size === v.length
  )
}
export function isBotRoom(v: unknown): v is BotRoom {
  return (
    record(v) &&
    revision(v.revision) &&
    (v.contextRevision === undefined ||
      (revision(v.contextRevision) && v.contextRevision <= v.revision)) &&
    isBotMembers(v.members) &&
    typeof v.archived === 'boolean' &&
    typeof v.pinned === 'boolean' &&
    (v.itemId === undefined || id(v.itemId)) &&
    (v.removed === undefined || uniqueMembers(v.removed)) &&
    (v.origins === undefined ||
      (Array.isArray(v.origins) && v.origins.length <= 100 && v.origins.every(isBotOrigin)))
  )
}
export function isRoomAction(v: unknown): v is BotRoomAction {
  if (!record(v)) return false
  if (v.kind === 'create')
    return (
      only(v, 'kind', 'title', 'members', 'itemId', 'origin') &&
      title(v.title) &&
      isBotMembers(v.members) &&
      (v.itemId === undefined || id(v.itemId)) &&
      (v.origin === undefined || isBotOrigin(v.origin))
    )
  return (
    v.kind === 'update' &&
    only(v, 'kind', 'chatId', 'revision', 'title', 'members', 'pinned', 'archived') &&
    id(v.chatId) &&
    revision(v.revision) &&
    Object.keys(v).length > 3 &&
    (v.members === undefined || isBotMembers(v.members)) &&
    (v.title === undefined || title(v.title)) &&
    (v.archived === undefined || typeof v.archived === 'boolean') &&
    (v.pinned === undefined || typeof v.pinned === 'boolean')
  )
}

export interface BotRecipient extends BotMember {
  requestId?: string
  /** An explicit new session may keep the link to an ended attempt without resuming it. */
  previousRequestId?: string
}

// The host stores local execution as null. A connected renderer translates it to that host's ID.
function memberWork(r: import('./bots').BotRequest, home: string | null) {
  return (
    r.source.kind === 'handoff' &&
    !r.parentRequestId &&
    r.workspace &&
    r.targetHostId === home &&
    !r.taskControl &&
    !r.launch &&
    !r.supersededBy &&
    r.cutAt === undefined
  )
}

export function canResumeMember(
  r: import('./bots').BotRequest,
  home: string | null = null,
): boolean {
  return !!(
    memberWork(r, home) &&
    r.sessionId &&
    r.archivedAt === null &&
    (r.status === 'running' || r.status === 'delivered')
  )
}

export function canLinkMember(r: import('./bots').BotRequest, home: string | null = null): boolean {
  return !!(
    memberWork(r, home) &&
    !r.source.addressClaim &&
    !canResumeMember(r, home) &&
    (r.status === 'failed' ||
      r.status === 'cancelled' ||
      r.status === 'expired' ||
      r.status === 'delivered')
  )
}

/** The name is for historical display. Routing always uses the selected computer and Bot. */
export interface BotAddressee extends BotRecipient {
  name: string
}

export interface BotAddress {
  botId: string
  chatId: string
  requestId?: string
  revision?: number
  recipients: BotRecipient[]
  text: string
  start?: import('./bots').BotChatStart
}

export function isRecipients(v: unknown): v is BotRecipient[] {
  return (
    Array.isArray(v) &&
    v.length > 0 &&
    v.length <= ADDRESS_LIMIT &&
    v.every(
      (r) =>
        member(r) &&
        only(r, 'hostId', 'botId', 'requestId', 'previousRequestId') &&
        (!('requestId' in r) || id(r.requestId)) &&
        (!('previousRequestId' in r) || (!('requestId' in r) && id(r.previousRequestId))),
    ) &&
    new Set(v.map(memberKey)).size === v.length
  )
}

/** Retained with the handoff so an interrupted send is reconciled against the right computer. */
export interface BotAddressLink {
  messageId: string
  /** A coordinator or project handoff needs a report even for a single member. */
  byChair?: true
  targetHostId: string | null
  reused: boolean
  previousRequestId?: string
  groupSize: number
  itemId?: string
  scope: string
}
export function isAddressLink(v: unknown): v is BotAddressLink {
  return (
    record(v) &&
    id(v.messageId) &&
    (v.targetHostId === null || id(v.targetHostId)) &&
    (v.byChair === undefined || v.byChair === true) &&
    typeof v.reused === 'boolean' &&
    (v.previousRequestId === undefined || (!v.reused && id(v.previousRequestId))) &&
    revision(v.groupSize) &&
    v.groupSize <= ADDRESS_LIMIT &&
    (v.itemId === undefined || id(v.itemId)) &&
    id(v.scope)
  )
}

export interface PeerMember {
  botId: string
  name: string
  handle: string
}

export function peerMembers(value: unknown): PeerMember[] | null {
  if (!record(value) || !Array.isArray(value.members) || value.members.length > 200) return null
  const result: PeerMember[] = []
  for (const row of value.members) {
    if (
      !record(row) ||
      !id(row.botId) ||
      !/^bot-[a-z0-9]{6,24}$/.test(row.botId) ||
      !title(row.name) ||
      !id(row.handle)
    )
      return null
    result.push({ botId: row.botId, name: row.name, handle: row.handle })
  }
  return result
}

export type BotPeerAction =
  | { kind: 'directory'; botId?: never }
  | { kind: 'info'; botId: string }
  | { kind: 'read'; botId: string; scope: string; handoffId: string }
  | {
      kind: 'ask'
      byChair?: true
      botId: string
      scope: string
      handoffId: string
      text: string
      requestId?: string
      previousRequestId?: string
    }

export type BotPeerReceipt = Pick<
  import('./bots').BotRequest,
  | 'id'
  | 'botId'
  | 'title'
  | 'status'
  | 'sessionId'
  | 'agentId'
  | 'projectPath'
  | 'projectName'
  | 'summary'
  | 'error'
  | 'updatedAt'
>

export type BotPeerReply =
  (PeerMember & { work?: BotPeerReceipt }) | { members: PeerMember[]; work?: never }
export function isPeerAction(v: unknown): v is BotPeerAction {
  if (record(v) && v.kind === 'directory') return only(v, 'kind')
  if (!record(v) || !id(v.botId)) return false
  if (v.kind === 'info') return only(v, 'kind', 'botId')
  if (
    !id(v.scope) ||
    !/^[a-f0-9]{64}$/.test(v.scope) ||
    !id(v.handoffId) ||
    !/^ho-[a-f0-9]{32}$/.test(v.handoffId)
  )
    return false
  if (v.kind === 'read') return only(v, 'kind', 'botId', 'scope', 'handoffId')
  return (
    v.kind === 'ask' &&
    only(
      v,
      'kind',
      'botId',
      'scope',
      'handoffId',
      'text',
      'requestId',
      'previousRequestId',
      'byChair',
    ) &&
    (v.previousRequestId === undefined || (v.requestId === undefined && id(v.previousRequestId))) &&
    (v.byChair === undefined || v.byChair === true) &&
    (v.requestId === undefined || id(v.requestId)) &&
    typeof v.text === 'string' &&
    v.text.length <= 16000 &&
    !!v.text.trim() &&
    !v.text.includes('\0')
  )
}

export function isPeerReceipt(v: unknown): v is BotPeerReceipt {
  return (
    record(v) &&
    id(v.id) &&
    id(v.botId) &&
    typeof v.title === 'string' &&
    (v.sessionId === null || id(v.sessionId)) &&
    id(v.agentId) &&
    typeof v.projectPath === 'string' &&
    typeof v.projectName === 'string' &&
    (v.summary === null || typeof v.summary === 'string') &&
    (v.error === null || typeof v.error === 'string') &&
    typeof v.updatedAt === 'number' &&
    typeof v.status === 'string' &&
    [
      'received',
      'queued',
      'running',
      'waiting_user',
      'waiting_host',
      'approval_timeout',
      'paused',
      'delivered',
      'failed',
      'cancelled',
      'expired',
    ].includes(v.status)
  )
}
