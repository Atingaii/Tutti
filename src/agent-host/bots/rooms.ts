import {
  botChats,
  normalizeBotCollab,
  type Bot,
  type BotChat,
  type RoomAssistant,
} from '@shared/bots'
import {
  isBotMembers,
  memberKey,
  type BotMember,
  type BotOrigin,
  type BotRoomAction,
} from '@shared/bot-rooms'
import { HostError, notFound } from '../errors'

export function acceptsMember(bot: Bot | undefined, chair: string | null): Bot {
  if (!bot) throw notFound('The selected Bot is no longer available.')
  const policy = normalizeBotCollab(bot.collab)
  if (
    bot.id === chair ||
    (policy.private ? !chair || !policy.exceptions.includes(chair) : !policy.acceptHandoffs)
  )
    throw new HostError('forbidden', 'This Bot does not accept this handoff.')
  if (bot.paused) throw new HostError('conflict', 'The selected Bot is paused.')
  return bot
}

function sameOrigin(first: BotOrigin, second: BotOrigin) {
  return first.sessionId === second.sessionId && first.messageId === second.messageId
}

export function roomChange(
  bot: Bot,
  input: BotRoomAction,
  automatic: boolean,
  now: number,
  newId: () => string,
) {
  const previous = botChats(bot).find(
    (c) =>
      c.room &&
      (input.kind === 'update'
        ? c.id === input.chatId
        : input.itemId
          ? c.room.itemId === input.itemId
          : input.origin && c.room.origins?.some((origin) => sameOrigin(origin, input.origin!))),
  )
  if (input.kind === 'update') {
    if (!previous?.room) throw notFound('Room not found.')
    if (input.revision !== previous.room.revision)
      throw new HostError('conflict', 'The room changed. Review the current membership first.')
  }
  if (previous?.archived || (input.kind === 'create' && previous?.room?.archived))
    throw new HostError('conflict', 'This room is archived. Restore it before using it.')
  const prior = previous?.room
  const members = new Map((prior?.members ?? []).map((member) => [memberKey(member), member]))
  const removed = new Map((prior?.removed ?? []).map((member) => [memberKey(member), member]))
  const added: BotMember[] = []
  if (input.members) {
    const next = new Set(input.members.map(memberKey))
    if (input.kind === 'update') {
      for (const [key, member] of members)
        if (!next.has(key)) {
          members.delete(key)
          removed.set(key, member)
        }
    }
    for (const member of input.members) {
      const key = memberKey(member)
      if (members.has(key)) continue
      if (automatic && removed.has(key))
        throw new HostError('forbidden', 'Only the owner may invite a removed member again.')
      removed.delete(key)
      members.set(key, member)
      added.push(member)
    }
  }
  const roster = [...members.values()]
  const excluded = [...removed.values()]
  if (!isBotMembers(roster))
    throw new HostError('conflict', 'The room membership limit was reached.')
  const origins = prior?.origins?.slice() ?? []
  if (
    input.kind === 'create' &&
    input.origin &&
    !origins.some((o) => sameOrigin(o, input.origin!))
  ) {
    if (origins.length >= 100)
      throw new HostError('conflict', 'This room has too many linked messages.')
    origins.push(input.origin)
  }
  if (
    previous &&
    input.kind === 'create' &&
    !added.length &&
    origins.length === (prior?.origins?.length ?? 0)
  )
    return { chat: previous, added, unchanged: true }
  const change = input.kind === 'update' ? input : undefined
  const itemId = prior?.itemId ?? (input.kind === 'create' ? input.itemId : undefined)
  // Pinning or renaming still advances the edit revision for stale clients. It must not
  // invalidate the owner's prior turns or a prepared context handoff for the same audience.
  const metadataOnly =
    prior &&
    change &&
    !added.length &&
    roster.length === prior.members.length &&
    (change.archived ?? prior.archived) === prior.archived
  const chat: BotChat = {
    id: previous?.id ?? newId(),
    kind: 'room',
    sessionId: previous?.sessionId ?? null,
    title: (change?.title ?? previous?.title ?? input.title!).trim(),
    titleManuallySet: true,
    createdAt: previous?.createdAt ?? now,
    updatedAt: now,
    archived: false,
    ...(previous?.level ? { level: previous.level } : {}),
    room: {
      revision: (prior?.revision ?? 0) + 1,
      ...(metadataOnly ? { contextRevision: prior.contextRevision ?? prior.revision } : {}),
      members: roster,
      pinned: change?.pinned ?? prior?.pinned ?? false,
      archived: change?.archived ?? prior?.archived ?? false,
      ...(itemId ? { itemId } : {}),
      ...(origins.length ? { origins } : {}),
      ...(excluded.length ? { removed: excluded } : {}),
    },
  }
  return { chat, added, unchanged: false }
}

/** The roster authorizes use. The binding alone never does, even after a crash. */
export function roomOwns(
  bot: Bot,
  chair: Bot | undefined,
  chat: BotChat | null | undefined,
): boolean {
  return !!(
    bot.roomOf &&
    chair &&
    !chair.paused &&
    chair.id === bot.roomOf.botId &&
    chat?.id === bot.roomOf.chatId &&
    !chat.archived &&
    chat.room &&
    !chat.room.archived &&
    chat.room.members.some((m) => m.hostId === null && m.botId === bot.id)
  )
}

export function roomProfiles(chair: Bot, bots: ReadonlyMap<string, Bot>): RoomAssistant[] {
  const profiles: RoomAssistant[] = []
  for (const chat of botChats(chair)) {
    if (!chat.room) continue
    const append = (m: BotMember, removed: boolean) => {
      const child = m.hostId === null ? bots.get(m.botId) : undefined
      if (child?.roomOf?.botId !== chair.id || child.roomOf.chatId !== chat.id) return
      const { id, handle, name, avatar, description } = child
      profiles.push({
        chatId: chat.id,
        id,
        handle,
        name,
        avatar,
        description,
        ...(removed ? { removed: true } : {}),
        work: [],
      })
    }
    for (const m of chat.room.members) append(m, false)
    for (const m of chat.room.removed ?? []) append(m, true)
  }
  return profiles
}
