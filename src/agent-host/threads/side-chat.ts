// The side chat as the thread stores it: what was asked beside a session and the agent picked to
// answer for it. Read back with every damaged entry dropped on its own.

import { MODEL_IMAGE_TYPES, SIDE_IMAGE_LIMIT, THUMB_CHARS } from '@shared/attachments'
import type {
  AgentId,
  SideChatEntry,
  SideChatImage,
  SideChatSaw,
  SideChatSteer,
  SideChatStep,
  SideChatView,
} from '@shared/thread'

/** Only this many questions travel with each streaming update. */
export const SIDE_ENTRIES = 50

/** The side chat as the thread stores it; the route follows the agent, so it is not kept. */
export interface StoredSideChat {
  id?: string
  answerAgent: AgentId | null
  entries: SideChatEntry[]
  others?: SideConversation[]
}

export type SideConversation = Required<Omit<StoredSideChat, 'others'>>

/** Older questions and inactive chats stay on the host, outside the streamed thread. */
export interface SideArchive {
  earlier: SideChatEntry[]
  others: SideConversation[]
}

export function sideWindow(stored?: StoredSideChat | null): NonNullable<SideChatView['chat']> {
  return {
    id: stored?.id ?? 'original',
    older: (stored?.entries.length ?? 0) > SIDE_ENTRIES,
    others: (stored?.others ?? []).map(({ id, entries }) => ({
      id,
      title: (entries[0]?.question || entries[0]?.images?.[0]?.name || '').slice(0, 80),
    })),
  }
}

export function storeSide(
  side: SideChatView | undefined,
  archive?: SideArchive,
): StoredSideChat | null {
  if (!side) return null
  const { entries, answerAgent } = side
  if (!entries.length && !answerAgent && !archive?.others.length) return null
  return {
    ...(side.chat ? { id: side.chat.id } : {}),
    answerAgent,
    entries: archive?.earlier.length ? [...archive.earlier, ...entries] : entries,
    ...(archive?.others.length ? { others: archive.others } : {}),
  }
}

const isRecord = (value: unknown): value is Record<string, unknown> =>
  typeof value === 'object' && value !== null && !Array.isArray(value)

const STATUSES: ReadonlySet<unknown> = new Set(['answering', 'answered', 'failed', 'stopped'])
const ROUTES: ReadonlySet<unknown> = new Set(['claude', 'codex', 'fork', 'hidden'])
const STEP_KINDS: ReadonlySet<unknown> = new Set(['read', 'search', 'run', 'other'])

function stepOf(value: unknown): SideChatStep | null {
  if (!isRecord(value) || !STEP_KINDS.has(value.kind) || typeof value.title !== 'string') {
    return null
  }
  return { kind: value.kind as SideChatStep['kind'], title: value.title }
}

const HASH = /^[0-9a-f]{64}$/
const THUMB = /^data:image\/(webp|png|jpeg);base64,[A-Za-z0-9+/]+={0,2}$/

function imageOf(value: unknown): SideChatImage | null {
  if (
    !isRecord(value) ||
    typeof value.id !== 'string' ||
    value.id === '' ||
    typeof value.name !== 'string' ||
    typeof value.mimeType !== 'string' ||
    !MODEL_IMAGE_TYPES.includes(value.mimeType) ||
    typeof value.size !== 'number' ||
    !Number.isFinite(value.size) ||
    value.size < 0 ||
    typeof value.blob !== 'string' ||
    !HASH.test(value.blob)
  ) {
    return null
  }
  const thumb =
    value.thumb === null
      ? null
      : typeof value.thumb === 'string' &&
          value.thumb.length <= THUMB_CHARS &&
          THUMB.test(value.thumb)
        ? value.thumb
        : null
  return {
    id: value.id,
    name: value.name,
    mimeType: value.mimeType,
    size: value.size,
    thumb,
    blob: value.blob,
  }
}

function imagesOf(value: unknown): SideChatImage[] {
  if (!Array.isArray(value)) return []
  return value.flatMap((item) => imageOf(item) ?? []).slice(0, SIDE_IMAGE_LIMIT)
}

function steerOf(value: unknown): SideChatSteer | null {
  if (
    !isRecord(value) ||
    typeof value.id !== 'string' ||
    typeof value.question !== 'string' ||
    !(value.quote === null || typeof value.quote === 'string') ||
    typeof value.at !== 'number' ||
    !Number.isFinite(value.at)
  ) {
    return null
  }
  const images = imagesOf(value.images)
  return {
    id: value.id,
    question: value.question,
    quote: value.quote,
    ...(images.length > 0 ? { images } : {}),
    at: value.at,
  }
}

const SAW_SOURCES: ReadonlySet<unknown> = new Set(['agent', 'fork', 'copy'])
const FELL_BACK: ReadonlySet<unknown> = new Set(['claude', 'codex', 'fork'])

const isCount = (n: unknown): n is number => typeof n === 'number' && Number.isFinite(n) && n >= 0

function sawOfStored(value: unknown): SideChatSaw | null {
  if (!isRecord(value) || !SAW_SOURCES.has(value.source)) return null
  let copy: SideChatSaw['copy'] = null
  if (value.copy !== null && value.copy !== undefined) {
    const stored = value.copy
    if (
      !isRecord(stored) ||
      typeof stored.first !== 'boolean' ||
      !isCount(stored.turns) ||
      !isCount(stored.total) ||
      !isCount(stored.bytes)
    ) {
      return null
    }
    copy = { turns: stored.turns, total: stored.total, first: stored.first, bytes: stored.bytes }
  }
  if (value.source === 'copy' && copy === null) return null
  return {
    source: value.source as SideChatSaw['source'],
    compacted: isCount(value.compacted) ? value.compacted : 0,
    copy,
    fellBackFrom: FELL_BACK.has(value.fellBackFrom)
      ? (value.fellBackFrom as NonNullable<SideChatSaw['fellBackFrom']>)
      : null,
  }
}

// Entries stored before `saw` kept what a hidden session was given as `carried`.
function sawOfLegacy(value: unknown): SideChatSaw | null {
  if (!isRecord(value)) return null
  const { first, recent, omitted, bytes } = value
  if (typeof first !== 'boolean' || !isCount(recent) || !isCount(omitted) || !isCount(bytes)) {
    return null
  }
  return {
    source: 'copy',
    compacted: 0,
    copy: { turns: recent, total: recent + omitted, first, bytes },
    fellBackFrom: null,
  }
}

function entryOf(value: unknown): SideChatEntry | null {
  if (!isRecord(value)) return null
  const { id, question, quote, agentId, route, status, answer, steps, error } = value
  if (
    typeof id !== 'string' ||
    typeof question !== 'string' ||
    !(quote === null || typeof quote === 'string') ||
    typeof agentId !== 'string' ||
    !ROUTES.has(route) ||
    !STATUSES.has(status) ||
    typeof answer !== 'string' ||
    !(error === null || typeof error === 'string') ||
    typeof value.askedAt !== 'number' ||
    !(value.answeredAt === null || typeof value.answeredAt === 'number')
  ) {
    return null
  }
  const images = imagesOf(value.images)
  const steers = Array.isArray(value.steers)
    ? value.steers.flatMap((steer) => steerOf(steer) ?? [])
    : []
  const model =
    typeof value.model === 'string' && value.model.trim() !== '' ? value.model : undefined
  const effort =
    typeof value.effort === 'string' && value.effort.trim() !== '' ? value.effort : undefined
  const fast = typeof value.fast === 'boolean' ? value.fast : undefined
  return {
    id,
    question,
    quote,
    ...(images.length > 0 ? { images } : {}),
    agentId: agentId as AgentId,
    ...(typeof value.answeredModel === 'string' && value.answeredModel.trim()
      ? { answeredModel: value.answeredModel.trim() }
      : {}),
    ...(model !== undefined ? { model } : {}),
    ...(effort !== undefined ? { effort } : {}),
    ...(fast !== undefined ? { fast } : {}),
    route: route as SideChatEntry['route'],
    // An answer cut off by a restart never comes; it is kept as stopped.
    status: status === 'answering' ? 'stopped' : (status as SideChatEntry['status']),
    answer,
    steps: Array.isArray(steps) ? steps.flatMap((step) => stepOf(step) ?? []) : [],
    ...(steers.length > 0 ? { steers } : {}),
    saw: sawOfStored(value.saw) ?? sawOfLegacy(value.carried),
    error,
    askedAt: value.askedAt,
    answeredAt: value.answeredAt,
  }
}

/** The stored side chat, its damaged entries dropped; null for none or one that does not parse. */
export function parseSideChat(value: unknown): StoredSideChat | null {
  if (!isRecord(value) || !Array.isArray(value.entries)) return null
  const answerAgent = typeof value.answerAgent === 'string' ? (value.answerAgent as AgentId) : null
  const entries = value.entries.flatMap((entry) => entryOf(entry) ?? [])
  const id = typeof value.id === 'string' && value.id ? value.id : undefined
  const seen = new Set([id ?? 'original'])
  const others: SideConversation[] = []
  if (Array.isArray(value.others)) {
    for (const other of value.others) {
      if (!isRecord(other) || typeof other.id !== 'string' || !other.id || seen.has(other.id))
        continue
      if (!Array.isArray(other.entries)) continue
      seen.add(other.id)
      others.push({
        id: other.id,
        answerAgent: typeof other.answerAgent === 'string' ? (other.answerAgent as AgentId) : null,
        entries: other.entries.flatMap((entry) => entryOf(entry) ?? []),
      })
    }
  }
  return { ...(id ? { id } : {}), answerAgent, entries, ...(others.length ? { others } : {}) }
}

/** SHA-256 hashes of every image blob referenced by stored side-chat entries and their steers. */
export function sideChatBlobs(sideChat: StoredSideChat | null | undefined): Set<string> {
  const hashes = new Set<string>()
  if (!sideChat) return hashes
  for (const chat of [sideChat, ...(sideChat.others ?? [])]) {
    for (const entry of chat.entries) {
      for (const img of entry.images ?? []) hashes.add(img.blob)
      for (const steer of entry.steers ?? []) {
        for (const img of steer.images ?? []) hashes.add(img.blob)
      }
    }
  }
  return hashes
}
