import { ADDRESS_LIMIT, memberKey, type BotMember, type BotRecipient } from '@shared/bot-rooms'
import type { BotChat, BotChatStart, BotView } from '@shared/bots'
import type { UserContent } from '@shared/thread'
import { toast } from '@renderer/components/ui/toast'
import {
  canResumeWork,
  clientHost,
  worksFor,
  roomAssistant,
} from '@renderer/features/bots/room-model'
import { botHost } from '@renderer/lib/host'
import { i18n } from '@renderer/lib/i18n'
import { botEmptyStartKey, useBotsStore } from '@renderer/stores/bots'
import { isAway, otherHosts, useHostsStore } from '@renderer/stores/hosts'
import { botDraftId, draftAddress, setDraftAddress, type DraftAddress } from './drafts'

export function chatDraft(chair: BotView, chat: BotChat) {
  return (
    chat.sessionId ??
    botDraftId(chat.kind === 'main' ? chair.id : botEmptyStartKey(chair.id, chat.id))
  )
}

export function pickRecipient(
  chair: BotView,
  chat: BotChat,
  member: BotMember,
  requestId?: string,
) {
  const draft = chatDraft(chair, chat)
  const prior = draftAddress(draft)
  const warning = (message: string) => {
    toast(message, undefined, { tone: 'warning' })
    return false
  }
  if (
    prior &&
    (prior.chatId !== chat.id || prior.revision !== chat.room?.revision || prior.botId !== chair.id)
  )
    return warning(i18n.t('bots:rooms.recheck'))
  const key = memberKey(member)
  const others = prior?.recipients.filter((r) => memberKey(r) !== key) ?? []
  if (others.length >= ADDRESS_LIMIT)
    return warning(i18n.t('bots:rooms.limit', { count: ADDRESS_LIMIT }))
  const work = worksFor(chair, chat, member, useBotsStore.getState().requestsById)
  const home = clientHost(member.hostId, botHost(chair.id))
  const candidates = work.filter((r) => canResumeWork(r, home))
  const picked = requestId ?? (candidates.length === 1 ? candidates[0]!.id : null)
  const choose = prior?.choose?.filter((k) => k !== key) ?? []
  if (
    picked
      ? !candidates.some((r) => r.id === picked)
      : work.length || useBotsStore.getState().byId[member.botId]?.specialistOf
  )
    choose.push(key)
  const target: BotRecipient = {
    hostId: member.hostId,
    botId: member.botId,
    ...(picked ? { requestId: picked } : {}),
  }
  setDraftAddress(draft, {
    botId: chair.id,
    chatId: chat.id,
    revision: chat.room?.revision,
    recipients: [...others, target],
    choose,
  })
  return true
}

/** Serialize explicitly chosen references only. Never forward a surface, plugin or file bytes. */
export async function sendAddress(
  chair: BotView | undefined,
  chat: BotChat | null,
  address: DraftAddress,
  content: UserContent[],
  start?: BotChatStart,
) {
  if (address.choose?.length) throw new Error(i18n.t('bots:rooms.chooseHint'))
  if (
    !chair ||
    chair.id !== address.botId ||
    chat?.id !== address.chatId ||
    chat.room?.revision !== address.revision
  )
    throw new Error(i18n.t('bots:rooms.recheck'))
  const store = useBotsStore.getState()
  for (const recipient of address.recipients) {
    const host = clientHost(recipient.hostId, botHost(chair.id))
    const assistant = roomAssistant(chair, chat.id, recipient)
    const bot = store.byId[recipient.botId]
    const other = host && otherHosts(useHostsStore.getState()).find((h) => h.id === host)
    if (
      (!assistant && (!bot || bot.paused || store.homes[recipient.botId] !== host)) ||
      (host && (!other || isAway(other.connection)))
    )
      throw new Error(i18n.t('bots:rooms.recheck'))
  }
  const text = content
    .map((c) => {
      if (c.type === 'text') return c.text
      if (c.ref.kind === 'attachment') {
        const a = c.ref.attachment
        if ((a.type === 'file' || a.type === 'folder') && a.uri?.startsWith('file:'))
          return 'File reference: ' + JSON.stringify({ name: a.name, uri: a.uri })
      }
      throw new Error(i18n.t('bots:rooms.referenceOnly'))
    })
    .join('\n')
  return store.sendChat(chair.id, chat.id, text, {
    start,
    address: { revision: address.revision, recipients: address.recipients },
  })
}
