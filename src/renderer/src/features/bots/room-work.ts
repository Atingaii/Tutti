import {
  BOT_TERMINAL_STATUSES,
  BOT_WORKING_STATUSES,
  botHandoffInChat,
  type BotChat,
  type BotHandoffView,
  type BotRequest,
  type BotRequestStatus,
  type BotView,
} from '@shared/bots'
import type { BotHandoffDispatchRef, BotHandoffEntry } from '@shared/thread'

export interface RoomReceipt {
  id: string
  botId: string
  name?: string
  hostId: string | null
  sessionId: string
  entryId?: string
  handoffId?: string
  requestId?: string
  dispatch?: BotHandoffDispatchRef
  request?: BotRequest
  reused?: boolean
  archived?: true
  title: string
  summary?: string | null
  status: BotRequestStatus
  updatedAt: number
}

export type RoomWorkItem = BotRequest | RoomReceipt

// A peer can post its receipt before its Bot or its full request reaches this client.
function receipt(
  source: BotHandoffView | BotHandoffEntry,
  sessionId: string,
  threadEntry?: BotHandoffEntry,
): RoomReceipt {
  const view = 'toBotId' in source ? source : undefined
  const entry = 'kind' in source ? source : threadEntry
  const dispatch =
    entry?.dispatches?.find((d) => d.requestId === view?.requestId) ?? entry?.dispatches?.[0]
  const result = entry && entry.status !== 'sent' ? entry.status : view?.status
  return {
    id: source.id,
    botId: 'toBotId' in source ? source.toBotId : source.botId,
    name: entry?.botName,
    hostId: source.address?.targetHostId ?? null,
    reused: source.address?.reused,
    sessionId,
    entryId: entry?.id ?? view?.entryId ?? view?.messageId,
    handoffId: view?.id,
    requestId: view?.requestId ?? dispatch?.requestId,
    dispatch,
    title: source.title || dispatch?.title || '',
    summary: entry?.summary,
    status:
      result === 'completed'
        ? 'delivered'
        : result === 'failed'
          ? 'failed'
          : (dispatch?.status ?? (result === 'running' ? 'running' : 'received')),
    updatedAt: entry?.endedAt ?? view?.endedAt ?? view?.createdAt ?? 0,
  }
}

export function roomReceipts(bot: BotView, chat: BotChat, entries: readonly BotHandoffEntry[]) {
  if (chat.archived || chat.kind === 'channel') return []
  const byId = new Map(entries.map((e) => [e.id, e]))
  const receipts: RoomReceipt[] = []
  for (const h of bot.handoffs ?? []) {
    if (!botHandoffInChat(bot, chat, h)) continue
    const entry = h.fromSessionId === chat.sessionId && h.entryId ? byId.get(h.entryId) : undefined
    const matches =
      entry &&
      entry.botId === h.toBotId &&
      (entry.address?.targetHostId ?? null) === (h.address?.targetHostId ?? null)
    if (matches) byId.delete(entry.id)
    receipts.push(receipt(h, h.fromSessionId, matches ? entry : undefined))
  }
  // The thread outlives the bounded handoff history on the Bot.
  if (chat.sessionId) {
    for (const entry of [...byId.values()].reverse()) {
      if (entry.address || entry.fromBot) receipts.push(receipt(entry, chat.sessionId))
    }
  }
  if (chat.sessionId && chat.room && bot.roomAssistants?.length) {
    const byRequest = new Map(receipts.filter((r) => r.requestId).map((r) => [r.requestId, r]))
    const byHandoff = new Map(receipts.filter((r) => r.handoffId).map((r) => [r.handoffId, r]))
    for (const assistant of bot.roomAssistants) {
      if (
        assistant.chatId !== chat.id ||
        !chat.room.members.some((m) => m.hostId === null && m.botId === assistant.id)
      )
        continue
      for (const work of assistant.work) {
        const link =
          byRequest.get(work.id) ?? (work.handoffId ? byHandoff.get(work.handoffId) : undefined)
        if (link && (link.hostId !== null || link.botId !== assistant.id)) continue
        const row: RoomReceipt = link ?? {
          id: work.id,
          botId: assistant.id,
          hostId: null,
          sessionId: chat.sessionId,
          name: assistant.name,
          title: work.title,
          status: work.status,
          updatedAt: work.updatedAt,
        }
        if (!link) receipts.push(row)
        row.requestId = work.id
        if (!BOT_TERMINAL_STATUSES.has(row.status) || BOT_TERMINAL_STATUSES.has(work.status))
          row.status = work.status
        row.summary ||= work.summary
        row.updatedAt = Math.max(row.updatedAt, work.updatedAt)
        if (work.archivedAt != null) {
          row.archived = true
          row.dispatch = undefined
        } else if (work.sessionId) {
          row.dispatch = {
            requestId: work.id,
            sessionId: work.sessionId,
            title: work.title,
            status: work.status,
            targetHostId: null,
            projectName: assistant.name,
            projectPath: work.projectPath,
          }
        }
      }
    }
  }
  return receipts
}

function withRequest(link: RoomReceipt, request: BotRequest): RoomReceipt {
  // The chair and the recipient sync independently. An older turn's delivery must not
  // finish a follow-up, and an in-flight snapshot must not revive a completed turn.
  const { source } = request
  const turn =
    source.addressClaim ?? source.addressTurns?.at(-1) ?? source.handoffId ?? source.messageId
  const previousTurn = link.reused && link.handoffId && link.handoffId !== turn
  const final = BOT_TERMINAL_STATUSES.has(link.status)
  const useReceipt = previousTurn || (final && !BOT_TERMINAL_STATUSES.has(request.status))
  return {
    ...link,
    // Archiving the recipient's work closes its actions, not the room's receipt.
    ...(request.archivedAt == null
      ? { request }
      : { archived: true as const, dispatch: undefined }),
    title: link.title || request.title,
    status: useReceipt ? link.status : request.status,
    summary: useReceipt
      ? link.summary
      : request.error || request.acceptance?.conflict || request.summary || link.summary,
    updatedAt: Math.max(link.updatedAt, request.updatedAt),
  }
}

export function roomWorkItems(requests: BotRequest[], receipts: RoomReceipt[]) {
  const remaining = new Map(requests.map((r) => [r.id, r]))
  const byHandoff = new Map<string, BotRequest>()
  for (const r of requests) {
    if (r.source.handoffId) byHandoff.set(r.source.handoffId, r)
    for (const id of r.source.addressTurns ?? []) byHandoff.set(id, r)
  }
  const items: RoomWorkItem[] = []
  const seen = new Set<string>()
  for (const link of receipts) {
    const request =
      (link.requestId && remaining.get(link.requestId)) ||
      (link.handoffId && byHandoff.get(link.handoffId))
    // Receipts arrive newest first. A resumed work session has one row.
    const requestId = link.requestId || (request && request.id)
    if (requestId) {
      const key = JSON.stringify([link.hostId, link.botId, requestId])
      if (seen.has(key)) continue
      seen.add(key)
    }
    if (request && request.botId === link.botId) {
      remaining.delete(request.id)
      items.push(withRequest(link, request))
    } else {
      items.push(link)
    }
  }
  for (const r of remaining.values()) if (r.archivedAt === null) items.push(r)
  return items.sort((a, b) => b.updatedAt - a.updatedAt)
}

export function workPriority(item: RoomWorkItem) {
  return item.status === 'waiting_user' ? 0 : BOT_WORKING_STATUSES.has(item.status) ? 1 : 2
}
