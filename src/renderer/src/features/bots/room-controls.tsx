import { lazy, Suspense, useMemo, useState } from 'react'
import { useTranslation } from 'react-i18next'
import {
  Add01Icon,
  ArrowLeft01Icon,
  ArrowDown01Icon,
  Tick02Icon,
  UserGroupIcon,
} from '@hugeicons/core-free-icons'
import { limitSidebarRows } from '@shared/sidebar-drafts'
import { memberKey, ROOM_MEMBER_LIMIT, type BotMember, type BotOrigin } from '@shared/bot-rooms'
import { botChatOfSession, type BotView } from '@shared/bots'
import { Button } from '@renderer/components/ui/button'
import {
  Dialog,
  DialogContent,
  DialogDescription,
  DialogFooter,
  DialogHeader,
  DialogTitle,
} from '@renderer/components/ui/dialog'
import {
  DropdownMenu,
  DropdownMenuContent,
  DropdownMenuItem,
  DropdownMenuTrigger,
} from '@renderer/components/ui/dropdown-menu'
import { Input } from '@renderer/components/ui/input'
import { Skeleton } from '@renderer/components/ui/skeleton'
import { toBotPerspectiveHostId } from '@shared/bot-session-mentions'
import { Glyph } from '@renderer/features/shell/glyph'
import { botHost, errorMessage } from '@renderer/lib/host'
import { hostPath, onHost } from '@renderer/lib/host-paths'
import { openBotTask, setBotPanelOverlay } from '@renderer/stores/bot-panel'
import { useThreadsStore } from '@renderer/stores/threads'
import { sortedBots, useBotsStore } from '@renderer/stores/bots'
import { useDailyBotId } from '@renderer/stores/daily-bot'
import {
  isAway,
  useHostsStore,
  useOtherHost,
  useResolvedHostLabel,
  useResolveHostLabel,
} from '@renderer/stores/hosts'
import { openBot, openRooms, openSession } from '@renderer/stores/view'
import { BotAvatar } from './bot-avatar'
import { openBotChat } from './open-bot-chat'
import { TurnDots } from '../session/turn-dots'
import { workPriority, type RoomReceipt } from './room-work'
import { WorkRow } from '../session/entries/collaboration'
import {
  canInviteBot,
  changeRoom,
  clientHost,
  enterRoom,
  useMembers,
  roomAssistant,
  type MemberProfile,
  useRoomActivity,
  type RoomActivity,
  worksFor,
  type RoomChat,
} from './room-model'
import { pickRecipient } from '../session/composer/bot-address'

export type RoomTarget = { bot: BotView; chat: RoomChat }

function Face({ bot }: { bot: MemberProfile }) {
  return <BotAvatar botId={bot.id} name={bot.name} avatar={bot.avatar} size={22} />
}

export function RoomFaces({
  bot,
  chat,
  onMember,
}: RoomTarget & { onMember?: (member: BotMember) => void }) {
  const { t } = useTranslation('bots')
  const byId = useBotsStore((s) => s.byId)
  const homes = useBotsStore((s) => s.homes)
  const roster = [{ hostId: null, botId: bot.id }, ...chat.room.members]
  return (
    <span className="flex shrink-0 items-center -space-x-1 @max-sm/room-row:[&>span~span]:hidden">
      {roster.slice(0, 4).map((member) => {
        const assistant = roomAssistant(bot, chat.id, member)
        const target = assistant ?? byId[member.botId]
        const known =
          target &&
          (assistant ||
            (homes[member.botId] ?? null) === clientHost(member.hostId, homes[bot.id] ?? null))
        const label = known ? target.name : member.botId
        const face = known ? <Face bot={target} /> : <Glyph icon={UserGroupIcon} size={16} />
        const style =
          'relative grid size-6 place-items-center rounded-lg bg-background text-tertiary'
        return onMember ? (
          <button
            key={memberKey(member)}
            type="button"
            title={label}
            aria-label={label}
            onClick={() => onMember(member)}
            className={style + ' focus-ring hover:z-10 hover:bg-subtle'}
          >
            {face}
          </button>
        ) : (
          <span key={memberKey(member)} title={label} className={style}>
            {face}
          </span>
        )
      })}
      {roster.length > 4 && (
        <span
          className="relative rounded-full bg-subtle px-1 text-hint text-secondary"
          title={t('rooms.moreMembers', { count: roster.length })}
        >
          +{roster.length - 4}
        </span>
      )}
    </span>
  )
}

const NewBotPage = lazy(() => import('./new-bot-page'))

export function RoomEditor({
  close,
  target,
  preferredHostId,
  preferredChairId,
  from,
}: {
  close: () => void
  target?: RoomTarget
  preferredHostId?: string | null
  preferredChairId?: string
  from?: { bot: BotView; origin: BotOrigin; title: string; itemId?: string }
}) {
  const { t } = useTranslation('bots')
  const byId = useBotsStore((s) => s.byId)
  const label = useResolveHostLabel()
  const daily = useDailyBotId()
  const chairs = useMemo(() => sortedBots(byId).filter((b) => !b.specialistOf), [byId])
  const [chairId, setChair] = useState(() => {
    if (target) return target.bot.id
    if (from) return from.bot.id
    if (preferredChairId) return preferredChairId
    const candidates = chairs.filter(
      (b) => !b.paused && (preferredHostId === undefined || botHost(b.id) === preferredHostId),
    )
    return (candidates.find((b) => b.id === daily) ?? candidates[0])?.id ?? ''
  })
  const chair = byId[chairId]
  const choices = useMembers(chairId, target?.chat.id, true)
  const [members, setMembers] = useState<BotMember[]>(target?.chat.room.members ?? [])
  const [newHome, setNewHome] = useState<string | null | undefined>(() =>
    !chairId && !chairs.some((b) => !b.paused) ? (preferredHostId ?? null) : undefined,
  )
  const [query, setQuery] = useState('')
  const [title, setTitle] = useState(target?.chat.title ?? from?.title.slice(0, 120) ?? '')
  const [error, setError] = useState('')
  const [reviewMembers, setReviewMembers] = useState(false)
  const [busy, setBusy] = useState(false)
  const home = chairId ? botHost(chairId) : (preferredHostId ?? null)
  const other = useOtherHost(home)
  const away = !!home && (!other || isAway(other.connection))
  const paused = !target && chair?.paused
  const canSave = Boolean(title.trim() && !busy && chair && !away && !paused)
  const selected = new Set(members.map(memberKey))
  // Keep rows in place while editing, including unavailable members the owner may remove.
  const joined = new Map(target?.chat.room.members.map((m) => [memberKey(m), m]))
  const candidates = new Map(joined)
  for (const [key, choice] of choices) {
    if (choice.allowed || selected.has(key)) candidates.set(key, choice.member)
  }
  for (const member of members) candidates.set(memberKey(member), member)
  const all = [...candidates.values()]
  const filter = all.length > 6 ? query.trim().toLowerCase() : ''
  const shown = all.filter((m) => {
    const b = choices.get(memberKey(m))?.bot
    return (
      !filter ||
      [b?.name, b && '@' + b.handle, b?.description, m.botId, label(clientHost(m.hostId, home))]
        .join(' ')
        .toLowerCase()
        .includes(filter)
    )
  })
  const localOnly = (m: BotMember) => !!roomAssistant(chair, target?.chat.id, m)
  const groups = [
    { label: 'rooms.roomOnly', items: shown.filter(localOnly) },
    {
      label: 'rooms.invited',
      items: shown.filter((m) => joined.has(memberKey(m)) && !localOnly(m)),
    },
    {
      label: 'rooms.available',
      items: shown.filter((m) => !joined.has(memberKey(m)) && !localOnly(m)),
    },
  ] as const
  const toggle = (member: BotMember) => {
    const key = memberKey(member)
    setError('')
    setReviewMembers(false)
    setMembers(
      selected.has(key) ? members.filter((m) => memberKey(m) !== key) : [...members, member],
    )
  }
  const changeChair = (id: string) => {
    if (id === chairId) return
    const nextHome = botHost(id)
    const self = useHostsStore.getState().status?.self.hostId
    // Member addresses and private invitations are relative to the chair.
    const guests = members.filter((m) => m.botId !== id)
    const next = guests.flatMap((m) => {
      const bot = choices.get(memberKey(m))?.bot
      if (!bot || 'chatId' in bot || bot.paused) return []
      const hostId = toBotPerspectiveHostId(clientHost(m.hostId, home), nextHome, self)
      if (hostId === undefined || !canInviteBot(bot, id, hostId)) return []
      return [{ botId: bot.id, hostId }]
    })
    setChair(id)
    setMembers(next)
    setQuery('')
    setReviewMembers(next.length < guests.length)
    setError('')
  }
  const save = async () => {
    if (!canSave || !chair) return
    setBusy(true)
    setError('')
    try {
      const chatId = await changeRoom(
        chair.id,
        target
          ? {
              kind: 'update',
              revision: target.chat.room.revision,
              chatId: target.chat.id,
              title: title.trim(),
              members,
            }
          : {
              kind: 'create',
              members,
              title: title.trim(),
              ...(from
                ? { origin: from.origin, ...(from.itemId ? { itemId: from.itemId } : {}) }
                : {}),
            },
      )
      close()
      if (!target) enterRoom(chair.id, chatId)
    } catch (e) {
      setError(errorMessage(e))
      setBusy(false)
    }
  }
  if (newHome !== undefined) {
    const cancel = () => {
      if (!chairId && !chairs.some((b) => !b.paused)) close()
      else setNewHome(undefined)
    }
    return (
      <Dialog
        open
        onOpenChange={(open) => {
          if (!open && !busy) cancel()
        }}
      >
        <DialogContent
          showCloseButton={!busy}
          className="h-[90dvh] overflow-hidden p-0 sm:max-w-2xl"
        >
          <DialogHeader className="sr-only">
            <DialogTitle>{t(chairId ? 'rooms.inviteNewBot' : 'rooms.createChair')}</DialogTitle>
            <DialogDescription>
              {t(chairId ? 'rooms.inviteNote' : 'rooms.chairNote')}
            </DialogDescription>
          </DialogHeader>
          <Suspense fallback={<Skeleton className="size-full" />}>
            <NewBotPage
              key={newHome ?? ''}
              hostId={newHome}
              invitation={{
                asChair: !chairId,
                onSaving: setBusy,
                cancel,
                created: (botId, createdHome) => {
                  const hostId = toBotPerspectiveHostId(
                    createdHome,
                    home,
                    useHostsStore.getState().status?.self.hostId,
                  )
                  if (!chairId) setChair(botId)
                  else if (hostId === undefined) setError(t('rooms.recheck'))
                  else {
                    setQuery('')
                    toggle({ botId, hostId })
                  }
                  setNewHome(undefined)
                },
              }}
            />
          </Suspense>
        </DialogContent>
      </Dialog>
    )
  }
  return (
    <Dialog
      open
      onOpenChange={(open) => {
        if (!open && !busy) close()
      }}
    >
      <DialogContent className="max-h-[90dvh] overflow-y-auto sm:max-w-md">
        <DialogHeader>
          <DialogTitle>{t(target ? 'rooms.edit' : 'rooms.new')}</DialogTitle>
          <DialogDescription className="sr-only">
            {t(target ? 'rooms.inviteHelp' : 'rooms.newHelp')}
          </DialogDescription>
        </DialogHeader>
        <form
          className="flex min-w-0 flex-col gap-3"
          onSubmit={(event) => {
            event.preventDefault()
            void save()
          }}
        >
          <Input
            autoFocus
            disabled={busy}
            maxLength={120}
            value={title}
            onChange={(e) => setTitle(e.target.value)}
            aria-label={t('rooms.name')}
            placeholder={t('rooms.name')}
          />
          <div className="flex min-w-0 items-center gap-3 text-small">
            <span className="shrink-0 text-secondary">{t('rooms.chair')}</span>
            {chair && (target || from) ? (
              <span className="flex min-w-0 flex-1 items-center gap-2">
                <Face bot={chair} />
                <span className="truncate font-medium">{chair.name}</span>
                <span className="truncate text-secondary">{label(home)}</span>
              </span>
            ) : (
              <DropdownMenu>
                <DropdownMenuTrigger
                  render={
                    <Button
                      variant="outline"
                      size="sm"
                      disabled={!!target || !!from || busy || !chairs.length}
                      className="min-w-0 flex-1 justify-start"
                    />
                  }
                >
                  {chair && <Face bot={chair} />}
                  <span className="flex-1 truncate text-start">
                    {chair
                      ? [chair.name, label(home)].filter(Boolean).join(' · ')
                      : t('rooms.selectHost')}
                  </span>
                  {!target && !from && <Glyph icon={ArrowDown01Icon} size={14} />}
                </DropdownMenuTrigger>
                <DropdownMenuContent align="start" className="max-h-64 overflow-y-auto">
                  {chairs.map((b) => (
                    <DropdownMenuItem
                      key={b.id}
                      disabled={b.paused}
                      onClick={() => changeChair(b.id)}
                    >
                      <Face bot={b} />
                      <span className="truncate">
                        {[`${b.name} @${b.handle}`, label(botHost(b.id))]
                          .filter(Boolean)
                          .join(' · ')}
                      </span>
                      {b.id === chairId && <Glyph icon={Tick02Icon} size={14} />}
                    </DropdownMenuItem>
                  ))}
                </DropdownMenuContent>
              </DropdownMenu>
            )}
          </div>
          <div className="flex items-center justify-between gap-2 border-t border-border pt-2 text-small text-secondary">
            <span>
              {t('rooms.members')}
              {chairId && <span> · {members.length}</span>}
            </span>
            <Button
              type="button"
              variant="ghost"
              size="xs"
              disabled={busy || members.length >= ROOM_MEMBER_LIMIT}
              onClick={() => {
                setError('')
                setNewHome(home)
              }}
            >
              <Glyph icon={Add01Icon} size={14} />
              {t(chairId ? 'rooms.newPersonal' : 'rooms.createChair')}
            </Button>
          </div>
          {all.length > 6 && (
            <Input
              aria-label={t('rooms.find')}
              placeholder={t('rooms.find')}
              value={query}
              onChange={(e) => setQuery(e.target.value)}
            />
          )}
          <div className="max-h-72 min-w-0 overflow-y-auto overscroll-contain">
            {groups.map(
              ({ items, label: heading }) =>
                items.length > 0 && (
                  <div
                    key={heading}
                    role="group"
                    aria-label={t(heading)}
                    className="not-first:mt-2"
                  >
                    {(target || heading !== 'rooms.available') && (
                      <h4 className="px-2 pb-1 text-caption font-medium text-secondary">
                        {t(heading)}
                      </h4>
                    )}
                    {items.map((m) => {
                      const key = memberKey(m)
                      const b = choices.get(key)?.bot
                      const active = selected.has(key)
                      const assistant = b && 'chatId' in b
                      const hostLabel = label(clientHost(m.hostId, home))
                      return (
                        <button
                          type="button"
                          key={key}
                          aria-pressed={active}
                          disabled={
                            busy ||
                            (!active &&
                              (members.length >= ROOM_MEMBER_LIMIT || (!assistant && b?.paused)))
                          }
                          onClick={() => toggle(m)}
                          className="focus-ring flex w-full items-center gap-2 rounded-lg p-2 text-start hover:bg-subtle disabled:opacity-50"
                        >
                          {b ? <Face bot={b} /> : <Glyph icon={UserGroupIcon} size={18} />}
                          <span className="flex min-w-0 flex-1 flex-col truncate text-ui">
                            <span className="truncate">
                              {b?.name ?? m.botId}{' '}
                              {b && !assistant && (
                                <span className="text-secondary">@{b.handle}</span>
                              )}
                            </span>
                            <span className="truncate text-hint text-tertiary">
                              {!assistant && hostLabel && hostLabel + ' · '}
                              {assistant
                                ? b.description
                                : b
                                  ? b.paused
                                    ? t('rooms.paused')
                                    : b.description || b.agentId
                                  : t('rooms.unavailable')}
                            </span>
                          </span>
                          {active && <Glyph icon={Tick02Icon} size={16} />}
                        </button>
                      )
                    })}
                  </div>
                ),
            )}
            {!shown.length && (
              <p className="p-3 text-center text-small text-secondary">
                {t(
                  filter
                    ? 'rooms.noMatchingBots'
                    : !chairId
                      ? 'rooms.chooseChairFirst'
                      : 'rooms.noneToInvite',
                )}
              </p>
            )}
          </div>
          {reviewMembers && (
            <p role="status" className="text-small text-secondary">
              {t('rooms.reviewMembers')}
            </p>
          )}
          {(error || away || paused || (chairId && !chair)) && (
            <p role="alert" className="text-small text-destructive">
              {error ||
                t(!chair ? 'rooms.missingBot' : away ? 'rooms.offline' : 'rooms.chairPaused')}
            </p>
          )}
          <DialogFooter>
            <Button type="button" variant="ghost" disabled={busy} onClick={close}>
              {t('rooms.cancel')}
            </Button>
            <Button type="submit" disabled={!canSave}>
              {t(target ? 'rooms.save' : 'rooms.create')}
            </Button>
          </DialogFooter>
        </form>
      </DialogContent>
    </Dialog>
  )
}

function RoomMember({
  bot,
  chat,
  member,
  close,
}: RoomTarget & { member: BotMember; close: () => void }) {
  const { t } = useTranslation('bots')
  const chair = member.botId === bot.id && member.hostId === null
  const choice = useMembers(bot.id, chat.id).get(memberKey(member))
  const peer = chair ? bot : choice?.bot
  const assistant = peer && 'chatId' in peer
  const home = clientHost(member.hostId, botHost(bot.id))
  const label = useResolveHostLabel()
  const requests = useBotsStore((s) => s.requestsById)
  const work = worksFor(bot, chat, member, requests)
  const joined = chat.room.members.some((m) => memberKey(m) === memberKey(member))
  return (
    <Dialog
      open
      onOpenChange={(open) => {
        if (!open) close()
      }}
    >
      <DialogContent className="max-h-[90dvh] overflow-y-auto sm:max-w-sm">
        <DialogHeader>
          <DialogTitle className="flex items-center gap-2">
            {peer && <Face bot={peer} />}
            {peer?.name ?? member.botId}
          </DialogTitle>
          <DialogDescription>
            {assistant
              ? t('rooms.roomOnly')
              : peer
                ? ['@' + peer.handle, label(home), peer.agentId].filter(Boolean).join(' · ')
                : t('rooms.unavailable')}
          </DialogDescription>
        </DialogHeader>
        {peer && (
          <p className="text-small text-secondary">
            {chair ? t('rooms.chair') + ' · ' : ''}
            {peer.description}
          </p>
        )}
        {work.map((w) => (
          <Button
            key={w.id}
            variant="ghost"
            disabled={!w.sessionId}
            className="w-full justify-start"
            onClick={() => {
              if (w.sessionId) {
                close()
                openSession(w.sessionId, onHost(home, w.projectPath))
              }
            }}
          >
            <span className="truncate">{w.title}</span>
            <span className="ms-auto text-hint text-secondary">{t('rooms.viewWork')}</span>
          </Button>
        ))}
        <DialogFooter>
          {peer && !assistant && (
            <Button
              type="button"
              variant="outline"
              onClick={() => {
                close()
                openBot(peer.id)
              }}
            >
              {t('rooms.viewBot')}
            </Button>
          )}
          {!chair && peer && (
            <Button
              type="button"
              disabled={
                !joined || !choice?.allowed || (!assistant && peer.paused) || chat.room.archived
              }
              onClick={() => {
                pickRecipient(bot, chat, member)
                close()
              }}
            >
              {t('rooms.address', { name: peer.name })}
            </Button>
          )}
        </DialogFooter>
      </DialogContent>
    </Dialog>
  )
}

export function RoomBrief({ bot, chat }: RoomTarget) {
  const activity = useRoomActivity(bot, chat)
  if (!activity.work.length && !chat.room.origins?.length) return null
  return (
    <div className="mt-2 flex w-full max-w-prose flex-col gap-2 text-start text-small text-secondary">
      <RoomLinks bot={bot} chat={chat} activity={activity} preview />
    </div>
  )
}

export function RoomWork({ bot, chat, activity }: RoomTarget & { activity: RoomActivity }) {
  return (
    <div className="kbp-scroll">
      <div className="flex min-w-0 flex-col gap-3 p-3 text-small text-secondary">
        <span className="flex min-w-0 items-center gap-2">
          <RoomFaces bot={bot} chat={chat} />
          <span className="truncate font-medium text-primary">{chat.title}</span>
        </span>
        <RoomLinks bot={bot} chat={chat} activity={activity} />
      </div>
    </div>
  )
}

function ReceiptRow({ bot, chat, receipt: r }: RoomTarget & { receipt: RoomReceipt }) {
  const { t } = useTranslation('bots')
  const home = botHost(bot.id)
  const target = clientHost(r.hostId, home)
  const worker = useBotsStore((s) => (s.homes[r.botId] === target ? s.byId[r.botId] : undefined))
  const host = useResolvedHostLabel(target)
  const assistant = roomAssistant(bot, chat.id, r)
  const profile = assistant ?? worker
  const name = profile?.name ?? r.name
  const request = r.request
  const detail = request?.sessionId ? request : r.dispatch
  const sessionId = detail?.sessionId
  const hostId = request?.sessionId
    ? request.targetHostId
    : clientHost(r.dispatch?.targetHostId ?? r.hostId, home)
  const openTask =
    request && worker
      ? () => {
          if (bot.id !== worker.id) openBot(worker.id)
          openBotTask(worker.id, 'request', request.id)
        }
      : undefined
  return (
    <div className="flex min-w-0 flex-col gap-1 py-1">
      <div className="flex min-w-0 items-center gap-1.5">
        {profile && <Face bot={profile} />}
        <span className="truncate font-medium text-primary">
          {name || r.title || t('rooms.task')}
        </span>
        <span className="truncate text-hint text-tertiary">
          {assistant ? t('rooms.roomOnly') : host}
          {r.archived && <> · {t('rooms.archived')}</>}
        </span>
        <span className="ms-auto inline-flex shrink-0 items-center gap-1">
          {r.status === 'running' && <TurnDots phase="working" className="text-(--thread-fox)" />}
          {r.status === 'delivered' ? t('rooms.done') : t(`requestStatus.${r.status}`)}
        </span>
      </div>
      {openTask ? (
        <button
          type="button"
          onClick={openTask}
          className="focus-ring line-clamp-2 max-w-full self-start rounded-md text-start font-medium wrap-anywhere hover:underline"
        >
          {r.title && name !== r.title ? r.title : t('rooms.task')}
        </button>
      ) : name && r.title && name !== r.title ? (
        <span className="line-clamp-2 font-medium wrap-anywhere">{r.title}</span>
      ) : null}
      {r.summary && (
        <span className="line-clamp-2 whitespace-pre-wrap wrap-anywhere text-hint text-tertiary">
          {r.summary}
        </span>
      )}
      {((sessionId && detail) || r.entryId) && (
        <div className="flex flex-wrap items-center gap-1">
          {sessionId && detail && (
            <Button
              size="xs"
              variant="ghost"
              onClick={() => openSession(sessionId, onHost(hostId, hostPath(detail.projectPath)))}
            >
              {t('rooms.viewWork')}
            </Button>
          )}
          {r.entryId && (
            <Button
              size="xs"
              variant="ghost"
              onClick={() => {
                setBotPanelOverlay(bot.id, false)
                openBotChat(bot.id, r.sessionId, r.entryId)
              }}
            >
              {t('rooms.viewReceipt')}
            </Button>
          )}
        </div>
      )}
    </div>
  )
}

function RoomLinks({
  bot,
  chat,
  activity,
  preview,
}: RoomTarget & { activity: RoomActivity; preview?: boolean }) {
  const { t } = useTranslation('bots')
  const { t: ts } = useTranslation('sidebar')
  const [all, setAll] = useState(false)
  const sources = chat.room.origins ?? []
  const { work, chair } = activity
  const ordered = useMemo(() => [...work].sort((a, b) => workPriority(a) - workPriority(b)), [work])
  const { rows, hidden } = limitSidebarRows(
    ordered,
    all,
    (r) => workPriority(r) < 2,
    preview ? 3 : 8,
    1,
  )
  return (
    <>
      {sources.map(({ sessionId, messageId }, i) => {
        const original = botChatOfSession(bot, sessionId)
        return (
          <Button
            key={sessionId + ':' + messageId}
            size="xs"
            variant="outline"
            className="max-w-full self-start"
            disabled={!original || original.archived}
            onClick={() => openBotChat(bot.id, sessionId, messageId)}
          >
            <span className="truncate">
              {t('rooms.source')}
              {sources.length > 1 ? ' ' + (i + 1) : ''} · {bot.name}
            </span>
          </Button>
        )
      })}
      {work.length || !preview ? (
        <strong className="text-caption text-tertiary">{t('rooms.linked')}</strong>
      ) : null}
      {!preview && chair && (
        <button
          type="button"
          className="focus-ring flex min-w-0 items-center gap-1.5 rounded-md py-1 text-start hover:underline"
          onClick={() => {
            setBotPanelOverlay(bot.id, false)
            const thread =
              chat.sessionId && useThreadsStore.getState().replicas[chat.sessionId]?.state
            openBotChat(bot.id, chat.sessionId, thread ? thread.order.at(-1) : null)
          }}
        >
          <Face bot={bot} />
          <span className="truncate font-medium text-primary">{bot.name}</span>
          <span className="ms-auto inline-flex shrink-0 items-center gap-1">
            {chair === 'running' && <TurnDots phase="working" className="text-(--thread-fox)" />}
            {chair === 'waiting_user' ? t('rooms.waiting') : t('rooms.chairWorking')}
          </span>
        </button>
      )}
      <div className="flex min-w-0 flex-col gap-2 divide-y divide-border">
        {rows.map((r) =>
          'source' in r ? (
            <WorkRow key={r.id} request={r} chair={bot} />
          ) : (
            <ReceiptRow key={'receipt:' + r.id} receipt={r} bot={bot} chat={chat} />
          ),
        )}
      </div>
      {!work.length && !chair && !preview && <p className="kbp-none">{t('rooms.noWork')}</p>}
      {(all || hidden > 0) && (
        <Button variant="ghost" size="xs" onClick={() => setAll(!all)} aria-expanded={all}>
          {all ? ts('list.showLess') : ts('list.showMore', { count: hidden })}
        </Button>
      )}
    </>
  )
}

export function RoomHeader({ bot, chat }: RoomTarget) {
  const { t } = useTranslation('bots')
  const [editing, setEditing] = useState(false)
  const [member, setMember] = useState<BotMember | null>(null)
  return (
    <>
      <Button
        type="button"
        size="icon-compact"
        variant="ghost"
        aria-label={t('rooms.back')}
        onClick={openRooms}
      >
        <Glyph icon={ArrowLeft01Icon} size={16} />
      </Button>
      <button
        type="button"
        className="kbw-ident min-w-0"
        onClick={() => setEditing(true)}
        aria-label={t('rooms.edit')}
        title={chat.title}
      >
        <h1 className="kbw-ident__name">{chat.title}</h1>
        <Glyph icon={ArrowDown01Icon} size={14} />
      </button>
      <RoomFaces bot={bot} chat={chat} onMember={setMember} />
      {editing && <RoomEditor target={{ bot, chat }} close={() => setEditing(false)} />}
      {member && <RoomMember member={member} bot={bot} chat={chat} close={() => setMember(null)} />}
    </>
  )
}
