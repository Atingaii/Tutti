import { useMemo } from 'react'
import { useShallow } from 'zustand/react/shallow'
import {
  BOT_WORKING_STATUSES,
  botHandoffInChat,
  botWorkInChat,
  normalizeBotCollab,
  type BotChat,
  type BotRequest,
  type BotView,
} from '@shared/bots'
import { memberKey, type BotMember, type BotRoom, type BotRoomAction } from '@shared/bot-rooms'
import { toBotPerspectiveHostId } from '@shared/bot-session-mentions'
import { botHost, hostAt } from '@renderer/lib/host'
import { sortedBots, useBotsStore } from '@renderer/stores/bots'
import { useSessionsStore } from '@renderer/stores/sessions'
import { useHostsStore } from '@renderer/stores/hosts'
import { openBot } from '@renderer/stores/view'

export type RoomChat = BotChat & { room: BotRoom }
export function isRoomChat(chat: BotChat): chat is RoomChat {
  return !!chat.room && !chat.archived
}

export function canInviteBot(bot: BotView, chairId: string, hostId: string | null) {
  const policy = normalizeBotCollab(bot.collab)
  return (
    (policy.private
      ? hostId === null && policy.exceptions.includes(chairId)
      : policy.acceptHandoffs) &&
    (!bot.specialistOf || (bot.specialistOf === chairId && hostId === null))
  )
}

export function useMembers(chairId: string) {
  const byId = useBotsStore((s) => (chairId ? s.byId : null))
  const homes = useBotsStore((s) => (chairId ? s.homes : null))
  const self = useHostsStore((s) => s.status?.self.hostId)
  return useMemo(() => {
    const members = new Map<string, { member: BotMember; bot: BotView; allowed: boolean }>()
    if (!byId || !homes) return members
    const home = homes[chairId] ?? null
    for (const bot of sortedBots(byId)) {
      if (bot.id === chairId) continue
      const hostId = toBotPerspectiveHostId(homes[bot.id] ?? null, home, self)
      if (hostId === undefined) continue
      const member = { hostId, botId: bot.id }
      const allowed = canInviteBot(bot, chairId, hostId)
      members.set(memberKey(member), { member, bot, allowed })
    }
    return members
  }, [chairId, byId, homes, self])
}

export function clientHost(hostId: string | null, home: string | null) {
  if (hostId === null) return home
  return hostId === useHostsStore.getState().status?.self.hostId ? null : hostId
}

export async function changeRoom(botId: string, action: BotRoomAction) {
  const home = botHost(botId)
  const result = await hostAt(home, 'bots.room', { botId, action })
  useBotsStore.getState().receiveBot(result.bot, home)
  return result.chatId
}

export function enterRoom(botId: string, roomId: string) {
  openBot(botId, { roomId })
}

export function sameWork(chair: BotView, chat: BotChat, request: BotRequest) {
  return request.source.kind === 'handoff' && botWorkInChat(chair, chat, request)
}

/** Only the owner's requests and the handoffs traceable to this conversation. */
export function useRoomWork(chair: BotView, chat: BotChat | undefined) {
  return useBotsStore(
    useShallow((s) => {
      if (!chat?.room) return []
      const shown = new Map<string, BotRequest>()
      const home = s.homes[chair.id] ?? null
      for (const request of Object.values(s.requestsById)) {
        if ((s.homes[request.botId] ?? null) !== home || request.archivedAt !== null) continue
        if (botWorkInChat(chair, chat, request)) shown.set(request.id, request)
      }
      for (const handoff of chair.handoffs ?? []) {
        if (
          !handoff.address?.targetHostId ||
          !handoff.requestId ||
          !botHandoffInChat(chair, chat, handoff)
        )
          continue
        const work = s.requestsById[handoff.requestId]
        if (
          work &&
          !work.archivedAt &&
          work.botId === handoff.toBotId &&
          s.homes[work.botId] === clientHost(handoff.address.targetHostId, home)
        )
          shown.set(work.id, work)
      }
      return [...shown.values()].sort((a, b) => b.updatedAt - a.updatedAt)
    }),
  )
}

export function useRoomActivity(bot: BotView, chat: RoomChat) {
  const summary = useSessionsStore((s) => (chat.sessionId ? s.byId[chat.sessionId] : undefined))
  const work = useRoomWork(bot, chat)
  const totalWaiting =
    Number(!!summary?.permissionCount) + work.filter((r) => r.status === 'waiting_user').length
  const running = work.filter(
    (r) => BOT_WORKING_STATUSES.has(r.status) && r.status !== 'waiting_user',
  )
  const other =
    bot.handoffs?.filter(
      (h) =>
        h.status === 'running' &&
        botHandoffInChat(bot, chat, h) &&
        !work.some((r) => r.id === h.requestId || h.id === r.source.handoffId),
    ) ?? []
  const working =
    Number(summary?.status === 'running' || summary?.status === 'starting') +
    running.length +
    other.length
  return { summary, work, totalWaiting, working }
}

export function worksFor(
  chair: BotView,
  chat: BotChat,
  member: BotMember,
  requests: Record<string, BotRequest>,
) {
  const work = new Map<string, BotRequest>()
  const home = clientHost(member.hostId, botHost(chair.id))
  if (member.hostId === null) {
    for (const r of Object.values(requests))
      if (r.botId === member.botId && botHost(r.botId) === home && sameWork(chair, chat, r))
        work.set(r.id, r)
  } else {
    for (const h of chair.handoffs ?? []) {
      if (
        !botHandoffInChat(chair, chat, h) ||
        h.toBotId !== member.botId ||
        h.address?.targetHostId !== member.hostId ||
        !h.requestId
      )
        continue
      const r = requests[h.requestId]
      if (r && r.botId === member.botId && botHost(r.botId) === home) work.set(r.id, r)
    }
  }
  return [...work.values()].sort((a, b) => b.updatedAt - a.updatedAt)
}
