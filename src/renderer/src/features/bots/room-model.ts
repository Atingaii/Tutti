import { useMemo } from 'react'
import { useShallow } from 'zustand/react/shallow'
import {
  botHandoffInChat,
  botWorkInChat,
  normalizeBotCollab,
  type BotChat,
  type BotRequest,
  type RoomAssistant,
  type RoomJob,
  type BotView,
} from '@shared/bots'
import {
  canLinkMember,
  canResumeMember,
  memberKey,
  type BotMember,
  type BotRoom,
  type BotRoomAction,
} from '@shared/bot-rooms'
import { toBotPerspectiveHostId } from '@shared/bot-session-mentions'
import { botHost, hostAt } from '@renderer/lib/host'
import { sortedBots, useBotsStore } from '@renderer/stores/bots'
import { useSessionsStore } from '@renderer/stores/sessions'
import { useHostsStore } from '@renderer/stores/hosts'
import { openBot } from '@renderer/stores/view'
import { roomReceipts, roomWorkItems, workPriority } from './room-work'
import { useHandoffs } from './use-handoffs'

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

export function roomAssistant(
  chair: BotView | undefined,
  chatId: string | undefined,
  member: BotMember,
) {
  return member.hostId === null && chatId
    ? chair?.roomAssistants?.find((a) => a.chatId === chatId && a.id === member.botId)
    : undefined
}

export type MemberProfile = BotView | RoomAssistant
export function useMembers(chairId: string, chatId?: string, includeRemoved = false) {
  const byId = useBotsStore((s) => (chairId ? s.byId : null))
  const homes = useBotsStore((s) => (chairId ? s.homes : null))
  const self = useHostsStore((s) => s.status?.self.hostId)
  return useMemo(() => {
    const members = new Map<string, { member: BotMember; bot: MemberProfile; allowed: boolean }>()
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
    if (chatId) {
      for (const bot of byId[chairId]?.roomAssistants ?? []) {
        if (bot.chatId !== chatId || (bot.removed && !includeRemoved)) continue
        const member = { hostId: null, botId: bot.id }
        members.set(memberKey(member), { member, bot, allowed: true })
      }
    }
    return members
  }, [chairId, chatId, byId, homes, self, includeRemoved])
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

export function useRoomActivity(bot: BotView, chat?: RoomChat) {
  const summary = useSessionsStore((s) => (chat?.sessionId ? s.byId[chat.sessionId] : undefined))
  const entries = useHandoffs(chat?.sessionId)
  const self = useHostsStore((s) => s.status?.self.hostId)
  const links = useMemo(() => (chat ? roomReceipts(bot, chat, entries) : []), [bot, chat, entries])
  const requests = useBotsStore(
    useShallow((s) => {
      if (!chat) return []
      const home = s.homes[bot.id] ?? null
      const shown = new Map<string, BotRequest>()
      for (const r of Object.values(s.requestsById)) {
        if ((s.homes[r.botId] ?? null) === home && botWorkInChat(bot, chat, r)) shown.set(r.id, r)
      }
      for (const link of links) {
        if (!link.requestId) continue
        const r = s.requestsById[link.requestId]
        if (
          r &&
          r.botId === link.botId &&
          s.homes[r.botId] ===
            (link.hostId === null ? home : link.hostId === self ? null : link.hostId)
        )
          shown.set(r.id, r)
      }
      return [...shown.values()]
    }),
  )
  const work = useMemo(() => roomWorkItems(requests, links), [requests, links])
  const chair =
    summary?.permissionCount || summary?.status === 'awaiting_permission'
      ? 'waiting_user'
      : summary?.status === 'running' || summary?.status === 'starting'
        ? 'running'
        : null
  const totalWaiting =
    Number(chair === 'waiting_user') + work.filter((r) => workPriority(r) === 0).length
  const working = Number(chair === 'running') + work.filter((r) => workPriority(r) === 1).length
  return { summary, work, chair, totalWaiting, working }
}

export type RoomActivity = ReturnType<typeof useRoomActivity>

export function canResumeWork(r: RoomJob | BotRequest, home: string | null) {
  return 'resume' in r ? r.resume : canResumeMember(r, home)
}

export function canLinkWork(r: RoomJob | BotRequest, home: string | null) {
  return 'link' in r ? r.link : canLinkMember(r, home)
}

export function worksFor(
  chair: BotView,
  chat: BotChat,
  member: BotMember,
  requests: Record<string, BotRequest>,
) {
  const assistant = roomAssistant(chair, chat.id, member)
  if (assistant) return [...assistant.work].sort((a, b) => b.updatedAt - a.updatedAt)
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
