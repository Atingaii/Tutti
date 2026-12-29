import { useMemo, useState } from 'react'
import { useTranslation } from 'react-i18next'
import { Add01Icon, MoreHorizontalIcon, PinIcon, UserGroupIcon } from '@hugeicons/core-free-icons'
import { useShallow } from 'zustand/react/shallow'
import { botChats } from '@shared/bots'
import { toBotPerspectiveHostId } from '@shared/bot-session-mentions'
import { limitSidebarRows } from '@shared/sidebar-drafts'
import { css as generalCss } from '@renderer/components/affect/settings-general'
import {
  AlertDialog,
  AlertDialogContent,
  AlertDialogDescription,
  AlertDialogFooter,
  AlertDialogHeader,
  AlertDialogTitle,
} from '@renderer/components/ui/alert-dialog'
import { Button } from '@renderer/components/ui/button'
import {
  DropdownMenu,
  DropdownMenuContent,
  DropdownMenuItem,
  DropdownMenuTrigger,
} from '@renderer/components/ui/dropdown-menu'
import {
  Empty,
  EmptyDescription,
  EmptyHeader,
  EmptyMedia,
  EmptyTitle,
} from '@renderer/components/ui/empty'
import { Input } from '@renderer/components/ui/input'
import { Skeleton } from '@renderer/components/ui/skeleton'
import { toast } from '@renderer/components/ui/toast'
import '@renderer/features/routines/routines.css'
import { Glyph } from '@renderer/features/shell/glyph'
import { compactAgo, fullTime } from '@renderer/lib/format'
import { botHost, errorMessage } from '@renderer/lib/host'
import { usePersistentStyles } from '@renderer/lib/persistent-styles'
import { useBotsStore } from '@renderer/stores/bots'
import { isAway, useHostsStore, useOtherHost, useResolvedHostLabel } from '@renderer/stores/hosts'
import { useSessionsStore } from '@renderer/stores/sessions'
import { openRoomsForHost } from '@renderer/stores/view'
import { RoomEditor, RoomFaces, type RoomTarget } from './room-controls'
import { changeRoom, enterRoom, isRoomChat, useRoomActivity } from './room-model'

const ROOM_STYLES = [{ id: 'ui-settings-general', css: generalCss }]

function RoomRow({ bot, chat, edit }: RoomTarget & { edit: () => void }) {
  const { t } = useTranslation('bots')
  const [deleting, setDeleting] = useState(false)
  const [busy, setBusy] = useState(false)
  const home = botHost(bot.id)
  const host = useOtherHost(home)
  const label = useResolvedHostLabel(home)
  const { summary, work, totalWaiting, working } = useRoomActivity(bot, chat)
  const latest = work[0]
  const at = Math.max(chat.updatedAt, summary?.updatedAt ?? 0, latest?.updatedAt ?? 0)
  const waiting = totalWaiting > 0
  const running = working > 0
  const away = !!home && (!host || isAway(host.connection))
  const unread = summary?.attention === 'unread'
  const status = away
    ? t('rooms.offline')
    : waiting
      ? t('rooms.waiting')
      : running
        ? t('rooms.running')
        : bot.paused
          ? t('rooms.paused')
          : null
  const line =
    latest && latest.updatedAt >= (summary?.lastTurn?.endedAt ?? 0)
      ? latest.summary || latest.title
      : summary?.lastTurn?.summary
  const details = [t('rooms.hostedBy', { name: bot.name }), label].filter(Boolean).join(' · ')
  const change = async (action: 'pinned' | 'archived' | 'delete') => {
    if (busy) return
    setBusy(true)
    try {
      if (action === 'delete') await useBotsStore.getState().deleteChat(bot.id, chat.id)
      else
        await changeRoom(bot.id, {
          kind: 'update',
          chatId: chat.id,
          revision: chat.room.revision,
          [action]: !chat.room[action],
        })
    } catch (error) {
      toast(errorMessage(error), undefined, { tone: 'warning' })
    } finally {
      setBusy(false)
      setDeleting(false)
    }
  }
  return (
    <div
      className="group @container/room-row flex min-w-0 items-center gap-1 rounded-lg pe-2 hover:bg-(--bg-hover)"
      role="listitem"
    >
      <button
        type="button"
        onClick={() => enterRoom(bot.id, chat.id)}
        className="focus-ring grid min-w-0 flex-1 grid-cols-[auto_minmax(0,1fr)_auto] items-center gap-x-3 gap-y-1 rounded-lg p-3 text-start"
      >
        <span className="row-span-2 flex @max-sm/room-row:row-span-1">
          <RoomFaces bot={bot} chat={chat} />
        </span>
        <span className="flex min-w-0 flex-1 flex-col gap-1">
          <span className="flex min-w-0 items-center gap-1.5 text-ui font-medium">
            {unread && (
              <span
                role="img"
                aria-label={t('rooms.unread')}
                className="size-1.5 shrink-0 rounded-full bg-primary"
              />
            )}
            <span className="truncate">{chat.title}</span>
            {chat.room.pinned && (
              <span title={t('rooms.pinned')} className="shrink-0 text-secondary">
                <Glyph icon={PinIcon} size={13} />
              </span>
            )}
          </span>
          <span className="truncate text-small text-secondary">
            {line || t('rooms.noMessages')}
          </span>
        </span>
        <span className="flex shrink-0 flex-col items-end gap-1 text-hint text-tertiary">
          <time title={fullTime(at)} dateTime={new Date(at).toISOString()}>
            {compactAgo(at)}
          </time>
          {status && <span className={waiting ? 'text-warning' : 'text-secondary'}>{status}</span>}
        </span>
        <span className="col-span-2 flex min-w-0 gap-1 text-hint text-tertiary @max-sm/room-row:col-span-3">
          <span className="truncate" title={details}>
            {details}
          </span>
          <span className="shrink-0">
            · {t('rooms.size', { count: chat.room.members.length + 1 })}
          </span>
        </span>
      </button>
      <DropdownMenu>
        <DropdownMenuTrigger
          render={
            <Button
              variant="ghost"
              size="icon-compact"
              aria-label={t('rooms.menu', { name: chat.title })}
              disabled={busy || away}
            />
          }
        >
          <Glyph icon={MoreHorizontalIcon} size={16} />
        </DropdownMenuTrigger>
        <DropdownMenuContent align="end">
          <DropdownMenuItem onClick={() => void change('pinned')}>
            {t(chat.room.pinned ? 'rooms.unpin' : 'rooms.pin')}
          </DropdownMenuItem>
          <DropdownMenuItem onClick={edit}>{t('rooms.rename')}</DropdownMenuItem>
          <DropdownMenuItem onClick={() => void change('archived')}>
            {t(chat.room.archived ? 'rooms.restore' : 'rooms.archive')}
          </DropdownMenuItem>
          {chat.room.archived && (
            <DropdownMenuItem
              variant="destructive"
              disabled={running || waiting}
              onClick={() => setDeleting(true)}
            >
              {t('rooms.delete')}
            </DropdownMenuItem>
          )}
        </DropdownMenuContent>
      </DropdownMenu>
      <AlertDialog
        open={deleting}
        onOpenChange={(open) => {
          if (!busy) setDeleting(open)
        }}
      >
        <AlertDialogContent>
          <AlertDialogHeader>
            <AlertDialogTitle>{t('rooms.delete')}</AlertDialogTitle>
            <AlertDialogDescription>
              {t('rooms.deleteNote', { name: chat.title })}
            </AlertDialogDescription>
          </AlertDialogHeader>
          <AlertDialogFooter>
            <Button variant="ghost" disabled={busy} onClick={() => setDeleting(false)}>
              {t('rooms.cancel')}
            </Button>
            <Button
              variant="destructive"
              disabled={busy || running || waiting}
              onClick={() => void change('delete')}
            >
              {t('rooms.delete')}
            </Button>
          </AlertDialogFooter>
        </AlertDialogContent>
      </AlertDialog>
    </div>
  )
}

export default function RoomsPage({
  preferredHostId,
  memberBotId,
}: {
  preferredHostId?: string | null
  memberBotId?: string
}) {
  usePersistentStyles(ROOM_STYLES)
  const { t } = useTranslation('bots')
  const { t: ts } = useTranslation('sidebar')
  const byId = useBotsStore((s) => s.byId)
  const homes = useBotsStore((s) => s.homes)
  const self = useHostsStore((s) => s.status?.self.hostId)
  const member =
    memberBotId && (homes[memberBotId] ?? null) === preferredHostId ? byId[memberBotId] : undefined
  const memberHome = memberBotId ? (preferredHostId ?? null) : null
  const memberHost = useOtherHost(memberHome)
  const memberLabel = useResolvedHostLabel(memberHome)
  const memberAway = !!memberHome && (!memberHost || isAway(memberHost.connection))
  const loaded = useBotsStore((s) => s.loaded)
  const error = useBotsStore((s) => s.error)
  const [editing, setEditing] = useState<RoomTarget | 'new' | null>(null)
  const [query, setQuery] = useState('')
  const [archive, setArchive] = useState(false)
  const [all, setAll] = useState(false)
  // A member's host is relative to the chair, and a copied Bot can have the same id elsewhere.
  const rooms = useMemo(
    () =>
      Object.values(byId).flatMap((bot) => {
        const home = homes[bot.id] ?? null
        return botChats(bot)
          .filter(isRoomChat)
          .flatMap((chat) => {
            const participants = chat.room.members.flatMap((m) => {
              const peer = byId[m.botId]
              return peer && toBotPerspectiveHostId(homes[m.botId] ?? null, home, self) === m.hostId
                ? [peer]
                : []
            })
            if (memberBotId && (!member || (bot !== member && !participants.includes(member))))
              return []
            return [{ bot, chat, participants }]
          })
      }),
    [byId, homes, self, member, memberBotId],
  )
  const updated = useSessionsStore(
    useShallow((s) =>
      rooms.map((r) => (r.chat.sessionId ? (s.byId[r.chat.sessionId]?.updatedAt ?? 0) : 0)),
    ),
  )
  const needle = query.trim().toLowerCase()
  const matches = rooms
    .map((r, i) => ({
      ...r,
      at: (r.bot.handoffs ?? []).reduce(
        (at, h) =>
          h.fromSessionId === r.chat.sessionId ? Math.max(at, h.endedAt ?? h.createdAt) : at,
        Math.max(r.chat.updatedAt, updated[i] ?? 0),
      ),
    }))
    .filter(
      ({ bot, chat, participants }) =>
        chat.room.archived === archive &&
        (!needle ||
          [
            chat.title,
            bot.name,
            '@' + bot.handle,
            ...participants.flatMap((m) => [m.name, '@' + m.handle]),
            ...(bot.roomAssistants ?? [])
              .filter((a) => !a.removed && a.chatId === chat.id)
              .map((a) => a.name),
          ]
            .join(' ')
            .toLowerCase()
            .includes(needle)),
    )
    .sort((a, b) => Number(b.chat.room.pinned) - Number(a.chat.room.pinned) || b.at - a.at)
  const { rows, hidden } = limitSidebarRows(matches, all, (r) => r.chat.room.pinned)
  const hasBots = Object.values(byId).some((bot) => !bot.specialistOf && !bot.paused)
  const canHost = !memberBotId || (member && !member.specialistOf && !member.paused && !memberAway)
  const add = canHost && (
    <Button size="sm" onClick={() => setEditing('new')}>
      <Glyph icon={Add01Icon} size={14} />
      {t(hasBots ? 'rooms.new' : 'rooms.createChair')}
    </Button>
  )
  return (
    <div className="k-scroll">
      <div aria-hidden className="k-drag app-region-drag" />
      <section className="ui-as-page k-rpage">
        <header className="k-rpage__head">
          <h1 className="ui-as-page-title min-w-0 truncate" title={member?.name}>
            {member ? t('rooms.memberScope', { name: member.name }) : t('rooms.title')}
          </h1>
          {rooms.length > 0 && add}
        </header>
        {memberBotId && loaded && (
          <div className="mt-2 flex min-w-0 items-center justify-between gap-2 text-small text-secondary">
            {member ? (
              <span className="flex min-w-0 items-center gap-2">
                <span className="truncate" title={memberLabel}>
                  @{member.handle}
                  {memberLabel && ' · ' + memberLabel}
                </span>
                {(memberAway || member.paused) && (
                  <span className="shrink-0">
                    {t(memberAway ? 'rooms.offline' : 'rooms.paused')}
                  </span>
                )}
              </span>
            ) : (
              <span>{t('rooms.missingBot')}</span>
            )}
            <Button variant="quiet" size="sm" onClick={() => openRoomsForHost(preferredHostId)}>
              {t('rooms.all')}
            </Button>
          </div>
        )}
        {error && (
          <p role="alert" className="text-small text-destructive">
            {error}
          </p>
        )}
        {!loaded && !error ? (
          <Skeleton className="h-16 w-full rounded-lg" />
        ) : memberBotId && !member ? null : rooms.length === 0 ? (
          <Empty>
            <EmptyHeader>
              <EmptyMedia variant="icon">
                <Glyph icon={UserGroupIcon} size={20} />
              </EmptyMedia>
              <EmptyTitle>{t(memberBotId ? 'rooms.noneForBot' : 'rooms.empty')}</EmptyTitle>
              {add && (
                <EmptyDescription>{t(hasBots ? 'rooms.hint' : 'rooms.noBots')}</EmptyDescription>
              )}
            </EmptyHeader>
            {add}
          </Empty>
        ) : (
          <>
            <div className="my-3 flex min-w-0 items-center gap-2">
              <Input
                className="min-w-0 flex-1"
                type="search"
                aria-label={t('rooms.search')}
                placeholder={t('rooms.search')}
                value={query}
                onChange={(e) => {
                  setQuery(e.target.value)
                  setAll(false)
                }}
              />
              <Button
                variant="quiet"
                size="sm"
                aria-pressed={archive}
                onClick={() => {
                  setArchive(!archive)
                  setAll(false)
                }}
              >
                {t('rooms.archived')}
              </Button>
            </div>
            {rows.length ? (
              <div
                role="list"
                aria-label={t(archive ? 'rooms.archived' : 'rooms.active')}
                className="ui-sg-card divide-y divide-(--border-subtle)"
              >
                {rows.map((r) => (
                  <RoomRow key={r.bot.id + r.chat.id} {...r} edit={() => setEditing(r)} />
                ))}
              </div>
            ) : (
              <Empty>
                <EmptyHeader>
                  <EmptyDescription>
                    {t(
                      needle
                        ? 'rooms.none'
                        : archive
                          ? 'rooms.archivedEmpty'
                          : 'rooms.onlyArchived',
                    )}
                  </EmptyDescription>
                </EmptyHeader>
              </Empty>
            )}
            {(hidden > 0 || all) && (
              <Button size="sm" variant="ghost" className="mt-2" onClick={() => setAll(!all)}>
                {all ? ts('list.showLess') : ts('list.showMore', { count: hidden })}
              </Button>
            )}
          </>
        )}
        {editing && (
          <RoomEditor
            preferredHostId={preferredHostId}
            preferredChairId={member?.id}
            target={editing === 'new' ? undefined : editing}
            close={() => setEditing(null)}
          />
        )}
      </section>
    </div>
  )
}
