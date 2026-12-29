// Local persistence for Bots: each Bot gets its own folder (bot.json, ROLE.md, avatar and
// empty isolated workspace). Room assistants have separate folders and work ledgers so hosts
// without room support cannot promote them to personal Bots, start their jobs or erase them.

import { isAddressLink, isRoomBotId } from '@shared/bot-rooms'
import { isBotReportId, type ReportLedger, type ReportMember } from './report-queue'
import { BotRecoveryFiles, ledgerRows } from './recovery-files'
import { heldOnDisk, storedReview, storedGate } from './review'
import { coordinationDefaults, parseBotCoordination } from '@shared/bot-review'
import { createHash } from 'node:crypto'
import type { Stats } from 'node:fs'
import {
  lstat,
  mkdir,
  open,
  readdir,
  readFile,
  realpath,
  rm,
  stat,
  writeFile,
} from 'node:fs/promises'
import path from 'node:path'
import {
  avatarDataUrl,
  isPackAvatarFileName,
  packAvatarFileName,
  writeAvatarFiles,
} from './avatar-transfer'
import type { ReadPackAvatarResult } from './avatar-packs'
import { rewriteAvatarRigAssets } from '@shared/avatar-rig'
import { BOT_AVATAR_EXT, sniffBotAvatarMime } from '@shared/bot-avatar-image'
import {
  AVATAR_PACK_STATES,
  validateAvatarAssetBytes,
  type AvatarPackState,
} from '@shared/avatar-packs'
import {
  BOT_AVATAR_MAX_BYTES,
  BOT_AVATAR_MIME_TYPES,
  BOT_DESCRIPTION_CHARS,
  BOT_HANDOFF_TITLE_CHARS,
  BOT_MOVE_MAX_BYTES,
  BOT_NAME_CHARS,
  BOT_REQUEST_STATUSES,
  BOT_ROLE_CHARS,
  BOT_SPACE_ADD_MAX_BYTES,
  BOT_SPACE_FOLDERS,
  BOT_TASK_CONTROL_STATES,
  BOT_TERMINAL_STATUSES,
  BOT_WORKSPACE_READ_MAX_BYTES,
  DEFAULT_BOT_LIMITS,
  DEFAULT_PERSONAL_BOT_ACCESS,
  authorizedHostsFromLegacy,
  botHandoffTitle,
  checkBotExtraFolderSafety,
  inferBotFolderPlatform,
  isBotAuthorizedHost,
  isBotCreatedBy,
  normalizeBotAvatar,
  isBotFolderAccess,
  isBotGrantLevel,
  isBotHandle,
  isBotLimits,
  isBotTargetRef,
  isBotWorkVisibility,
  isDefaultBotCollab,
  migrateLegacyBotTargetMode,
  normalizeAuthorizedHosts,
  normalizeBotChannels,
  normalizeBotCollab,
  normalizeBotCreatedBy,
  normalizeBotLimits,
  normalizeBotNotify,
  normalizeBotWebhookDeliveries,
  normalizeBotWebhooks,
  BOT_PAUSED_CALLS_KEPT,
  type BotPausedCall,
  type BotSshGrantLevel,
  type BotWebhookDelivery,
  botChats,
  botDefaultChat,
  normalizeBotChats,
  type Bot,
  type BotAuthorizedHost,
  type BotAvatar,
  type BotAvatarMimeType,
  type BotGrant,
  type BotGrantLevel,
  type BotHandoffView,
  type BotMemoryProposal,
  type BotMoveFile,
  type BotRequest,
  type BotSpaceList,
  type BotTemporaryGrant,
  type BotWorkspaceEntry,
  type BotWorkspaceFileContent,
  type BotWorkspaceList,
  type DeviceBotWorkspaceFileContent,
} from '@shared/bots'
import type { MediaFile, MediaGrant } from '@shared/media'
import {
  grantLevelOfScope,
  grantsFromAuthorizedHosts,
  normalizeBotGrants,
} from '@shared/bot-grants'
import { isAgentId } from '@shared/agents'
import { parseBotDelivery } from '@shared/bot-delivery'
import { isBotChannelReplyLength, type BotChannelReplyLength } from '@shared/plugin-bot-channels'
import { isWorkflowPermissionMode } from '@shared/permission-modes'
import type { Platform } from '@shared/platform'
import { isPermissionScope } from '@shared/routines'
import { invalidParams, notFound } from '../errors'
import { isAbsolutePath, isInside, samePath } from '../paths'
import { writeFileAtomic, type LogFn } from '../storage'

/** Bot ID validation pattern preventing path traversal. */
export const BOT_ID_RE = /^bot-[a-z0-9]{6,24}$/

export function packAvatarFiles(files: ReadPackAvatarResult['files']) {
  const stateFiles: Partial<Record<AvatarPackState, string>> = {}
  const entries: { fileName: string; bytes: Uint8Array }[] = []
  for (const state of AVATAR_PACK_STATES) {
    const entry = files[state]
    if (!entry) continue
    if (!validateAvatarAssetBytes(entry.bytes, entry.mime).ok) {
      throw invalidParams('Invalid avatar image.')
    }
    const fileName = packAvatarFileName(state, entry.mime, entry.bytes)
    stateFiles[state] = fileName
    entries.push({ fileName, bytes: entry.bytes })
  }
  if (!stateFiles.idle) throw invalidParams('The avatar has no idle image.')
  const avatar: Pick<Extract<BotAvatar, { kind: 'pack' }>, 'file' | 'rigFile' | 'rigAssets'> & {
    stateFiles: Partial<Record<AvatarPackState, string>>
  } = { file: stateFiles.idle, stateFiles }
  if (!files.motion) return { avatar, entries }

  const assetNames = new Map<string, string>()
  const sprites = new Map<string, Uint8Array>()
  for (const [asset, { bytes, mime }] of files.motion.assets) {
    const fileName = packAvatarFileName('rig', mime, bytes)
    assetNames.set(asset, fileName)
    sprites.set(fileName, bytes)
  }
  const rig = rewriteAvatarRigAssets(files.motion.rig, Object.fromEntries(assetNames))
  const bytes = Buffer.from(JSON.stringify(rig))
  const rigFile = packAvatarFileName('rig', 'application/json', bytes)
  const rigAssets = [...sprites.keys()]
  entries.push({ fileName: rigFile, bytes })
  for (const [fileName, bytes] of sprites) entries.push({ fileName, bytes })
  return {
    avatar: { ...avatar, rigFile, ...(rigAssets.length ? { rigAssets } : {}) },
    entries,
  }
}

/** Bot limits schema 版本：v2 起四项防跑飞限额默认全为 null（无限制），按需开启。 */
const BOT_LIMITS_VERSION = 2

/** 计算 ROLE.md 文本的 SHA-256 十六进制摘要，用于精确识别外部编辑与写前冲突。 */
export function hashRoleMarkdown(text: string): string {
  return createHash('sha256').update(text, 'utf8').digest('hex')
}

/** ROLE.md 磁盘文件元数据指纹（仅依赖单次 stat，用于低开销新鲜度探测）。 */
export interface BotRoleStat {
  exists: boolean
  mtimeMs: number | null
  mtimeNs: bigint | null
  ctimeNs: bigint | null
  size: bigint | null
  ino: bigint | null
}

/** ROLE.md 内存缓存快照，结合文件 stat 指纹与内容 SHA-256 哈希防止静默覆盖外部编辑。 */
export interface BotRoleSnapshot extends BotRoleStat {
  markdown: string
  /** 磁盘原始文本内容的 SHA-256 十六进制摘要（文件不存在时为空串的 SHA-256）。 */
  hash: string
  /** 上次从磁盘校验/读取该快照的墙钟时间戳（ms），用于规避粗粒度时钟同时间片写入。 */
  checkedAt: number
}

const MISSING_ROLE_STAT: BotRoleStat = {
  exists: false,
  mtimeMs: null,
  mtimeNs: null,
  ctimeNs: null,
  size: null,
  ino: null,
}

/** 写入 ROLE.md 前检出磁盘内容已被外部修改时抛出的冲突异常，附带最新磁盘快照。 */
export class BotRoleConflictError extends Error {
  constructor(
    readonly botId: string,
    readonly expectedHash: string,
    readonly disk: BotRoleSnapshot,
  ) {
    super(
      'ROLE.md was modified externally since it was last loaded. Reload the latest ROLE.md before saving.',
    )
    this.name = 'BotRoleConflictError'
  }
}

/** Single Bot record persisted on disk. */
export interface StoredBot {
  bot: Bot
  roleMarkdown: string
  roleSnapshot: BotRoleSnapshot
  /** Saved before chats existed: its earlier topics are still to become chats. */
  legacyTopics?: true
  /** Persist upgraded limits or personal defaults once, without touching ROLE.md. */
  needsConfigUpgrade?: true
}

/** Lifecycle phase of an active @Bot handoff tracked across main turns and dispatched work. */
export type BotHandoffPhase = 'awaiting_main' | 'waiting_requests' | 'awaiting_summary'

/** Persisted tracking record for an in-flight @Bot handoff awaiting its final outcome. */
export interface BotHandoffRecord {
  awaitingDispatch?: true
  address?: import('@shared/bot-rooms').BotAddressLink
  messageId?: string
  id: string
  botId: string
  sourceSessionId: string
  entryId: string
  prompt: string
  phase: BotHandoffPhase
  /** Ordered BotRequest IDs dispatched by the Bot on behalf of this handoff. */
  requestIds: string[]
  /** Highest level work for this hand-off may run at: no wider than the session that handed it. */
  callerLevel?: BotGrantLevel
  /** The Bot that handed it; null when one of the user's own sessions did. */
  fromBotId: string | null
  title: string
  /** Every Bot the work passed through, `botId` last; none may be handed it again. */
  chain: string[]
  /** Who the work began with: the user in person or the user's own Routine. */
  origin: 'owner' | 'routine'
  /**
   * The work request the hand-off runs as, in a session of its own, when an agent handed it over
   * through the tools; absent when the Bot's main chat answers it, as for the user's `@handle`.
   */
  requestId?: string
  createdAt: number
  updatedAt: number
}

/** Which turn of a Bot's main conversation answers which hand-off, in the order they run. */
export type BotMainTurnSlot =
  | { kind: 'handoff_initial'; handoffId: string }
  | { kind: 'handoff_summary'; handoffId: string }
  | { kind: 'other' }

/** A group chat's reply kept for the owner to send, with where it goes once sent. */
export interface BotStoredChannelReply {
  id: string
  /** The Bot chat it waits in, its session and its card there. */
  chatId: string
  sessionId: string
  entryId: string
  channelKey: string
  chatTitle: string
  /** Where on the platform it goes: the chat, its forum topic, and the message it quotes. */
  platformChatId: string
  topicId: string | null
  messageId: string | null
  deliveryId: string | null
  length: BotChannelReplyLength
  body: string
  createdAt: number
  /** The work whose result it is, for a shared app's thread that has no chat of its own. */
  requestId?: string
}

/** A server allowed just once in one session, until that session's work ends. */
export interface BotTemporarySshGrant {
  serverId: string
  level: BotSshGrantLevel
}

/** Pre-seeded handoff brief carried into a sibling chat created with `open_bot_chat`. */
export interface BotSiblingBrief {
  sourceTitle?: string
  brief: string
}

export interface BotWorkWait {
  id?: string
  botId: string
  sessionId: string
  phase: 'parking' | 'waiting' | 'stopped'
  /** Request IDs and review revisions captured at the end of the dispatch plan. */
  revisions: Record<string, number>
}

/** What the coordinator holds between turns, kept so a restart loses none of it. */
export interface BotRuntimeState {
  workWaits: BotWorkWait[]
  /** Finished request IDs not yet reported to each Bot's main conversation. */
  pendingReports: Record<string, string[]>
  unattendedRounds: Record<string, number>
  unattendedLimitNoticed: string[]
  /** Group replies kept for the owner, by Bot. */
  channelReplies: Record<string, BotStoredChannelReply[]>
  /** Chat sessions other than the main one with a turn started and not yet ended. */
  chatTurnArmed: string[]
  /** Chat sessions whose channel was told this turn that it waits for the owner. */
  chatWaitNoticed: string[]
  /** One-time grants keyed by `${botId}::${sessionId}`. */
  temporaryGrants: Record<string, BotTemporaryGrant[]>
  mainTurnQueues: Record<string, BotMainTurnSlot[]>
  mainTurnArmed: string[]
  /** Bot memories outside sessions proposed, per Bot, until the user answers them. */
  seenWork: Record<string, string[]>
  memoryProposals: Record<string, BotMemoryProposal[]>
  /** The latest calls of each Bot's webhook entries, the newest first. */
  webhookDeliveries: Record<string, BotWebhookDelivery[]>
  /** What came from a channel or a webhook while each Bot was paused, the newest first. */
  pausedCalls: Record<string, BotPausedCall[]>
  /** SSH servers allowed just once, keyed by `${botId}::${sessionId}`. */
  temporarySshGrants: Record<string, BotTemporarySshGrant[]>
  /** Pre-seeded handoff briefs for sibling chats created with `start_turn: false`, keyed by sessionId. */
  siblingBriefs: Record<string, BotSiblingBrief>
  /** Sibling chat session IDs currently running their auto-started opening turn (`start_turn: true`). */
  siblingOpeningTurns: string[]
}

export function emptyBotRuntimeState(): BotRuntimeState {
  return {
    workWaits: [],
    pendingReports: {},
    unattendedRounds: {},
    unattendedLimitNoticed: [],
    channelReplies: {},
    chatTurnArmed: [],
    chatWaitNoticed: [],
    temporaryGrants: {},
    mainTurnQueues: {},
    mainTurnArmed: [],
    seenWork: {},
    memoryProposals: {},
    webhookDeliveries: {},
    pausedCalls: {},
    temporarySshGrants: {},
    siblingBriefs: {},
    siblingOpeningTurns: [],
  }
}

function isRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === 'object' && value !== null && !Array.isArray(value)
}

function stringList(value: unknown): string[] {
  return Array.isArray(value) ? value.filter((v): v is string => typeof v === 'string') : []
}

function botKeyed<T>(value: unknown, parse: (item: unknown) => T | null): Record<string, T> {
  const out: Record<string, T> = {}
  if (!isRecord(value)) return out
  for (const [key, item] of Object.entries(value)) {
    if (!BOT_ID_RE.test(key.split('::')[0] ?? '')) continue
    const parsed = parse(item)
    if (parsed !== null) out[key] = parsed
  }
  return out
}

function parseSlot(raw: unknown): BotMainTurnSlot | null {
  if (!isRecord(raw)) return null
  if (raw.kind === 'other') return { kind: 'other' }
  if (
    (raw.kind === 'handoff_initial' || raw.kind === 'handoff_summary') &&
    typeof raw.handoffId === 'string'
  ) {
    return { kind: raw.kind, handoffId: raw.handoffId }
  }
  return null
}

function parseChannelReply(raw: unknown): BotStoredChannelReply | null {
  if (!isRecord(raw)) return null
  const text = (v: unknown) => (typeof v === 'string' && v !== '' ? v : null)
  const id = text(raw.id)
  const chatId = text(raw.chatId)
  const sessionId = text(raw.sessionId)
  const entryId = text(raw.entryId)
  const channelKey = text(raw.channelKey)
  const platformChatId = text(raw.platformChatId)
  if (!id || !chatId || !sessionId || !entryId || !channelKey || !platformChatId) return null
  if (typeof raw.body !== 'string') return null
  return {
    id,
    chatId,
    sessionId,
    entryId,
    channelKey,
    chatTitle: typeof raw.chatTitle === 'string' ? raw.chatTitle : '',
    platformChatId,
    topicId: text(raw.topicId),
    messageId: text(raw.messageId),
    deliveryId: text(raw.deliveryId),
    length: isBotChannelReplyLength(raw.length) ? raw.length : 'summary',
    body: raw.body,
    createdAt: typeof raw.createdAt === 'number' ? raw.createdAt : 0,
    ...(text(raw.requestId) ? { requestId: text(raw.requestId)! } : {}),
  }
}

function parsePausedCall(raw: unknown): BotPausedCall | null {
  if (!isRecord(raw)) return null
  if (typeof raw.id !== 'string' || !raw.id || typeof raw.at !== 'number') return null
  if (raw.source !== 'channel' && raw.source !== 'webhook') return null
  return {
    id: raw.id,
    at: raw.at,
    source: raw.source,
    ...(typeof raw.channelKey === 'string' && raw.channelKey ? { channelKey: raw.channelKey } : {}),
    title: typeof raw.title === 'string' ? raw.title.slice(0, 200) : '',
    chatTitle: typeof raw.chatTitle === 'string' ? raw.chatTitle.slice(0, 200) : null,
    text: typeof raw.text === 'string' ? raw.text.slice(0, 500) : '',
  }
}

function parseTemporarySshGrant(raw: unknown): BotTemporarySshGrant | null {
  if (!isRecord(raw) || typeof raw.serverId !== 'string' || !raw.serverId) return null
  if (raw.level !== 'read' && raw.level !== 'exec') return null
  return { serverId: raw.serverId, level: raw.level }
}

function parseTemporaryGrant(raw: unknown): BotTemporaryGrant | null {
  if (!isRecord(raw)) return null
  if (raw.projectMode !== 'all_projects' && raw.projectMode !== 'selected_projects') return null
  return {
    hostId: typeof raw.hostId === 'string' ? raw.hostId : null,
    projectMode: raw.projectMode,
    projectPaths: stringList(raw.projectPaths),
    ...(Array.isArray(raw.folderPaths) && raw.folderPaths.length > 0
      ? { folderPaths: stringList(raw.folderPaths) }
      : {}),
    ...(isBotGrantLevel(raw.level) ? { level: raw.level } : {}),
  }
}

// A damaged position in an ordered queue cannot be skipped safely. A missing
// optional queue, on the other hand, is normal for an older v1 file.
function operational<T>(raw: unknown, parse: (value: unknown) => T | null): Record<string, T> {
  if (raw === undefined) return {}
  if (!isRecord(raw)) throw new Error('Invalid Bot queue')
  const result: Record<string, T> = {}
  for (const [id, value] of Object.entries(raw)) {
    const entry = parse(value)
    if (!BOT_ID_RE.test(id) || entry === null) throw new Error('Invalid Bot queue entry')
    result[id] = entry
  }
  return result
}

function queue<T>(parse: (entry: unknown) => T | null) {
  return (value: unknown) =>
    Array.isArray(value)
      ? value.map((raw) => {
          const item = parse(raw)
          if (item === null) throw new Error('Invalid Bot queue item')
          return item
        })
      : null
}

function counter(value: unknown): number | null {
  return typeof value === 'number' && Number.isSafeInteger(value) && value >= 0 ? value : null
}

function parseWaits(raw: unknown, requireReceipt = false): BotWorkWait[] {
  if (raw === undefined) return []
  if (!Array.isArray(raw)) throw new Error('Invalid Bot waits')
  const waits: BotWorkWait[] = []
  const sessions = new Set<string>()
  for (const wait of raw) {
    if (
      !isRecord(wait) ||
      typeof wait.botId !== 'string' ||
      !BOT_ID_RE.test(wait.botId) ||
      typeof wait.sessionId !== 'string' ||
      !wait.sessionId ||
      sessions.has(wait.sessionId) ||
      ((requireReceipt || wait.id !== undefined) &&
        (typeof wait.id !== 'string' || !isBotReportId(wait.id))) ||
      (wait.phase !== 'parking' && wait.phase !== 'waiting' && wait.phase !== 'stopped') ||
      !isRecord(wait.revisions)
    )
      throw new Error('Invalid Bot wait')
    sessions.add(wait.sessionId)
    const entries = Object.entries(wait.revisions)
    if (!entries.length || !entries.every(([id, n]) => id && counter(n) !== null))
      throw new Error('Invalid Bot wait revision')
    // An interrupted handover is not proof the original turn was parked.
    if (wait.phase === 'parking') continue
    waits.push({
      ...(typeof wait.id === 'string' ? { id: wait.id } : {}),
      botId: wait.botId,
      sessionId: wait.sessionId,
      phase: wait.phase,
      revisions: Object.fromEntries(entries) as Record<string, number>,
    })
  }
  return waits
}

function parseRuntime(raw: Record<string, unknown>): BotRuntimeState {
  const state = emptyBotRuntimeState()
  const list =
    <T>(parse: (item: unknown) => T | null) =>
    (value: unknown): T[] | null =>
      Array.isArray(value) ? value.map(parse).filter((item): item is T => item !== null) : null
  state.workWaits = parseWaits(raw.workWaits)
  state.pendingReports = operational(
    raw.pendingReports,
    queue((v) => (typeof v === 'string' && v ? v : null)),
  )
  state.unattendedRounds = operational(raw.unattendedRounds, counter)
  state.unattendedLimitNoticed = stringList(raw.unattendedLimitNoticed)
  state.channelReplies = operational(raw.channelReplies, queue(parseChannelReply))
  state.chatTurnArmed = stringList(raw.chatTurnArmed)
  state.chatWaitNoticed = stringList(raw.chatWaitNoticed)
  state.temporaryGrants = botKeyed(raw.temporaryGrants, list(parseTemporaryGrant))
  state.mainTurnQueues = operational(raw.mainTurnQueues, queue(parseSlot))
  state.mainTurnArmed = stringList(raw.mainTurnArmed)
  state.seenWork = botKeyed(raw.seenWork, (v) =>
    Array.isArray(v) &&
    v.length <= 768 &&
    v.every((key) => typeof key === 'string' && /^[a-f0-9]{64}$/.test(key))
      ? v
      : null,
  )
  state.memoryProposals = botKeyed(raw.memoryProposals, list(parseMemoryProposal))
  state.webhookDeliveries = botKeyed(raw.webhookDeliveries, (v) => {
    const kept = normalizeBotWebhookDeliveries(v)
    return kept.length > 0 ? kept : null
  })
  state.pausedCalls = botKeyed(raw.pausedCalls, (v) => {
    const kept = list(parsePausedCall)(v)?.slice(0, BOT_PAUSED_CALLS_KEPT) ?? []
    return kept.length > 0 ? kept : null
  })
  state.temporarySshGrants = botKeyed(raw.temporarySshGrants, list(parseTemporarySshGrant))
  if (isRecord(raw.siblingBriefs)) {
    for (const [sessionId, item] of Object.entries(raw.siblingBriefs)) {
      if (!sessionId || !isRecord(item) || typeof item.brief !== 'string' || !item.brief.trim()) {
        continue
      }
      state.siblingBriefs[sessionId] = {
        brief: item.brief.slice(0, 12_000),
        ...(typeof item.sourceTitle === 'string' && item.sourceTitle.trim()
          ? { sourceTitle: item.sourceTitle.trim().slice(0, 120) }
          : {}),
      }
    }
  }
  state.siblingOpeningTurns = stringList(raw.siblingOpeningTurns)
  return state
}

function parseMemoryProposal(raw: unknown): BotMemoryProposal | null {
  if (!isRecord(raw)) return null
  if (typeof raw.sessionId !== 'string' || typeof raw.entryId !== 'string') return null
  if (typeof raw.title !== 'string') return null
  return {
    sessionId: raw.sessionId,
    entryId: raw.entryId,
    title: raw.title,
    description: typeof raw.description === 'string' ? raw.description : '',
    createdAt: typeof raw.createdAt === 'number' ? raw.createdAt : 0,
  }
}

function parseReports(raw: unknown): ReportLedger | undefined {
  if (raw === undefined) return
  if (!isRecord(raw) || !Array.isArray(raw.members)) throw new Error('Invalid report ledger')
  const seen = new Set<string>()
  const members: ReportMember[] = []
  for (const m of raw.members) {
    if (
      !isRecord(m) ||
      typeof m.requestId !== 'string' ||
      !m.requestId ||
      seen.has(m.requestId) ||
      typeof m.botId !== 'string' ||
      !BOT_ID_RE.test(m.botId) ||
      typeof m.sessionId !== 'string' ||
      !m.sessionId ||
      (m.hostId !== null && typeof m.hostId !== 'string') ||
      (m.worker !== null && typeof m.worker !== 'string') ||
      typeof m.revision !== 'number' ||
      !Number.isSafeInteger(m.revision) ||
      (m.phase !== 'watching' &&
        m.phase !== 'collecting' &&
        m.phase !== 'ready' &&
        m.phase !== 'queued' &&
        m.phase !== 'uncertain' &&
        m.phase !== 'sent' &&
        m.phase !== 'suppressed')
    )
      throw new Error('Invalid report member')
    seen.add(m.requestId)
    const batchId =
      typeof m.batchId === 'string' && isBotReportId(m.batchId) ? m.batchId : undefined
    if ((m.phase === 'queued' || m.phase === 'uncertain' || m.phase === 'sent') && !batchId)
      throw new Error('Invalid report receipt')
    members.push({
      requestId: m.requestId,
      botId: m.botId,
      sessionId: m.sessionId,
      hostId: m.hostId,
      worker: m.worker,
      revision: m.revision,
      phase: m.phase,
      ...(batchId ? { batchId } : {}),
      ...(typeof m.since === 'number' && Number.isFinite(m.since) ? { since: m.since } : {}),
      ...(batchId && isTime(m.deliveredAt) ? { deliveredAt: m.deliveredAt } : {}),
      ...(batchId && isTime(m.reviewedAt) ? { reviewedAt: m.reviewedAt } : {}),
      ...(batchId && isTime(m.ownerSeenAt) ? { ownerSeenAt: m.ownerSeenAt } : {}),
    })
  }
  return { members, waits: parseWaits(raw.waits, true), rounds: operational(raw.rounds, counter) }
}

/** On-disk dispatch ledger envelope. */
interface RequestsEnvelope {
  version: 1
  reports?: ReportLedger
  held?: BotRequest[]
  requests: BotRequest[]
}

/** On-disk active handoffs envelope, with the latest hand-offs that ended. */
interface HandoffsEnvelope {
  version: 1
  handoffs: BotHandoffRecord[]
  /** Absent from files written before hand-offs were kept once they ended. */
  history?: BotHandoffView[]
}

/** How many ended hand-offs are kept, the newest. */
export const MAX_HANDOFF_HISTORY = 300

/** Bot 临时目录默认最大体积配额（256 MiB）。 */
export const DEFAULT_TEMP_MAX_BYTES = 256 * 1024 * 1024
/** Bot 临时目录默认热文件保护窗口（10 分钟），避免淘汰正在写入的临时产物。 */
export const DEFAULT_TEMP_HOT_PROTECT_MS = 10 * 60 * 1000

/** Bot 临时目录清理的可选体积配额与热保护参数。 */
export interface SweepTempOptions {
  /** 允许保留的最大总字节数，默认 256 MiB。 */
  maxBytes?: number
  /** 近期活跃文件/目录保护窗口（毫秒），默认 10 分钟。 */
  hotProtectMs?: number
}

const MAX_STORED_REQUESTS = 500
/** How deep the workspace size walk goes, against runaway nesting or link loops. */
const MAX_WORKSPACE_WALK_DEPTH = 32
/** 工作区体积单次扫描允许检查的最大文件系统条目数（目录 + 文件），避免巨型目录拖垮 agent-host。 */
export const MAX_WORKSPACE_WALK_ENTRIES = 10_000
/** 工作区体积单次扫描的时间预算（毫秒），超时后提前收口返回已统计体积。 */
export const MAX_WORKSPACE_WALK_MS = 200
/** 单目录内并发执行 lstat 的批次上限，控制 libuv 线程池压力。 */
const WORKSPACE_WALK_CONCURRENCY = 6
/** 每处理固定数量条目后让出一次事件循环，避免长目录遍历饿死其他主机 RPC。 */
const WORKSPACE_WALK_YIELD_EVERY = 128
/** 工作区总字节内存缓存有效期（毫秒），过期前复用缓存避免切页反复全盘扫描。 */
export const WORKSPACE_BYTES_CACHE_TTL_MS = 30_000

/** 工作区体积扫描的可选安全限流与预算参数。 */
export interface WorkspaceBytesScanOptions {
  maxDepth?: number
  maxEntries?: number
  maxDurationMs?: number
  concurrency?: number
  yieldEvery?: number
  /** 可注入时间源（毫秒），便于确定性单元测试。 */
  now?: () => number
}

/** 工作区体积扫描结果。 */
export interface WorkspaceBytesScanResult {
  totalBytes: number
  visitedEntries: number
  truncated: boolean
}

/** Optional media grant/description hooks used by `readWorkspaceFile`. */
export interface ReadWorkspaceFileOptions {
  /** True when the caller is a paired remote device (describes media without granting on main). */
  forDevice?: boolean
  media?: (real: string, info: Stats) => Promise<MediaGrant | null>
  describeMedia?: (real: string, info: Stats) => Promise<Omit<MediaFile, 'path'> | null>
}

/** BotStorage 可选运行时调优参数。 */
export interface BotStorageOptions {
  workspaceBytesCacheTtlMs?: number
  workspaceScanOptions?: WorkspaceBytesScanOptions
  now?: () => number
}
/** Leading bytes checked for a NUL to tell a binary file, as git does. */
const WORKSPACE_BINARY_PROBE_BYTES = 8_000
/** Extensions taken as binary without decoding the file. */
const BINARY_EXTENSIONS: ReadonlySet<string> = new Set([
  '.png',
  '.jpg',
  '.jpeg',
  '.gif',
  '.webp',
  '.ico',
  '.bmp',
  '.tiff',
  '.avif',
  '.heic',
  '.pdf',
  '.zip',
  '.tar',
  '.gz',
  '.tgz',
  '.bz2',
  '.xz',
  '.7z',
  '.rar',
  '.exe',
  '.dll',
  '.so',
  '.dylib',
  '.bin',
  '.dmg',
  '.pkg',
  '.wasm',
  '.mp3',
  '.wav',
  '.ogg',
  '.flac',
  '.m4a',
  '.mp4',
  '.mov',
  '.avi',
  '.mkv',
  '.webm',
  '.ttf',
  '.otf',
  '.woff',
  '.woff2',
  '.sqlite',
  '.sqlite3',
  '.db',
  '.docx',
  '.xlsx',
  '.pptx',
  '.pyc',
  '.class',
  '.o',
  '.a',
])

/** Splits a workspace-relative path, rejecting absolute paths, NUL and any `..` segment. */
function splitWorkspaceRelPath(relPath: string | undefined, platform: Platform): string[] {
  if (relPath === undefined || relPath === '') return []
  if (relPath.includes('\0')) throw invalidParams('path contains a NUL character')
  if (isAbsolutePath(relPath, platform) || relPath.startsWith('/') || relPath.startsWith('\\')) {
    throw invalidParams('path must be relative to Bot workspace')
  }
  const rawSegments = relPath.split(/[\\/]+/)
  const segments: string[] = []
  for (const seg of rawSegments) {
    if (seg === '' || seg === '.') continue
    if (seg === '..') throw invalidParams('path must not contain ".."')
    segments.push(seg)
  }
  return segments
}

function withinWorkspaceRoot(candidate: string, rootReal: string, platform: Platform): boolean {
  return samePath(candidate, rootReal, platform) || isInside(candidate, rootReal, platform)
}

/** Segments as a forward-slash path; "" for the root. */
function toPosixRelPath(segments: readonly string[]): string {
  return segments.join('/')
}

/** A directory's entries inside a workspace, links out of it left out, folders first. */
async function listWorkspaceDir(
  targetReal: string,
  relPosix: string,
  rootReal: string,
  platform: Platform,
): Promise<BotWorkspaceEntry[]> {
  const dirents = await readdir(targetReal, { withFileTypes: true })
  const entries: BotWorkspaceEntry[] = []
  for (const dirent of dirents) {
    const fullPath = path.join(targetReal, dirent.name)
    const entryRelPath = relPosix ? `${relPosix}/${dirent.name}` : dirent.name
    let resolvedPath = fullPath
    if (dirent.isSymbolicLink()) {
      try {
        resolvedPath = await realpath(fullPath)
      } catch {
        continue
      }
      // Links out of the workspace would show what lies outside it.
      if (!withinWorkspaceRoot(resolvedPath, rootReal, platform)) continue
    }
    let info
    try {
      info = await stat(resolvedPath)
    } catch {
      continue
    }
    if (info.isDirectory()) {
      const itemCount = await countDirectWorkspaceItems(resolvedPath, rootReal, platform)
      entries.push({
        name: dirent.name,
        path: entryRelPath,
        kind: 'folder',
        size: 0,
        itemCount,
        updatedAt: Math.round(info.mtimeMs),
      })
    } else if (info.isFile()) {
      entries.push({
        name: dirent.name,
        path: entryRelPath,
        kind: 'file',
        size: info.size,
        updatedAt: Math.round(info.mtimeMs),
      })
    }
  }
  return entries.sort(compareWorkspaceEntries)
}

/** Bot inbox 文件名最大长度。 */
const SPACE_FILE_NAME_MAX_CHARS = 200
/** 视为已包含有效文件扩展名的格式（至少含 1 个 ASCII 字母，避免将版本号 `.2` 或尾随 `.` 误判为后缀）。 */
const VALID_FILE_EXTENSION_RE = /^\.[a-z0-9]*[a-z][a-z0-9]{0,15}$/i
/** 前导 BOM / XML 声明 / 注释 / DOCTYPE 之后以 `<svg` 开头的矢量图识别正则。 */
const SVG_MAGIC_RE =
  /^\uFEFF?\s*(?:<\?xml[^>]*\?>\s*)?(?:(?:<!--[\s\S]*?-->|<!DOCTYPE[^>[]*(?:\[[\s\S]*?\])?\s*>)\s*)*<svg[\s/>]/i
/** PDF 文件头 `%PDF-` 允许出现在前 1 KiB 内。 */
const PDF_MAGIC_PROBE_BYTES = 1024
/** SVG 魔数检测读取的最大前缀字节数。 */
const SVG_MAGIC_PROBE_BYTES = 4096

/** 常见 MIME 类型对应的小写文件扩展名映射表。 */
const SPACE_EXT_BY_MIME: Readonly<Record<string, string>> = {
  'image/png': '.png',
  'image/jpeg': '.jpg',
  'image/jpg': '.jpg',
  'image/gif': '.gif',
  'image/webp': '.webp',
  'image/bmp': '.bmp',
  'image/x-ms-bmp': '.bmp',
  'image/svg+xml': '.svg',
  'image/avif': '.avif',
  'image/heic': '.heic',
  'image/heif': '.heif',
  'image/tiff': '.tiff',
  'image/x-icon': '.ico',
  'image/vnd.microsoft.icon': '.ico',
  'audio/wav': '.wav',
  'audio/x-wav': '.wav',
  'audio/wave': '.wav',
  'audio/mpeg': '.mp3',
  'audio/mp3': '.mp3',
  'audio/ogg': '.ogg',
  'audio/flac': '.flac',
  'audio/x-flac': '.flac',
  'audio/mp4': '.m4a',
  'audio/x-m4a': '.m4a',
  'audio/m4a': '.m4a',
  'audio/aac': '.aac',
  'audio/webm': '.weba',
  'video/mp4': '.mp4',
  'video/quicktime': '.mov',
  'video/webm': '.webm',
  'video/x-matroska': '.mkv',
  'application/pdf': '.pdf',
  'application/zip': '.zip',
  'application/x-zip-compressed': '.zip',
  'application/gzip': '.gz',
  'application/x-gzip': '.gz',
  'application/json': '.json',
  'text/plain': '.txt',
  'text/markdown': '.md',
  'text/x-markdown': '.md',
  'text/csv': '.csv',
  'text/html': '.html',
  'application/xml': '.xml',
  'text/xml': '.xml',
  'application/vnd.openxmlformats-officedocument.wordprocessingml.document': '.docx',
  'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet': '.xlsx',
  'application/vnd.openxmlformats-officedocument.presentationml.presentation': '.pptx',
  'application/vnd.ms-excel': '.xls',
}

/** 规范化 MIME 类型（去除 `; charset=...` 等参数并转小写），通用二进制占位类型视为未知。 */
function normalizeSpaceMimeType(mimeType: string | null | undefined): string | null {
  if (typeof mimeType !== 'string') return null
  const base = mimeType.split(';', 1)[0]?.trim().toLowerCase() ?? ''
  if (!base || base === 'application/octet-stream') return null
  return base
}

/** 按文件头魔数嗅探常见媒体与文档的小写扩展名，用于无 MIME 或通用二进制流兜底。 */
export function sniffSpaceFileExtension(bytes: Uint8Array): string | null {
  if (bytes.byteLength === 0) return null
  const head = Buffer.from(bytes.buffer, bytes.byteOffset, Math.min(bytes.byteLength, 32))
  const ascii = (start: number, end: number) =>
    head.length >= end ? head.toString('latin1', start, end) : ''

  // PNG: 89 50 4E 47 0D 0A 1A 0A
  if (head.length >= 8 && head[0] === 0x89 && ascii(1, 8) === 'PNG\r\n\x1a\n') return '.png'
  // JPEG: FF D8 FF
  if (head.length >= 3 && head[0] === 0xff && head[1] === 0xd8 && head[2] === 0xff) return '.jpg'
  // GIF: GIF87a / GIF89a
  if (head.length >= 6 && (ascii(0, 6) === 'GIF87a' || ascii(0, 6) === 'GIF89a')) return '.gif'
  // RIFF 容器：WebP / WAV
  if (head.length >= 12 && ascii(0, 4) === 'RIFF') {
    const format = ascii(8, 12)
    if (format === 'WEBP') return '.webp'
    if (format === 'WAVE') return '.wav'
  }
  // BMP：14 字节文件头 + 4 字节保留字全为 0，避免误判普通以 "BM" 开头的纯文本。
  if (
    head.length >= 14 &&
    head[0] === 0x42 &&
    head[1] === 0x4d &&
    head[6] === 0 &&
    head[7] === 0 &&
    head[8] === 0 &&
    head[9] === 0
  ) {
    return '.bmp'
  }
  // ICO: 00 00 01 00
  if (
    head.length >= 6 &&
    head[0] === 0x00 &&
    head[1] === 0x00 &&
    head[2] === 0x01 &&
    head[3] === 0x00
  ) {
    return '.ico'
  }
  // ISO BMFF 图片品牌：AVIF / HEIC
  if (head.length >= 12 && ascii(4, 8) === 'ftyp') {
    const brand = ascii(8, 12)
    if (brand === 'avif' || brand === 'avis') return '.avif'
    if (
      brand === 'heic' ||
      brand === 'heix' ||
      brand === 'hevc' ||
      brand === 'mif1' ||
      brand === 'msf1'
    ) {
      return '.heic'
    }
  }
  // OGG / FLAC
  if (head.length >= 4 && ascii(0, 4) === 'OggS') return '.ogg'
  if (head.length >= 4 && ascii(0, 4) === 'fLaC') return '.flac'
  // MP3（ID3 标签或 MPEG Audio 帧同步头）与 ADTS AAC
  if (head.length >= 4 && ascii(0, 3) === 'ID3') return '.mp3'
  if (head.length >= 3 && head[0] === 0xff) {
    if ((head[1]! & 0xf6) === 0xf0) return '.aac'
    const isMpegAudio =
      (head[1]! & 0xe0) === 0xe0 &&
      ((head[1]! >> 3) & 3) !== 1 &&
      ((head[1]! >> 1) & 3) !== 0 &&
      head[2]! >> 4 !== 15
    if (isMpegAudio) return '.mp3'
  }
  // PDF：允许前导字节，在前 1 KiB 中查找 `%PDF-` 标记。
  const pdfProbe = Buffer.from(
    bytes.buffer,
    bytes.byteOffset,
    Math.min(bytes.byteLength, PDF_MAGIC_PROBE_BYTES),
  )
  if (pdfProbe.includes('%PDF-', 0, 'latin1')) return '.pdf'
  // SVG：排除含 NUL 的二进制内容后按 UTF-8 检查根 `<svg` 标记。
  const svgProbe = Buffer.from(
    bytes.buffer,
    bytes.byteOffset,
    Math.min(bytes.byteLength, SVG_MAGIC_PROBE_BYTES),
  )
  if (!svgProbe.includes(0) && SVG_MAGIC_RE.test(svgProbe.toString('utf8'))) return '.svg'
  return null
}

/** 优先按显式 MIME 类型、其次按内容魔数推断应补齐的小写文件扩展名。 */
function inferSpaceFileExtension(
  mimeType: string | null | undefined,
  bytes: Uint8Array,
): string | null {
  const normalizedMime = normalizeSpaceMimeType(mimeType)
  if (normalizedMime) {
    const mapped = SPACE_EXT_BY_MIME[normalizedMime]
    if (mapped) return mapped
  }
  return sniffSpaceFileExtension(bytes)
}

/** A dropped file's name as the inbox keeps it: its base name, without separators or controls. */
function spaceFileName(name: string): string {
  const base = name.split(/[\\/]/).pop() ?? ''
  const clean = base
    // eslint-disable-next-line no-control-regex
    .replace(/[\u0000-\u001f\u007f:*?"<>|]/g, '_')
    .trim()
    .slice(0, SPACE_FILE_NAME_MAX_CHARS)
  if (!clean || clean === '.' || clean === '..' || clean.startsWith('.')) {
    throw invalidParams('Invalid file name')
  }
  return clean
}

/**
 * 归一化存入 Bot inbox 的文件名：
 * - 先执行原有路径剥离、控制字符清洗与非法名拦截；
 * - 若文件名已有有效扩展名，保持原样不重复追加；
 * - 若缺少扩展名，依据 `mimeType` 或文件头魔数补齐小写扩展名，并保证总长度不超上限。
 */
export function resolveSpaceFileName(
  name: string,
  bytes: Uint8Array,
  mimeType?: string | null,
): string {
  const clean = spaceFileName(name)
  if (VALID_FILE_EXTENSION_RE.test(path.extname(clean))) return clean
  const inferred = inferSpaceFileExtension(mimeType, bytes)
  if (!inferred) return clean
  const trimmedStem = clean.replace(/\.+$/, '').trim()
  const maxStemChars = Math.max(1, SPACE_FILE_NAME_MAX_CHARS - inferred.length)
  const stem = trimmedStem.slice(0, maxStemChars).trim()
  if (!stem || stem === '.' || stem === '..' || stem.startsWith('.')) {
    throw invalidParams('Invalid file name')
  }
  return `${stem}${inferred}`
}

function spaceEntry(name: string, size: number, mtimeMs: number): BotWorkspaceEntry {
  return {
    name,
    path: `${BOT_SPACE_FOLDERS.inbox}/${name}`,
    kind: 'file',
    size,
    updatedAt: Math.round(mtimeMs),
  }
}

function compareWorkspaceEntries(a: BotWorkspaceEntry, b: BotWorkspaceEntry): number {
  if (a.kind !== b.kind) return a.kind === 'folder' ? -1 : 1
  return (
    a.name.localeCompare(b.name, undefined, { sensitivity: 'base', numeric: true }) ||
    (a.name < b.name ? -1 : a.name > b.name ? 1 : 0)
  )
}

/**
 * 统计工作区普通文件总字节数（BFS + 受限并发 lstat + 事件循环让出 + 条目/时间预算保护）；
 * 绝不跟随任何符号链接。
 */
export async function scanWorkspaceBytes(
  dir: string,
  options?: WorkspaceBytesScanOptions,
): Promise<WorkspaceBytesScanResult> {
  const maxDepth = Math.max(0, options?.maxDepth ?? MAX_WORKSPACE_WALK_DEPTH)
  const maxEntries = Math.max(0, options?.maxEntries ?? MAX_WORKSPACE_WALK_ENTRIES)
  const maxDurationMs = Math.max(0, options?.maxDurationMs ?? MAX_WORKSPACE_WALK_MS)
  const concurrency = Math.max(1, options?.concurrency ?? WORKSPACE_WALK_CONCURRENCY)
  const yieldEvery = Math.max(1, options?.yieldEvery ?? WORKSPACE_WALK_YIELD_EVERY)
  const now = options?.now ?? (() => Date.now())
  const startedAt = now()
  const isTimedOut = () => now() - startedAt >= maxDurationMs
  const yieldEventLoop = () => new Promise<void>((resolve) => setImmediate(resolve))

  let totalBytes = 0
  let visitedEntries = 0
  let truncated = false
  let opsSinceYield = 0
  const queue: { dir: string; depth: number }[] = [{ dir, depth: 0 }]
  let head = 0

  while (head < queue.length) {
    if (visitedEntries >= maxEntries || isTimedOut()) {
      truncated = true
      break
    }
    const current = queue[head++]!
    let entries
    try {
      entries = await readdir(current.dir, { withFileTypes: true })
    } catch {
      continue
    }

    const files: string[] = []
    let nonFileOps = 0
    for (const entry of entries) {
      if (entry.isSymbolicLink()) continue
      if (visitedEntries >= maxEntries || isTimedOut()) {
        truncated = true
        break
      }
      visitedEntries++
      const full = path.join(current.dir, entry.name)
      if (entry.isDirectory()) {
        nonFileOps++
        if (current.depth < maxDepth) {
          queue.push({ dir: full, depth: current.depth + 1 })
        }
      } else if (entry.isFile()) {
        files.push(full)
      }
    }

    for (let i = 0; i < files.length; i += concurrency) {
      if (isTimedOut()) {
        truncated = true
        break
      }
      const batch = files.slice(i, i + concurrency)
      const sizes = await Promise.all(
        batch.map(async (filePath) => {
          try {
            const info = await lstat(filePath)
            return info.isFile() ? info.size : 0
          } catch {
            // 扫描期间文件可能被并发删除或不可读，安全忽略。
            return 0
          }
        }),
      )
      for (const size of sizes) totalBytes += size
      opsSinceYield += batch.length
      if (opsSinceYield >= yieldEvery) {
        opsSinceYield = 0
        await yieldEventLoop()
      }
    }

    if (truncated) break
    opsSinceYield += nonFileOps
    if (opsSinceYield >= yieldEvery) {
      opsSinceYield = 0
      await yieldEventLoop()
    }
  }

  return { totalBytes, visitedEntries, truncated }
}

/** 采集工作区根目录及三块顶层空间目录的轻量 stat 指纹，用于低开销探测外部增删变更。 */
async function workspaceTopLevelFingerprint(rootReal: string): Promise<string> {
  const targets = [
    rootReal,
    path.join(rootReal, BOT_SPACE_FOLDERS.notes),
    path.join(rootReal, BOT_SPACE_FOLDERS.inbox),
    path.join(rootReal, BOT_SPACE_FOLDERS.temp),
  ]
  const stats = await Promise.all(
    targets.map(async (target) => {
      try {
        const info = await stat(target, { bigint: true })
        return `${info.ino}:${info.mtimeNs}:${info.ctimeNs}:${info.size}`
      } catch {
        return 'missing'
      }
    }),
  )
  return stats.join('|')
}

/** 临时目录中单个顶层条目的扫描快照，用于配额统计与 LRU 淘汰。 */
interface TempEntryStats {
  name: string
  fullPath: string
  isSymbolicLink: boolean
  bytes: number
  /** 条目有效活跃时间：普通文件/软链接取自身 mtime，目录取目录及内部所有子项的最新 mtime。 */
  effectiveMtimeMs: number
}

/** 递归统计临时子目录的真实普通文件字节数与最新活跃时间；绝不跟随任何符号链接。 */
async function inspectTempDir(
  dir: string,
  dirMtimeMs: number,
  depth = 0,
): Promise<{ bytes: number; latestMtimeMs: number }> {
  let bytes = 0
  let latestMtimeMs = dirMtimeMs
  if (depth > MAX_WORKSPACE_WALK_DEPTH) return { bytes, latestMtimeMs }
  let entries
  try {
    entries = await readdir(dir, { withFileTypes: true })
  } catch {
    return { bytes, latestMtimeMs }
  }
  for (const entry of entries) {
    const full = path.join(dir, entry.name)
    const info = await lstat(full).catch(() => null)
    if (!info) continue
    // 绝不跟随符号链接计算外部目标大小或进入外部目录。
    if (info.isSymbolicLink()) continue
    if (info.mtimeMs > latestMtimeMs) latestMtimeMs = info.mtimeMs
    if (info.isDirectory()) {
      const sub = await inspectTempDir(full, info.mtimeMs, depth + 1)
      bytes += sub.bytes
      if (sub.latestMtimeMs > latestMtimeMs) latestMtimeMs = sub.latestMtimeMs
    } else if (info.isFile()) {
      bytes += info.size
    }
  }
  return { bytes, latestMtimeMs }
}

/** 安全移除单个临时条目：软链接仅删除链接本身，并发被删或权限异常时安全降级不抛错。 */
async function removeTempEntry(
  fullPath: string,
  isSymbolicLink: boolean,
): Promise<'removed' | 'missing' | 'failed'> {
  try {
    await rm(fullPath, { recursive: !isSymbolicLink, force: true })
    return 'removed'
  } catch (error) {
    if ((error as NodeJS.ErrnoException).code === 'ENOENT') return 'missing'
    return 'failed'
  }
}

/** A folder's direct children, links that leave the workspace not counted. */
async function countDirectWorkspaceItems(
  dir: string,
  rootReal: string,
  platform: Platform,
): Promise<number> {
  let entries
  try {
    entries = await readdir(dir, { withFileTypes: true })
  } catch {
    return 0
  }
  let count = 0
  for (const entry of entries) {
    if (!entry.isSymbolicLink()) {
      count++
      continue
    }
    try {
      const targetReal = await realpath(path.join(dir, entry.name))
      if (withinWorkspaceRoot(targetReal, rootReal, platform)) count++
    } catch {
      // Dangling link.
    }
  }
  return count
}

async function readText(file: string): Promise<string | null> {
  try {
    return await readFile(file, 'utf8')
  } catch (error) {
    if ((error as NodeJS.ErrnoException).code === 'ENOENT') return null
    throw error
  }
}

/**
 * Grants for a Bot saved before grants existed: each selected project, every project of a whole
 * computer and each extra folder at the old scope (read-only extra folders stay read-only).
 */
function isSafeFolder(path: string): boolean {
  return checkBotExtraFolderSafety(path, inferBotFolderPlatform(path)).ok
}

/** Drops folder grants a hand-edited file points at a dangerous path. */
function safeGrants(grants: BotGrant[]): BotGrant[] {
  return grants.filter((grant) => grant.kind !== 'folder' || isSafeFolder(grant.path))
}

function legacyGrants(o: Record<string, unknown>): BotGrant[] {
  const scope = isPermissionScope(o.scope) ? o.scope : { level: 'edit' as const, web: true }
  let hosts: BotAuthorizedHost[]
  if (Array.isArray(o.authorizedHosts)) {
    hosts = normalizeAuthorizedHosts(o.authorizedHosts.filter(isBotAuthorizedHost)).map((host) => {
      if (!host.extraFolders || host.extraFolders.length === 0) return host
      return { ...host, extraFolders: host.extraFolders.filter((f) => isSafeFolder(f.path)) }
    })
  } else {
    const targets = Array.isArray(o.targets) ? o.targets.filter(isBotTargetRef) : []
    const mode = migrateLegacyBotTargetMode(o.targetMode, targets)
    hosts = authorizedHostsFromLegacy(mode, targets).authorizedHosts
  }
  return grantsFromAuthorizedHosts(hosts, grantLevelOfScope(scope.level))
}

function parseBotJson(raw: unknown): Bot | null {
  if (typeof raw !== 'object' || raw === null || Array.isArray(raw)) return null
  const o = raw as Record<string, unknown>
  if (
    typeof o.id !== 'string' ||
    !BOT_ID_RE.test(o.id) ||
    typeof o.name !== 'string' ||
    o.name.length === 0 ||
    o.name.length > BOT_NAME_CHARS ||
    !isBotHandle(o.handle) ||
    !isAgentId(o.agentId)
  ) {
    return null
  }
  const room = o.roomOf as Partial<NonNullable<Bot['roomOf']>> | undefined
  let roomOf: Bot['roomOf']
  // A damaged binding must never turn a room assistant into a personal Bot.
  if (room !== undefined || isRoomBotId(o.id)) {
    if (
      !isRoomBotId(o.id) ||
      !room ||
      o.specialistOf !== undefined ||
      typeof room.botId !== 'string' ||
      !BOT_ID_RE.test(room.botId) ||
      room.botId === o.id ||
      typeof room.chatId !== 'string' ||
      !/^chat-[a-z0-9]{6,24}$/.test(room.chatId)
    )
      return null
    roomOf = { botId: room.botId, chatId: room.chatId }
  }
  const description =
    typeof o.description === 'string' ? o.description.slice(0, BOT_DESCRIPTION_CHARS) : ''
  const avatar = normalizeBotAvatar(o.avatar) ?? {
    kind: 'preset' as const,
    preset: 'fox' as const,
    palette: 'fox' as const,
  }
  const grants = safeGrants(
    Array.isArray(o.grants) ? normalizeBotGrants(o.grants) : legacyGrants(o),
  )
  // 旧版未标记 limitsVersion: 2 的 bot.json 采用当时强制默认上限，升级后统一迁移为无限制。
  const limits =
    o.limitsVersion === BOT_LIMITS_VERSION
      ? isBotLimits(o.limits)
        ? o.limits
        : normalizeBotLimits(
            typeof o.limits === 'object' && o.limits !== null && !Array.isArray(o.limits)
              ? (o.limits as Partial<Bot['limits']>)
              : undefined,
          )
      : normalizeBotLimits(DEFAULT_BOT_LIMITS)
  const channels = normalizeBotChannels(o.channels)
  const webhooks = normalizeBotWebhooks(o.webhooks)
  const createdAt =
    typeof o.createdAt === 'number' && Number.isFinite(o.createdAt) ? o.createdAt : 0
  const updatedAt =
    typeof o.updatedAt === 'number' && Number.isFinite(o.updatedAt) ? o.updatedAt : createdAt
  const createdBy = normalizeBotCreatedBy(o.createdBy, createdAt)
  const lastWorkAt = isTime(o.lastWorkAt) ? o.lastWorkAt : undefined
  const idleDismissedAt = isTime(o.idleDismissedAt) ? o.idleDismissedAt : undefined
  const roleChangedAt = isTime(o.roleChangedAt) ? o.roleChangedAt : undefined
  const notify = normalizeBotNotify(o.notify)
  const collab = normalizeBotCollab(o.collab)
  const mainSessionId =
    typeof o.mainSessionId === 'string' && o.mainSessionId.length > 0 ? o.mainSessionId : null
  const defaultChatId =
    typeof o.defaultChatId === 'string' && o.defaultChatId.length > 0 ? o.defaultChatId : undefined
  const chats = normalizeBotChats(o.chats, { mainSessionId, defaultChatId, createdAt })
  const resolvedDefault = botDefaultChat({ chats, mainSessionId, defaultChatId, createdAt })
  return {
    id: o.id,
    name: o.name,
    handle: o.handle,
    description,
    avatar,
    agentId: o.agentId,
    model: typeof o.model === 'string' && o.model.length > 0 ? o.model : null,
    effort: typeof o.effort === 'string' && o.effort.length > 0 ? o.effort : null,
    grants,
    limits,
    ...(Object.keys(channels).length > 0 ? { channels } : {}),
    ...(webhooks.length > 0 ? { webhooks } : {}),
    paused: o.paused === true,
    mainSessionId: resolvedDefault?.sessionId ?? mainSessionId,
    ...(defaultChatId ? { defaultChatId } : {}),
    chats,
    ...(isBotGrantLevel(o.chatLevel) ? { chatLevel: o.chatLevel } : {}),
    ...(o.chatLevel === 'full' && o.personalLevelOnly === true ? { personalLevelOnly: true } : {}),
    // Kept only once a switch is off, so a Bot with every one on stores none.
    ...(Object.values(notify).includes(false) ? { notify } : {}),
    // Kept only once it differs from a new Bot's, so a Bot saved before it loads unchanged.
    ...(isDefaultBotCollab(collab) ? {} : { collab }),
    // Only a missing setting takes the default. Never promote a malformed record or a specialist.
    ...(!o.specialistOf && !roomOf
      ? {
          coordination: coordinationDefaults(
            parseBotCoordination(o.coordination) ?? { enabled: o.coordination === undefined },
          ),
        }
      : {}),
    // Kept only when explicitly turned on so new and legacy Bots default to `bot_private`.
    ...(o.showWorkInProjects === true ? { showWorkInProjects: true } : {}),
    ...(roleChangedAt !== undefined ? { roleChangedAt } : {}),
    ...(o.unread === true ? { unread: true } : {}),
    ...(createdBy ? { createdBy } : {}),
    ...(roomOf
      ? {
          roomOf,
          grants: [],
          collab: { private: true, acceptHandoffs: false, exceptions: [roomOf.botId] },
        }
      : {}),
    ...(typeof o.specialistOf === 'string' && o.specialistOf
      ? { specialistOf: o.specialistOf }
      : {}),
    ...(lastWorkAt !== undefined ? { lastWorkAt } : {}),
    ...(idleDismissedAt !== undefined ? { idleDismissedAt } : {}),
    createdAt,
    updatedAt,
  }
}

const LEGACY_BOT_KEYS = [
  'authorizedHosts',
  'unassignedTargetPolicy',
  'legacyExpandAllPending',
  'targetMode',
  'targets',
  'scope',
  'ownerPermissionMode',
] as const

/** A Bot as written to bot.json, without the fields grants replaced, its main chat in step. */
function storedBot(bot: Bot) {
  const copy = { ...bot, limitsVersion: BOT_LIMITS_VERSION } as Bot & {
    limitsVersion: number
  } & Partial<Record<(typeof LEGACY_BOT_KEYS)[number], unknown>>
  for (const key of LEGACY_BOT_KEYS) delete copy[key]
  const chats = botChats(bot)
  const def = botDefaultChat({ ...bot, chats })
  copy.chats = chats
  copy.mainSessionId = def?.sessionId ?? null
  if (def && def.sessionId !== null) copy.defaultChatId = def.id
  else if (bot.defaultChatId) copy.defaultChatId = bot.defaultChatId
  else delete copy.defaultChatId
  // Omission is the old default. Null records an explicit choice to follow the agent.
  return { ...copy, chatLevel: copy.chatLevel ?? null }
}

function parseRequest(raw: unknown): BotRequest | null {
  if (typeof raw !== 'object' || raw === null || Array.isArray(raw)) return null
  const o = raw as Record<string, unknown>
  const status = BOT_REQUEST_STATUSES.find((value) => value === o.status)
  if (
    typeof o.id !== 'string' ||
    typeof o.botId !== 'string' ||
    !BOT_ID_RE.test(o.botId) ||
    typeof o.title !== 'string' ||
    typeof o.prompt !== 'string' ||
    typeof o.projectPath !== 'string' ||
    typeof o.projectName !== 'string' ||
    !isAgentId(o.agentId) ||
    !status
  ) {
    return null
  }
  const source =
    typeof o.source === 'object' && o.source !== null
      ? (o.source as BotRequest['source'])
      : { kind: 'main' as const }
  const followUp = (id: unknown) => typeof id === 'string' && /^ho-[a-f0-9]{32}$/.test(id)
  if (
    (source.addressClaim !== undefined && !followUp(source.addressClaim)) ||
    (source.addressTurns !== undefined &&
      (!Array.isArray(source.addressTurns) || !source.addressTurns.every(followUp))) ||
    (source.addressSince !== undefined && !Number.isSafeInteger(source.addressSince))
  )
    return null
  const platform =
    o.targetPlatform === 'darwin' || o.targetPlatform === 'win32' || o.targetPlatform === 'linux'
      ? o.targetPlatform
      : 'darwin'
  const scope = isPermissionScope(o.scope) ? o.scope : { level: 'edit' as const, web: true }
  const delivery = parseBotDelivery(o.delivery)
  const taskControl = BOT_TASK_CONTROL_STATES.find((state) => state === o.taskControl)
  const gate = storedGate(o.gate) ? o.gate : null
  const acceptance = storedReview(o.acceptance) ? o.acceptance : null
  if ((o.gate !== undefined && !gate) || (o.acceptance !== undefined && !acceptance)) return null
  const reviewOf = o.reviewOf as BotRequest['reviewOf']
  if (
    o.reviewOf !== undefined &&
    (!reviewOf ||
      typeof reviewOf.requestId !== 'string' ||
      !Number.isSafeInteger(reviewOf.revision) ||
      typeof reviewOf.version !== 'string')
  )
    return null
  return {
    ...(taskControl ? { taskControl } : {}),
    ...(acceptance ? { acceptance } : {}),
    ...(gate ? { gate } : {}),
    ...(o.launch === 'claiming' || o.launch === 'unknown' ? { launch: o.launch } : {}),
    ...(reviewOf ? { reviewOf } : {}),
    ...(typeof o.checkFor === 'string' && o.checkFor.length && o.checkFor.length <= 256
      ? { checkFor: o.checkFor }
      : {}),
    ...(typeof o.itemId === 'string' ? { itemId: o.itemId } : {}),
    ...(Array.isArray(o.itemConstraints) &&
    o.itemConstraints.every((s) => typeof s === 'string' && s.length <= 2000)
      ? { itemConstraints: o.itemConstraints }
      : {}),
    id: o.id,
    botId: o.botId,
    title: o.title,
    prompt: o.prompt,
    source,
    targetHostId: typeof o.targetHostId === 'string' ? o.targetHostId : null,
    targetHostName: typeof o.targetHostName === 'string' ? o.targetHostName : 'This computer',
    targetPlatform: platform,
    projectPath: o.projectPath,
    projectName: o.projectName,
    ...(o.extraFolder === true ? { extraFolder: true } : {}),
    ...(isBotFolderAccess(o.folderAccess) ? { folderAccess: o.folderAccess } : {}),
    ...(o.workspace === true ? { workspace: true as const } : {}),
    ...(typeof o.parentRequestId === 'string' && o.parentRequestId.length > 0
      ? { parentRequestId: o.parentRequestId }
      : {}),
    ...(o.handedOff === true ? { handedOff: true as const } : {}),
    ...(Array.isArray(o.handoffChain) && o.handoffChain.length > 0
      ? { handoffChain: parseChain(o.handoffChain, null, o.botId) }
      : {}),
    ...(o.handoffOrigin === 'routine' ? { handoffOrigin: 'routine' as const } : {}),
    agentId: o.agentId,
    model: typeof o.model === 'string' ? o.model : null,
    ...(typeof o.effort === 'string' && o.effort.length > 0 ? { effort: o.effort } : {}),
    scope,
    ...(isWorkflowPermissionMode(o.permissionMode) ? { permissionMode: o.permissionMode } : {}),
    ...(isBotGrantLevel(o.level) ? { level: o.level } : {}),
    ...(o.once === true ? { once: true as const } : {}),
    ...(typeof o.requestedMode === 'string' && o.requestedMode.length > 0
      ? { requestedMode: o.requestedMode }
      : {}),
    ...(typeof o.serviceTier === 'string' && o.serviceTier.length > 0
      ? { serviceTier: o.serviceTier }
      : {}),
    ...(isBotWorkVisibility(o.visibility) ? { visibility: o.visibility } : {}),
    worktree: o.worktree === true,
    ...(Array.isArray(o.repositories) &&
    o.repositories.length > 0 &&
    o.repositories.every((item) => typeof item === 'string' && item.trim() !== '')
      ? { repositories: o.repositories.map((item) => item.trim()) }
      : {}),
    branch: typeof o.branch === 'string' ? o.branch : null,
    sessionId: typeof o.sessionId === 'string' ? o.sessionId : null,
    status,
    summary: typeof o.summary === 'string' ? o.summary : null,
    error: typeof o.error === 'string' ? o.error : null,
    dedupKey: typeof o.dedupKey === 'string' ? o.dedupKey : null,
    createdAt: typeof o.createdAt === 'number' ? o.createdAt : 0,
    updatedAt: typeof o.updatedAt === 'number' ? o.updatedAt : 0,
    startedAt: typeof o.startedAt === 'number' ? o.startedAt : null,
    endedAt: typeof o.endedAt === 'number' ? o.endedAt : null,
    ...(typeof o.workedMs === 'number' && Number.isFinite(o.workedMs) && o.workedMs > 0
      ? { workedMs: o.workedMs }
      : {}),
    ...(isTime(o.waitingSince) ? { waitingSince: o.waitingSince } : {}),
    ...(isTime(o.waitingUserSince) ? { waitingUserSince: o.waitingUserSince } : {}),
    ...(isRecord(o.approvalWait) &&
    typeof o.approvalWait.requestId === 'string' &&
    o.approvalWait.requestId.length <= 256 &&
    typeof o.approvalWait.revision === 'number' &&
    Number.isSafeInteger(o.approvalWait.revision) &&
    o.approvalWait.revision > 0
      ? { approvalWait: { requestId: o.approvalWait.requestId, revision: o.approvalWait.revision } }
      : {}),
    ...(isTime(o.askedAt) ? { askedAt: o.askedAt } : {}),
    ...(isTime(o.releasedAt) ? { releasedAt: o.releasedAt } : {}),
    ...(isTime(o.cutAt) ? { cutAt: o.cutAt } : {}),
    ...(o.status === 'running' && isTime(o.continuesAt) ? { continuesAt: o.continuesAt } : {}),
    ...(isTime(o.reconnectedAt) ? { reconnectedAt: o.reconnectedAt } : {}),
    ...(typeof o.interruptions === 'number' &&
    Number.isInteger(o.interruptions) &&
    o.interruptions > 0
      ? { interruptions: o.interruptions }
      : {}),
    archivedAt: typeof o.archivedAt === 'number' ? o.archivedAt : null,
    ...(typeof o.taskId === 'string' && o.taskId.length > 0 ? { taskId: o.taskId } : {}),
    ...(typeof o.attempt === 'number' && Number.isInteger(o.attempt) && o.attempt > 1
      ? { attempt: o.attempt }
      : {}),
    ...(typeof o.supersededBy === 'string' && o.supersededBy.length > 0
      ? { supersededBy: o.supersededBy }
      : {}),
    ...(typeof o.waitsFor === 'string' && o.waitsFor.length > 0 ? { waitsFor: o.waitsFor } : {}),
    ...(o.waitsForWriter === true && typeof o.waitsFor === 'string' && o.waitsFor.length > 0
      ? { waitsForWriter: true as const }
      : {}),
    ...(isTime(o.queuedSince) ? { queuedSince: o.queuedSince } : {}),
    ...(typeof o.queueAt === 'number' && Number.isFinite(o.queueAt) ? { queueAt: o.queueAt } : {}),
    ...(o.inPlace === true ? { inPlace: true as const } : {}),
    ...(delivery ? { delivery } : {}),
  }
}

/** A stored Bot definition read from untrusted input, or null when it is not one. */
export function parseMovedBot(raw: unknown): Bot | null {
  return parseBotJson(raw)
}

/** A stored work request read from untrusted input, or null when it is not one. */
export function parseMovedRequest(raw: unknown): BotRequest | null {
  return parseRequest(raw)
}

/** Whether a path from another computer stays inside the folder it is written to. */
export function isSafeMovePath(relPath: string): boolean {
  if (relPath.length === 0 || relPath.length > 1024) return false
  if (relPath.startsWith('/') || relPath.includes('\\') || relPath.includes('\0')) return false
  return relPath
    .split('/')
    .every((part) => part.length > 0 && part !== '.' && part !== '..' && !/^[a-z]:$/i.test(part))
}

/**
 * Reads every regular file under `root` for a move or an export, skipping links; refuses once the
 * files pass `budget.left` bytes, which it lowers, naming `limit` as the most they may take.
 */
export async function collectMoveFiles(
  root: string,
  budget: { left: number },
  limit = BOT_MOVE_MAX_BYTES,
): Promise<BotMoveFile[]> {
  const files: BotMoveFile[] = []
  const walk = async (dir: string, prefix: string): Promise<void> => {
    let entries
    try {
      entries = await readdir(dir, { withFileTypes: true })
    } catch (error) {
      if ((error as NodeJS.ErrnoException).code === 'ENOENT') return
      throw error
    }
    for (const entry of entries) {
      const rel = prefix ? `${prefix}/${entry.name}` : entry.name
      const full = path.join(dir, entry.name)
      if (entry.isDirectory()) await walk(full, rel)
      else if (entry.isFile()) {
        const bytes = await readFile(full)
        budget.left -= bytes.byteLength
        if (budget.left < 0) {
          throw new Error(`The Bot's files are larger than ${Math.round(limit / 1024 / 1024)} MB.`)
        }
        files.push({ path: rel, data: bytes.toString('base64') })
      }
    }
  }
  await walk(root, '')
  return files
}

/** Writes files another computer sent under `root`, refusing any path that leaves it. */
export async function writeMoveFiles(root: string, files: readonly BotMoveFile[]): Promise<void> {
  for (const file of files) {
    if (!isSafeMovePath(file.path)) throw invalidParams(`Unsafe path in moved files: ${file.path}`)
  }
  await mkdir(root, { recursive: true })
  for (const file of files) {
    const target = path.join(root, ...file.path.split('/'))
    await mkdir(path.dirname(target), { recursive: true })
    await writeFile(target, Buffer.from(file.data, 'base64'))
  }
}

function isTime(value: unknown): value is number {
  return typeof value === 'number' && Number.isFinite(value) && value > 0
}

function parseHandoff(raw: unknown): BotHandoffRecord | null {
  if (typeof raw !== 'object' || raw === null || Array.isArray(raw)) return null
  const o = raw as Record<string, unknown>
  if (
    typeof o.id !== 'string' ||
    o.id.length === 0 ||
    typeof o.botId !== 'string' ||
    !BOT_ID_RE.test(o.botId) ||
    typeof o.sourceSessionId !== 'string' ||
    o.sourceSessionId.length === 0 ||
    typeof o.entryId !== 'string' ||
    o.entryId.length === 0 ||
    (o.phase !== 'awaiting_main' &&
      o.phase !== 'waiting_requests' &&
      o.phase !== 'awaiting_summary')
  ) {
    return null
  }
  const seen = new Set<string>()
  const requestIds: string[] = []
  if (Array.isArray(o.requestIds)) {
    for (const item of o.requestIds) {
      if (typeof item === 'string' && item.length > 0 && !seen.has(item)) {
        seen.add(item)
        requestIds.push(item)
      }
    }
  }
  const createdAt =
    typeof o.createdAt === 'number' && Number.isFinite(o.createdAt) ? o.createdAt : 0
  const updatedAt =
    typeof o.updatedAt === 'number' && Number.isFinite(o.updatedAt) ? o.updatedAt : createdAt
  const prompt = typeof o.prompt === 'string' ? o.prompt : ''
  const fromBotId =
    typeof o.fromBotId === 'string' && BOT_ID_RE.test(o.fromBotId) ? o.fromBotId : null
  return {
    id: o.id,
    ...(isAddressLink(o.address) ? { address: o.address } : {}),
    ...(o.awaitingDispatch === true ? { awaitingDispatch: true } : {}),
    ...(typeof o.messageId === 'string' ? { messageId: o.messageId } : {}),
    botId: o.botId,
    sourceSessionId: o.sourceSessionId,
    entryId: o.entryId,
    prompt,
    phase: o.phase,
    requestIds,
    // A hand-off saved before levels existed stays read-only rather than reaching the grant.
    callerLevel: isBotGrantLevel(o.callerLevel) ? o.callerLevel : 'read',
    fromBotId,
    title: botHandoffTitle(typeof o.title === 'string' ? o.title : null, prompt),
    chain: parseChain(o.chain, fromBotId, o.botId),
    origin: o.origin === 'routine' ? 'routine' : 'owner',
    ...(typeof o.requestId === 'string' && o.requestId.length > 0
      ? { requestId: o.requestId }
      : {}),
    createdAt,
    updatedAt,
  }
}

/**
 * A hand-off's chain as stored, ending with the Bot it went to; one saved before chains were kept
 * holds the Bot that handed it, when known, and the Bot it went to.
 */
function parseChain(raw: unknown, fromBotId: string | null, botId: string): string[] {
  const chain: string[] = []
  if (Array.isArray(raw)) {
    for (const id of raw) {
      if (typeof id === 'string' && BOT_ID_RE.test(id) && !chain.includes(id)) chain.push(id)
    }
  }
  if (chain.length === 0 && fromBotId) chain.push(fromBotId)
  const at = chain.indexOf(botId)
  if (at >= 0) chain.splice(at, 1)
  chain.push(botId)
  return chain
}

function parseHandoffView(raw: unknown): BotHandoffView | null {
  if (typeof raw !== 'object' || raw === null || Array.isArray(raw)) return null
  const o = raw as Record<string, unknown>
  if (
    typeof o.id !== 'string' ||
    o.id.length === 0 ||
    typeof o.toBotId !== 'string' ||
    !BOT_ID_RE.test(o.toBotId) ||
    typeof o.fromSessionId !== 'string' ||
    typeof o.title !== 'string' ||
    (o.status !== 'running' && o.status !== 'completed' && o.status !== 'failed') ||
    typeof o.createdAt !== 'number' ||
    !Number.isFinite(o.createdAt)
  ) {
    return null
  }
  const fromBotId =
    typeof o.fromBotId === 'string' && BOT_ID_RE.test(o.fromBotId) ? o.fromBotId : null
  return {
    id: o.id,
    fromBotId,
    ...(isAddressLink(o.address) ? { address: o.address } : {}),
    ...(typeof o.requestId === 'string' ? { requestId: o.requestId } : {}),
    ...(typeof o.entryId === 'string' ? { entryId: o.entryId } : {}),
    ...(typeof o.messageId === 'string' ? { messageId: o.messageId } : {}),
    ...(typeof o.groupReportId === 'string' && isBotReportId(o.groupReportId)
      ? { groupReportId: o.groupReportId }
      : {}),
    ...(o.groupReport === 'pending' ||
    o.groupReport === 'sent' ||
    o.groupReport === 'uncertain' ||
    o.groupReport === 'suppressed'
      ? { groupReport: o.groupReport }
      : {}),
    toBotId: o.toBotId,
    fromSessionId: o.fromSessionId,
    title: o.title.slice(0, BOT_HANDOFF_TITLE_CHARS),
    chain: parseChain(o.chain, fromBotId, o.toBotId),
    // A hand-off kept only once it ended never stays running.
    status: o.status === 'running' ? 'failed' : o.status,
    createdAt: o.createdAt,
    endedAt: typeof o.endedAt === 'number' && Number.isFinite(o.endedAt) ? o.endedAt : null,
  }
}

/** 工作区总字节内存缓存项。 */
interface WorkspaceBytesCacheEntry {
  rootReal: string
  fingerprint: string
  totalBytes: number
  updatedAt: number
  truncated: boolean
}

/** 进行中的工作区体积扫描去重记录。 */
interface WorkspaceBytesInFlightEntry {
  rootReal: string
  fingerprint: string
  generation: number
  promise: Promise<number>
}

/** File-backed storage for Bot configs, ROLE.md files, avatars, and dispatch ledger. */
export class BotStorage {
  private readonly recovery = new BotRecoveryFiles()
  readonly botsRoot: string
  private readonly roomRequestsFile: string
  private readonly roomHandoffsFile: string
  readonly requestsFile: string
  readonly handoffsFile: string
  readonly runtimeFile: string
  private readonly workspaceBytesCacheTtlMs: number
  private readonly workspaceScanOptions?: WorkspaceBytesScanOptions
  private readonly now: () => number
  private readonly workspaceBytesCache = new Map<string, WorkspaceBytesCacheEntry>()
  private readonly workspaceBytesInFlight = new Map<string, WorkspaceBytesInFlightEntry>()
  private readonly workspaceBytesGeneration = new Map<string, number>()

  constructor(
    userDataPath: string,
    private readonly log: LogFn,
    options?: BotStorageOptions,
  ) {
    this.botsRoot = path.join(userDataPath, 'bots')
    this.roomRequestsFile = path.join(userDataPath, 'state', 'bots-room-requests.json')
    this.roomHandoffsFile = path.join(userDataPath, 'state', 'bots-room-handoffs.json')
    this.requestsFile = path.join(userDataPath, 'state', 'bots-requests.json')
    this.handoffsFile = path.join(userDataPath, 'state', 'bots-handoffs.json')
    this.runtimeFile = path.join(userDataPath, 'state', 'bots-runtime.json')
    this.workspaceBytesCacheTtlMs = Math.max(
      0,
      options?.workspaceBytesCacheTtlMs ?? WORKSPACE_BYTES_CACHE_TTL_MS,
    )
    this.workspaceScanOptions = options?.workspaceScanOptions
    this.now = options?.now ?? (() => Date.now())
  }

  /** 失效指定 Bot 的工作区体积缓存并单调递增代际，防止在途旧扫描结果回写污染缓存。 */
  invalidateWorkspaceBytesCache(botId: string): void {
    this.workspaceBytesCache.delete(botId)
    this.workspaceBytesInFlight.delete(botId)
    this.workspaceBytesGeneration.set(botId, (this.workspaceBytesGeneration.get(botId) ?? 0) + 1)
  }

  /** 读取工作区总字节数：命中未过期缓存直接返回，否则合并并发扫描并在安全预算内刷新缓存。 */
  private async readWorkspaceBytes(botId: string, rootReal: string): Promise<number> {
    const now = this.now()
    const fingerprint = await workspaceTopLevelFingerprint(rootReal)
    const cached = this.workspaceBytesCache.get(botId)
    if (
      cached &&
      cached.rootReal === rootReal &&
      cached.fingerprint === fingerprint &&
      now - cached.updatedAt < this.workspaceBytesCacheTtlMs
    ) {
      return cached.totalBytes
    }

    const existing = this.workspaceBytesInFlight.get(botId)
    if (existing && existing.rootReal === rootReal && existing.fingerprint === fingerprint) {
      return existing.promise
    }

    const generation = this.workspaceBytesGeneration.get(botId) ?? 0
    const promise = scanWorkspaceBytes(rootReal, {
      ...this.workspaceScanOptions,
      now: this.workspaceScanOptions?.now ?? this.now,
    })
      .then((result) => {
        if ((this.workspaceBytesGeneration.get(botId) ?? 0) === generation) {
          this.workspaceBytesCache.set(botId, {
            rootReal,
            fingerprint,
            totalBytes: result.totalBytes,
            updatedAt: this.now(),
            truncated: result.truncated,
          })
        }
        return result.totalBytes
      })
      .finally(() => {
        const active = this.workspaceBytesInFlight.get(botId)
        if (active?.promise === promise) {
          this.workspaceBytesInFlight.delete(botId)
        }
      })

    this.workspaceBytesInFlight.set(botId, { rootReal, fingerprint, generation, promise })
    return promise
  }

  /** Directory holding a single Bot's files. */
  botDir(botId: string): string {
    if (!BOT_ID_RE.test(botId)) throw new Error(`Invalid botId: ${botId}`)
    // Old clients discover every bot-* folder, even when they do not know roomOf.
    return path.join(this.botsRoot, isRoomBotId(botId) ? botId.slice('bot-'.length) : botId)
  }

  /** Bot 角色文档 ROLE.md 的磁盘绝对路径。 */
  roleFilePath(botId: string): string {
    return path.join(this.botDir(botId), 'ROLE.md')
  }

  /** 读取 ROLE.md 的磁盘 stat 元数据指纹；文件不存在时返回 exists=false。 */
  async statRole(botId: string): Promise<BotRoleStat> {
    try {
      const info = await stat(this.roleFilePath(botId), { bigint: true })
      return {
        exists: true,
        mtimeMs: Number(info.mtimeNs) / 1_000_000,
        mtimeNs: info.mtimeNs,
        ctimeNs: info.ctimeNs,
        size: info.size,
        ino: info.ino,
      }
    } catch (error) {
      if ((error as NodeJS.ErrnoException).code === 'ENOENT') return { ...MISSING_ROLE_STAT }
      throw error
    }
  }

  /** 从磁盘读取 ROLE.md 最新内容、stat 指纹与 SHA-256 哈希快照。 */
  async readRole(botId: string): Promise<BotRoleSnapshot> {
    // 先 stat 再 readFile：即便期间发生并发修改，旧 stat 也只会触发下次重读，绝不会漏检新内容。
    const fileStat = await this.statRole(botId)
    const checkedAt = Date.now()
    if (!fileStat.exists) {
      return {
        ...MISSING_ROLE_STAT,
        markdown: '',
        hash: hashRoleMarkdown(''),
        checkedAt,
      }
    }
    const rawText = await readText(this.roleFilePath(botId))
    if (rawText === null) {
      return {
        ...MISSING_ROLE_STAT,
        markdown: '',
        hash: hashRoleMarkdown(''),
        checkedAt,
      }
    }
    return {
      ...fileStat,
      markdown: rawText.slice(0, BOT_ROLE_CHARS),
      hash: hashRoleMarkdown(rawText),
      checkedAt,
    }
  }

  /** Physically isolated empty workspace directory for the Bot's main conversation. */
  workspaceDir(botId: string): string {
    return path.join(this.botDir(botId), 'workspace')
  }

  /** Ensures the Bot's isolated workspace exists, with a folder for each part of its space. */
  async ensureWorkspace(botId: string): Promise<string> {
    const dir = this.workspaceDir(botId)
    await mkdir(dir, { recursive: true })
    await Promise.all(
      Object.values(BOT_SPACE_FOLDERS).map((folder) =>
        mkdir(path.join(dir, folder), { recursive: true }).catch(() => {}),
      ),
    )
    return dir
  }

  /** Where a Bot saves the files it hands back with a job: a folder of its notes for that job. */
  handoffFilesDir(botId: string, handoffId: string): string {
    if (!/^[A-Za-z0-9_-]{1,80}$/.test(handoffId)) throw new Error(`Invalid hand-off: ${handoffId}`)
    return path.join(this.workspaceDir(botId), BOT_SPACE_FOLDERS.notes, 'handoffs', handoffId)
  }

  /**
   * The files a Bot saved for a job it was handed, at the top of that job's folder: plain files
   * only, never a link, at most `max`, by name.
   */
  async listHandoffFiles(
    botId: string,
    handoffId: string,
    platform: Platform,
    max: number,
  ): Promise<{ name: string; path: string; bytes: number; absolute: string }[]> {
    const dir = this.handoffFilesDir(botId, handoffId)
    let rootReal: string
    let dirReal: string
    try {
      rootReal = await realpath(this.workspaceDir(botId))
      dirReal = await realpath(dir)
    } catch {
      return []
    }
    // A folder replaced by a link out of the space hands nothing back.
    if (!isInside(dirReal, rootReal, platform)) return []
    let names: string[]
    try {
      names = (await readdir(dirReal)).filter((name) => !name.startsWith('.')).sort()
    } catch {
      return []
    }
    const rel = `${BOT_SPACE_FOLDERS.notes}/handoffs/${handoffId}`
    const files: { name: string; path: string; bytes: number; absolute: string }[] = []
    for (const name of names) {
      if (files.length >= max) break
      const absolute = path.join(dirReal, name)
      const info = await lstat(absolute).catch(() => null)
      if (!info?.isFile()) continue
      files.push({ name, path: `${rel}/${name}`, bytes: info.size, absolute })
    }
    return files
  }

  /** The three parts of a Bot's space, each with its top-level entries. */
  async listSpace(botId: string, platform: Platform): Promise<BotSpaceList> {
    const rootReal = await realpath(await this.ensureWorkspace(botId))
    const part = async (folder: string): Promise<BotWorkspaceEntry[]> => {
      const target = path.join(rootReal, folder)
      let real: string
      try {
        real = await realpath(target)
      } catch {
        return []
      }
      // A part replaced by a link out of the space lists nothing.
      if (!withinWorkspaceRoot(real, rootReal, platform)) return []
      return listWorkspaceDir(real, folder, rootReal, platform)
    }
    const folders = new Set(Object.values(BOT_SPACE_FOLDERS))
    const [root, notes, inbox, temp, totalBytes] = await Promise.all([
      listWorkspaceDir(rootReal, '', rootReal, platform),
      part(BOT_SPACE_FOLDERS.notes),
      part(BOT_SPACE_FOLDERS.inbox),
      part(BOT_SPACE_FOLDERS.temp),
      this.readWorkspaceBytes(botId, rootReal),
    ])
    const loose = root.filter((entry) => !folders.has(entry.name) && !entry.name.startsWith('.'))
    return {
      botId,
      displayPath: rootReal,
      totalBytes,
      notes: [...notes, ...loose].sort(compareWorkspaceEntries),
      inbox,
      temp,
    }
  }

  /**
   * Saves a file the user handed the Bot into its inbox, under a name of its own when one is
   * taken; the same name with the same size is the same file and is not saved twice.
   */
  async addToSpace(
    botId: string,
    name: string,
    bytes: Uint8Array,
    platform: Platform,
    mimeType?: string | null,
  ): Promise<BotWorkspaceEntry> {
    const clean = resolveSpaceFileName(name, bytes, mimeType)
    if (bytes.byteLength > BOT_SPACE_ADD_MAX_BYTES) {
      throw invalidParams('File is too large for the Bot space')
    }
    const rootReal = await realpath(await this.ensureWorkspace(botId))
    const inboxReal = await realpath(path.join(rootReal, BOT_SPACE_FOLDERS.inbox))
    if (!withinWorkspaceRoot(inboxReal, rootReal, platform)) {
      throw invalidParams('Path escapes Bot workspace via symlink')
    }
    const ext = path.extname(clean)
    const stem = clean.slice(0, clean.length - ext.length)
    for (let n = 1; n < 100; n++) {
      const candidate = n === 1 ? clean : `${stem} (${n})${ext}`
      const target = path.join(inboxReal, candidate)
      const existing = await lstat(target).catch(() => null)
      if (existing) {
        if (existing.isFile() && existing.size === bytes.byteLength) {
          return spaceEntry(candidate, existing.size, existing.mtimeMs)
        }
        continue
      }
      try {
        await writeFile(target, bytes, { flag: 'wx' })
      } catch (error) {
        if ((error as NodeJS.ErrnoException).code === 'EEXIST') continue
        throw error
      }
      this.invalidateWorkspaceBytesCache(botId)
      return spaceEntry(candidate, bytes.byteLength, Date.now())
    }
    throw new Error('Too many files of the same name in the Bot space')
  }

  /**
   * 清理 Bot 临时目录（workspace/tmp）：
   * 1. 先按 `keepMs` 移除已过期顶层条目；
   * 2. 若剩余总字节数超过 `maxBytes`（默认 256 MiB），跳过热保护窗口内的条目并按有效 mtime 从旧到新 LRU 淘汰。
   * 返回本次实际移除的顶层条目数量。
   */
  async sweepTemp(
    botId: string,
    now: number,
    keepMs: number,
    platform: Platform,
    options?: SweepTempOptions,
  ): Promise<number> {
    // A startup sweep can outlive the Bot. Never create directories while cleaning them.
    let rootReal: string
    try {
      rootReal = await realpath(this.workspaceDir(botId))
    } catch (error) {
      if ((error as NodeJS.ErrnoException).code === 'ENOENT') return 0
      throw error
    }
    const tempPath = path.join(rootReal, BOT_SPACE_FOLDERS.temp)
    const tempInfo = await lstat(tempPath).catch(() => null)
    // 绝不跟随被替换为符号链接的 tmp 目录，防止越界删除外部数据。
    if (!tempInfo || tempInfo.isSymbolicLink() || !tempInfo.isDirectory()) return 0
    const tempReal = await realpath(tempPath)
    if (!withinWorkspaceRoot(tempReal, rootReal, platform)) return 0

    const maxBytes =
      options?.maxBytes === undefined || Number.isNaN(options.maxBytes)
        ? DEFAULT_TEMP_MAX_BYTES
        : Math.max(0, options.maxBytes)
    const hotProtectMs =
      options?.hotProtectMs === undefined || !Number.isFinite(options.hotProtectMs)
        ? DEFAULT_TEMP_HOT_PROTECT_MS
        : Math.max(0, options.hotProtectMs)

    const items = await readdir(tempReal, { withFileTypes: true }).catch(() => [])
    let removed = 0
    let totalBytes = 0
    const remaining: TempEntryStats[] = []

    // 阶段 1：保留原有按 keepMs 清理过期条目的行为，并统计剩余条目的体积与有效活跃时间。
    for (const item of items) {
      const fullPath = path.join(tempReal, item.name)
      const info = await lstat(fullPath).catch(() => null)
      if (!info) continue
      const isSymbolicLink = info.isSymbolicLink()
      if (now - info.mtimeMs >= keepMs) {
        const outcome = await removeTempEntry(fullPath, isSymbolicLink)
        if (outcome === 'removed') removed++
        continue
      }

      let bytes = 0
      let effectiveMtimeMs = info.mtimeMs
      if (!isSymbolicLink) {
        if (info.isDirectory()) {
          const stats = await inspectTempDir(fullPath, info.mtimeMs)
          bytes = stats.bytes
          effectiveMtimeMs = stats.latestMtimeMs
        } else if (info.isFile()) {
          bytes = info.size
        }
      }
      totalBytes += bytes
      remaining.push({
        name: item.name,
        fullPath,
        isSymbolicLink,
        bytes,
        effectiveMtimeMs,
      })
    }

    // 阶段 2：剩余体积超配额时，仅对非热条目按有效活跃时间从旧到新执行 LRU 淘汰。
    if (totalBytes > maxBytes) {
      const candidates = remaining
        .filter((entry) => now - entry.effectiveMtimeMs >= hotProtectMs)
        .sort(
          (a, b) =>
            a.effectiveMtimeMs - b.effectiveMtimeMs ||
            (a.name < b.name ? -1 : a.name > b.name ? 1 : 0),
        )
      for (const entry of candidates) {
        if (totalBytes <= maxBytes) break
        const outcome = await removeTempEntry(entry.fullPath, entry.isSymbolicLink)
        if (outcome === 'removed') {
          removed++
          totalBytes -= entry.bytes
        } else if (outcome === 'missing') {
          totalBytes -= entry.bytes
        }
      }
    }

    if (removed > 0) this.invalidateWorkspaceBytesCache(botId)
    return removed
  }

  /**
   * Resolves a workspace-relative path to its real path: checked lexically first, then again after
   * `realpath`, so no link leads out of the workspace.
   */
  private async resolveExistingWorkspaceTarget(
    botId: string,
    relPath: string | undefined,
    platform: Platform,
  ): Promise<{ rootReal: string; targetReal: string; relPosix: string }> {
    const rootDir = await this.ensureWorkspace(botId)
    const rootReal = await realpath(rootDir)
    const segments = splitWorkspaceRelPath(relPath, platform)
    if (segments.length === 0) {
      return { rootReal, targetReal: rootReal, relPosix: '' }
    }
    const candidate = path.resolve(rootReal, ...segments)
    if (!withinWorkspaceRoot(candidate, rootReal, platform)) {
      throw invalidParams('Path escapes Bot workspace')
    }
    let targetReal: string
    try {
      targetReal = await realpath(candidate)
    } catch (error) {
      if ((error as NodeJS.ErrnoException).code === 'ENOENT') {
        throw notFound(`Workspace path not found: ${toPosixRelPath(segments)}`)
      }
      throw error
    }
    if (!withinWorkspaceRoot(targetReal, rootReal, platform)) {
      throw invalidParams('Path escapes Bot workspace via symlink')
    }
    return { rootReal, targetReal, relPosix: toPosixRelPath(segments) }
  }

  /** Lists one folder of the Bot's workspace, with the size of the whole workspace. */
  async listWorkspace(
    botId: string,
    relPath: string | undefined,
    platform: Platform,
  ): Promise<BotWorkspaceList> {
    const { rootReal, targetReal, relPosix } = await this.resolveExistingWorkspaceTarget(
      botId,
      relPath,
      platform,
    )
    const targetStat = await stat(targetReal)
    if (!targetStat.isDirectory()) {
      throw invalidParams('Workspace path is not a directory')
    }
    const [entries, totalBytes] = await Promise.all([
      listWorkspaceDir(targetReal, relPosix, rootReal, platform),
      this.readWorkspaceBytes(botId, rootReal),
    ])
    return {
      botId,
      displayPath: rootReal,
      currentPath: relPosix,
      totalBytes,
      entries,
    }
  }

  /**
   * Reads one file of the workspace for preview: returns a media/document grant (or descriptor for
   * a paired device) when recognized, reports binary files, or decodes up to 512 KB of UTF-8 text.
   */
  async readWorkspaceFile(
    botId: string,
    relPath: string,
    platform: Platform,
    options?: ReadWorkspaceFileOptions,
  ): Promise<BotWorkspaceFileContent | DeviceBotWorkspaceFileContent> {
    const { rootReal, targetReal, relPosix } = await this.resolveExistingWorkspaceTarget(
      botId,
      relPath,
      platform,
    )
    if (!relPosix) throw invalidParams('path must refer to a file')
    const info = await stat(targetReal)
    if (!info.isFile()) throw invalidParams('Workspace path is not a file')

    if (options?.forDevice && options.describeMedia) {
      const mediaFile = await options.describeMedia(targetReal, info)
      if (mediaFile) {
        return {
          path: relPosix,
          content: '',
          truncated: false,
          size: info.size,
          binary: true,
          workspacePath: rootReal,
          mediaFile,
        }
      }
    } else if (!options?.forDevice && options?.media) {
      const media = await options.media(targetReal, info)
      if (media) {
        return {
          path: relPosix,
          content: '',
          truncated: false,
          size: info.size,
          binary: true,
          workspacePath: rootReal,
          media,
        }
      }
    }

    const ext = path.extname(targetReal).toLowerCase()
    if (BINARY_EXTENSIONS.has(ext)) {
      return {
        path: relPosix,
        content: '',
        truncated: false,
        size: info.size,
        binary: true,
        workspacePath: rootReal,
      }
    }

    const handle = await open(targetReal, 'r')
    try {
      const readLimit = BOT_WORKSPACE_READ_MAX_BYTES + 1
      const buffer = Buffer.allocUnsafe(Math.min(info.size, readLimit))
      let totalRead = 0
      while (totalRead < buffer.length) {
        const { bytesRead } = await handle.read(
          buffer,
          totalRead,
          buffer.length - totalRead,
          totalRead,
        )
        if (bytesRead === 0) break
        totalRead += bytesRead
      }
      const sample = buffer.subarray(0, totalRead)
      const probeLen = Math.min(sample.length, WORKSPACE_BINARY_PROBE_BYTES)
      for (let i = 0; i < probeLen; i++) {
        if (sample[i] === 0) {
          return {
            path: relPosix,
            content: '',
            truncated: false,
            size: info.size,
            binary: true,
            workspacePath: rootReal,
          }
        }
      }
      const truncated =
        totalRead > BOT_WORKSPACE_READ_MAX_BYTES || info.size > BOT_WORKSPACE_READ_MAX_BYTES
      const slice = truncated ? sample.subarray(0, BOT_WORKSPACE_READ_MAX_BYTES) : sample
      const content = new TextDecoder('utf-8', { fatal: false }).decode(slice)
      return {
        path: relPosix,
        content,
        truncated,
        size: info.size,
        binary: false,
        workspacePath: rootReal,
      }
    } finally {
      await handle.close()
    }
  }

  /**
   * Deletes `relPath` in the workspace, a link itself rather than what it points to, or without
   * `relPath` empties `workspace/` while keeping the folder.
   */
  async cleanWorkspace(
    botId: string,
    relPath: string | undefined,
    platform: Platform,
  ): Promise<{ removed: number }> {
    const rootDir = await this.ensureWorkspace(botId)
    const rootReal = await realpath(rootDir)
    const segments = splitWorkspaceRelPath(relPath, platform)

    if (segments.length === 0) {
      const items = await readdir(rootReal, { withFileTypes: true })
      let removed = 0
      for (const item of items) {
        const full = path.join(rootReal, item.name)
        await rm(full, { recursive: !item.isSymbolicLink(), force: true })
        removed++
      }
      if (removed > 0) this.invalidateWorkspaceBytesCache(botId)
      return { removed }
    }

    const candidate = path.resolve(rootReal, ...segments)
    if (!isInside(candidate, rootReal, platform)) {
      throw invalidParams('Path escapes Bot workspace')
    }
    // A linked parent folder must not lead the delete out of the workspace.
    let parentReal: string
    try {
      parentReal = await realpath(path.dirname(candidate))
    } catch (error) {
      if ((error as NodeJS.ErrnoException).code === 'ENOENT') {
        throw notFound(`Workspace path not found: ${toPosixRelPath(segments)}`)
      }
      throw error
    }
    if (!withinWorkspaceRoot(parentReal, rootReal, platform)) {
      throw invalidParams('Path escapes Bot workspace via symlink')
    }
    const safeTarget = path.join(parentReal, path.basename(candidate))
    let linkInfo
    try {
      linkInfo = await lstat(safeTarget)
    } catch (error) {
      if ((error as NodeJS.ErrnoException).code === 'ENOENT') {
        throw notFound(`Workspace path not found: ${toPosixRelPath(segments)}`)
      }
      throw error
    }
    if (linkInfo.isSymbolicLink()) {
      await rm(safeTarget, { force: true })
      this.invalidateWorkspaceBytesCache(botId)
      return { removed: 1 }
    }
    const targetReal = await realpath(safeTarget)
    if (!isInside(targetReal, rootReal, platform)) {
      throw invalidParams('Path escapes Bot workspace via symlink')
    }
    await rm(targetReal, { recursive: true, force: true })
    this.invalidateWorkspaceBytesCache(botId)
    return { removed: 1 }
  }

  /** The checked absolute path `bots.workspaceReveal` opens, and whether it is a folder. */
  async resolveWorkspaceRevealTarget(
    botId: string,
    relPath: string | undefined,
    platform: Platform,
  ): Promise<{ absolutePath: string; isDirectory: boolean }> {
    const { targetReal } = await this.resolveExistingWorkspaceTarget(botId, relPath, platform)
    const info = await stat(targetReal)
    return { absolutePath: targetReal, isDirectory: info.isDirectory() }
  }

  /** Loads all persisted Bots and their ROLE.md files from disk. */
  async loadAllBots(): Promise<StoredBot[]> {
    let entries: string[]
    try {
      entries = await readdir(this.botsRoot)
    } catch (error) {
      if ((error as NodeJS.ErrnoException).code === 'ENOENT') return []
      throw error
    }
    const result: StoredBot[] = []
    for (const name of entries) {
      const entry = isRoomBotId('bot-' + name) ? 'bot-' + name : name
      if (!BOT_ID_RE.test(entry)) continue
      const dir = this.botDir(entry)
      if (path.basename(dir) !== name) continue
      const jsonText = await readText(path.join(dir, 'bot.json'))
      if (!jsonText) continue
      try {
        const raw: unknown = JSON.parse(jsonText)
        const parsed = parseBotJson(raw)
        if (!parsed || parsed.id !== entry) {
          this.log('warn', `Skipping malformed bot config in ${entry}`)
          continue
        }
        const config = raw as Record<string, unknown>
        // Only a local, unconfigured owner profile can take the new default. A moved
        // definition, an agent proposal or a malformed level is never a permission grant.
        const upgradeAccess =
          config.chatLevel === undefined &&
          config.specialistOf === undefined &&
          config.roomOf === undefined &&
          (config.createdBy === undefined ||
            (isBotCreatedBy(config.createdBy) && config.createdBy.kind === 'user'))
        const roleSnapshot = await this.readRole(entry)
        result.push({
          bot: upgradeAccess ? { ...parsed, ...DEFAULT_PERSONAL_BOT_ACCESS } : parsed,
          roleMarkdown: roleSnapshot.markdown,
          roleSnapshot,
          ...(Array.isArray(config.chats) ? {} : { legacyTopics: true as const }),
          ...(upgradeAccess || config.limitsVersion !== BOT_LIMITS_VERSION
            ? { needsConfigUpgrade: true as const }
            : {}),
        })
      } catch (error) {
        this.log('warn', `Could not read bot ${entry}: ${(error as Error).message}`)
      }
    }
    return result.sort((a, b) => a.bot.createdAt - b.bot.createdAt)
  }

  /** 仅原子写入 bot.json 并确保隔离工作区存在，绝不重写或触碰 ROLE.md。 */
  async saveBotConfig(bot: Bot): Promise<void> {
    const dir = this.botDir(bot.id)
    await mkdir(this.workspaceDir(bot.id), { recursive: true })
    await writeFileAtomic(
      path.join(dir, 'bot.json'),
      `${JSON.stringify(storedBot(bot), null, 2)}\n`,
    )
  }

  /**
   * 原子写入 ROLE.md 并返回最新磁盘快照；当提供 expectedHash 时先校验磁盘真实内容哈希，
   * 若与预期不符则拒绝覆盖、记警告并抛出 BotRoleConflictError。
   */
  async saveRole(
    botId: string,
    roleMarkdown: string,
    options?: { expectedHash?: string },
  ): Promise<BotRoleSnapshot> {
    const dir = this.botDir(botId)
    await mkdir(dir, { recursive: true })
    const normalized = roleMarkdown.slice(0, BOT_ROLE_CHARS)
    if (options?.expectedHash !== undefined) {
      const disk = await this.readRole(botId)
      if (disk.hash !== options.expectedHash) {
        this.log(
          'warn',
          `Refused to overwrite externally modified ROLE.md for Bot ${botId} ` +
            `(expected=${options.expectedHash.slice(0, 12)}, disk=${disk.hash.slice(0, 12)})`,
        )
        throw new BotRoleConflictError(botId, options.expectedHash, disk)
      }
    }
    await writeFileAtomic(this.roleFilePath(botId), normalized)
    const fileStat = await this.statRole(botId)
    return {
      ...fileStat,
      markdown: normalized,
      hash: hashRoleMarkdown(normalized),
      checkedAt: Date.now(),
    }
  }

  /** Removes a Bot's directory on disk (session retention is handled by BotManager). */
  async deleteBotDir(botId: string): Promise<void> {
    this.invalidateWorkspaceBytesCache(botId)
    await rm(this.botDir(botId), { recursive: true, force: true })
  }

  /** Saves an uploaded custom avatar after checking the image header and size. */
  async saveAvatar(
    botId: string,
    mimeType: BotAvatarMimeType,
    dataBase64: string,
  ): Promise<string> {
    if (!(BOT_AVATAR_MIME_TYPES as readonly string[]).includes(mimeType)) {
      throw new Error('Unsupported avatar image format')
    }
    const clean = dataBase64.replace(/^data:[^;]+;base64,/, '')
    const bytes = Buffer.from(clean, 'base64')
    if (bytes.byteLength === 0 || bytes.byteLength > BOT_AVATAR_MAX_BYTES) {
      throw new Error(`Avatar image must be between 1 byte and ${BOT_AVATAR_MAX_BYTES} bytes`)
    }
    const actualMime = sniffBotAvatarMime(bytes)
    if (!actualMime) throw new Error('Unsupported avatar image format')
    const dir = this.botDir(botId)
    await mkdir(dir, { recursive: true })
    const fileName = `avatar.${BOT_AVATAR_EXT[actualMime]}`
    const target = path.join(dir, fileName)
    await writeFile(target, bytes)
    // Remove stale avatar files left behind under other extensions.
    for (const ext of Object.values(BOT_AVATAR_EXT)) {
      const other = `avatar.${ext}`
      if (other !== fileName) {
        await rm(path.join(dir, other), { force: true }).catch(() => {})
      }
    }
    return fileName
  }

  /** A pending config or failed write must leave the current avatar readable. */
  async savePackAvatarFiles(botId: string, files: ReadPackAvatarResult['files']) {
    const { avatar, entries } = packAvatarFiles(files)
    await writeAvatarFiles(this.botDir(botId), entries, avatar)
    return avatar
  }

  async removeReplacedPackFiles(
    botId: string,
    previous: BotAvatar,
    next: BotAvatar,
  ): Promise<void> {
    if (previous.kind !== 'pack' || previous === next) return
    const stale = new Set([
      previous.file,
      ...Object.values(previous.stateFiles ?? {}),
      ...(previous.rigFile ? [previous.rigFile] : []),
      ...(previous.rigAssets ?? []),
    ])
    if (next.kind === 'image' || next.kind === 'pack') stale.delete(next.file)
    if (next.kind === 'pack') {
      for (const name of Object.values(next.stateFiles ?? {})) stale.delete(name)
      if (next.rigFile) stale.delete(next.rigFile)
      for (const name of next.rigAssets ?? []) stale.delete(name)
    }
    if (!stale.size) return
    const dir = this.botDir(botId)
    if (!(await lstat(this.botsRoot).catch(() => null))?.isDirectory()) return
    if (!(await lstat(dir).catch(() => null))?.isDirectory()) return
    for (const name of stale) {
      if (isPackAvatarFileName(name)) {
        await rm(path.join(dir, name), { force: true }).catch(() => {})
      }
    }
  }

  /** Reads a stored avatar file as a data URL for renderer display. */
  async readAvatarDataUrl(
    botId: string,
    fileName: string,
    avatar?: Extract<BotAvatar, { kind: 'pack' }>,
  ): Promise<string | null> {
    return avatarDataUrl(this.botDir(botId), fileName, avatar)
  }

  /** Loads the Home Host local dispatch ledger and offline pending queue. */
  async loadRequests(): Promise<BotRequest[]> {
    return (await this.loadRequestLedger()).requests
  }

  async loadRequestLedger(): Promise<{ requests: BotRequest[]; reports?: ReportLedger }> {
    const known = new Set<string>()
    const read = (file: string, room: boolean) =>
      this.recovery.read(file, (parsed) => {
        const requests = ledgerRows(parsed.requests, parseRequest, known)
        if (parsed.held !== undefined) {
          for (const held of ledgerRows(parsed.held, parseRequest, known)) {
            if (!heldOnDisk(held)) throw new Error('Invalid pending launch')
            if (held.gate?.phase === 'claiming' || held.launch === 'claiming') {
              if (held.gate?.phase === 'claiming') held.gate.phase = 'unknown'
              if (held.launch === 'claiming') held.launch = 'unknown'
              if (held.status !== 'cancelled') {
                held.status = 'failed'
                held.error = 'Launch interrupted. Check the original session before retrying.'
              }
            }
            requests.push(held)
          }
        }
        if (requests.some((r) => isRoomBotId(r.botId) !== room))
          throw new Error('Wrong Bot request ledger')
        const reports = parseReports(parsed.reports)
        if (reports?.members.length) {
          const owners = new Map(requests.map((r) => [r.id, r.botId]))
          if (reports.members.some((m) => owners.get(m.requestId) !== m.botId))
            throw new Error('Report does not belong to this queue')
        }
        return { requests, reports }
      })
    const [owner, privateWork] = await Promise.all([
      read(this.requestsFile, false),
      read(this.roomRequestsFile, true),
    ])
    if (!privateWork) return owner ?? { requests: [] }
    const requests = [...(owner?.requests ?? []), ...privateWork.requests].sort(
      (a, b) => b.createdAt - a.createdAt,
    )
    // Waits and round counters belong to the chair. Completion records follow their request.
    if (!owner?.reports && !privateWork.reports) return { requests }
    const reports = owner?.reports ?? { members: [], waits: [], rounds: {} }
    return {
      requests,
      reports: { ...reports, members: reports.members.concat(privateWork.reports?.members ?? []) },
    }
  }

  /** Only finished, unpinned requests are eligible for history trimming. */
  async saveRequests(
    requests: readonly BotRequest[],
    pinnedIds?: ReadonlySet<string>,
    reports?: ReportLedger,
  ): Promise<void> {
    const active = requests.filter(
      (r) => !BOT_TERMINAL_STATUSES.has(r.status) || pinnedIds?.has(r.id),
    )
    const activeSet = new Set(active)
    const rest = requests
      .filter((r) => !activeSet.has(r))
      .sort((a, b) => b.updatedAt - a.updatedAt)
      .slice(0, Math.max(0, MAX_STORED_REQUESTS - active.length))
    const kept = [...active, ...rest].sort((a, b) => b.createdAt - a.createdAt)
    const snapshot = (rows: BotRequest[], room: boolean): RequestsEnvelope => {
      // Hosts that predate claim protection must never drain unclaimed work.
      const held = rows.filter(heldOnDisk)
      let ledger: ReportLedger | undefined
      if (reports) {
        const ids = new Set(rows.map((r) => r.id))
        const members = reports.members.filter((m) => ids.has(m.requestId))
        ledger = room ? { members, waits: [], rounds: {} } : { ...reports, members }
      }
      return {
        version: 1,
        requests: held.length ? rows.filter((r) => !heldOnDisk(r)) : rows,
        ...(held.length ? { held } : {}),
        ...(ledger && { reports: ledger }),
      }
    }
    const personal: BotRequest[] = []
    const room: BotRequest[] = []
    for (const request of kept) (isRoomBotId(request.botId) ? room : personal).push(request)
    const privateWork =
      room.length || this.recovery.has(this.roomRequestsFile) ? snapshot(room, true) : null
    await this.recovery.write(this.requestsFile, snapshot(personal, false))
    if (privateWork) await this.recovery.write(this.roomRequestsFile, privateWork)
  }

  /** Loads in-flight @Bot handoffs persisted across host restarts. */
  async loadHandoffs(): Promise<BotHandoffRecord[]> {
    return (await this.loadHandoffLedger()).handoffs
  }

  /** Loads in-flight hand-offs and the latest ones that ended, the newest of those first. */
  async loadHandoffLedger(): Promise<{
    handoffs: BotHandoffRecord[]
    history: BotHandoffView[]
  }> {
    const activeIds = new Set<string>()
    const endedIds = new Set<string>()
    const read = (file: string, room: boolean) =>
      this.recovery.read(file, (parsed) => {
        const handoffs = ledgerRows(parsed.handoffs, parseHandoff, activeIds)
        const history =
          parsed.history === undefined ? [] : ledgerRows(parsed.history, parseHandoffView, endedIds)
        if (
          handoffs.some((h) => isRoomBotId(h.botId) !== room) ||
          history.some((h) => isRoomBotId(h.toBotId) !== room)
        )
          throw new Error('Wrong Bot handoff ledger')
        return { handoffs, history }
      })
    const ledgers = await Promise.all([
      read(this.handoffsFile, false),
      read(this.roomHandoffsFile, true),
    ])
    return {
      handoffs: ledgers.flatMap((x) => x?.handoffs ?? []).sort((a, b) => a.createdAt - b.createdAt),
      history: ledgers
        .flatMap((x) => x?.history ?? [])
        .sort((a, b) => (b.endedAt ?? b.createdAt) - (a.endedAt ?? a.createdAt))
        .slice(0, MAX_HANDOFF_HISTORY),
    }
  }

  /** Atomically replace each queue, keeping active handoffs ordered by creation time. */
  async saveHandoffs(
    handoffs: readonly BotHandoffRecord[],
    history: readonly BotHandoffView[] = [],
  ): Promise<void> {
    const ordered = [...handoffs].sort((a, b) => a.createdAt - b.createdAt)
    const ended = [...history]
      .sort((a, b) => (b.endedAt ?? b.createdAt) - (a.endedAt ?? a.createdAt))
      .slice(0, MAX_HANDOFF_HISTORY)
    const snapshot = (room: boolean): HandoffsEnvelope => ({
      version: 1,
      handoffs: ordered.filter((h) => isRoomBotId(h.botId) === room),
      history: ended.filter((h) => isRoomBotId(h.toBotId) === room),
    })
    const personal = snapshot(false)
    await this.recovery.write(this.handoffsFile, personal)
    if (
      personal.handoffs.length !== ordered.length ||
      personal.history?.length !== ended.length ||
      this.recovery.has(this.roomHandoffsFile)
    )
      await this.recovery.write(this.roomHandoffsFile, snapshot(true))
  }

  /** Loads what the coordinator held between turns before the host stopped. */
  async loadRuntime(): Promise<BotRuntimeState> {
    const empty = emptyBotRuntimeState()
    const state = await this.recovery.read(this.runtimeFile, (data) => {
      // Older v1 writers omit newer fields. A present queue must have its original shape.
      for (const [key, fallback] of Object.entries(empty)) {
        const value = data[key]
        if (
          value !== undefined &&
          !(Array.isArray(fallback) ? Array.isArray(value) : isRecord(value))
        ) {
          throw new Error('Invalid Bot runtime queue')
        }
      }
      return parseRuntime(data)
    })
    return state ?? empty
  }

  async saveRuntime(state: BotRuntimeState): Promise<void> {
    await this.recovery.write(this.runtimeFile, { version: 1, ...state }, true)
  }
}
