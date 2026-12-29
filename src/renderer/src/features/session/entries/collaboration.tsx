import { useState } from 'react'
import { useTranslation } from 'react-i18next'
import { useShallow } from 'zustand/react/shallow'
import { ArrowDown01Icon, ArrowRight01Icon } from '@hugeicons/core-free-icons'
import { memberKey, type BotAddressee, type BotSessionLink } from '@shared/bot-rooms'
import { botChatOfSession, botChats, type BotRequest, type BotView } from '@shared/bots'
import type { BotHandoffEntry } from '@shared/thread'
import { Button } from '@renderer/components/ui/button'
import { AccountAvatar } from '@renderer/features/account/avatar'
import { identityOf } from '@renderer/features/account/model'
import { useAccountStore } from '@renderer/stores/account'
import { BotAvatar } from '@renderer/features/bots/bot-avatar'
import { clientHost, enterRoom, isRoomChat } from '@renderer/features/bots/room-model'
import { Glyph } from '@renderer/features/shell/glyph'
import { botEngineLabel } from '@renderer/lib/bot-ui-state'
import { botHost } from '@renderer/lib/host'
import { hostPath, onHost } from '@renderer/lib/host-paths'
import { openBotTask } from '@renderer/stores/bot-panel'
import { useBotsStore } from '@renderer/stores/bots'
import { useResolvedHostLabel } from '@renderer/stores/hosts'
import { useSessionsStore } from '@renderer/stores/sessions'
import { useThreadsStore } from '@renderer/stores/threads'
import { openBot, openSession } from '@renderer/stores/view'
import { pickRecipient } from '../composer/bot-address'
import { Markdown } from '../markdown'
import { useEntry } from '../use-thread'

const idOf = (hostId: string | null, id: string) => JSON.stringify([hostId, id])
const requestsIndex = new WeakMap<Record<string, BotRequest>, Map<string, BotRequest[]>>()
function workAt(requests: Record<string, BotRequest>, sessionId: string, entryId: string) {
  let map = requestsIndex.get(requests)
  if (!map) {
    map = new Map()
    for (const r of Object.values(requests)) {
      const { kind, messageId, sessionId: caller, hostId } = r.source
      if (
        !caller ||
        !messageId ||
        hostId ||
        r.parentRequestId ||
        (kind !== 'main' && kind !== 'handoff')
      )
        continue
      const key = idOf(caller, messageId)
      const list = map.get(key) ?? []
      list.push(r)
      map.set(key, list)
    }
    requestsIndex.set(requests, map)
  }
  return map.get(idOf(sessionId, entryId))
}

/** Only the association is indexed. Progress still comes from the current thread and work records. */
const handoffIndex = new WeakMap<readonly string[], Map<string, string[]>>()
function useHandoffs(sessionId: string, entryId: string) {
  return useThreadsStore(
    useShallow((s) => {
      const state = s.replicas[sessionId]?.state
      if (!state) return []
      let map = handoffIndex.get(state.order)
      if (!map) {
        map = new Map()
        for (const id of state.order) {
          const row = state.byId[id]
          if (row?.kind !== 'bot_handoff' || !row.messageId) continue
          const list = map.get(row.messageId) ?? []
          list.push(id)
          map.set(row.messageId, list)
        }
        handoffIndex.set(state.order, map)
      }
      return (map.get(entryId) ?? []).flatMap((id) => {
        const row = state.byId[id]
        return row?.kind === 'bot_handoff' ? [row] : []
      })
    }),
  )
}

function useChair(sessionId: string) {
  const id = useSessionsStore((s) => s.byId[sessionId]?.bot?.botId)
  return useBotsStore((s) => (id ? s.byId[id] : undefined))
}

function SentRecipient({ target, home }: { target: BotAddressee; home: string | null }) {
  const id = clientHost(target.hostId, home)
  const label = useResolvedHostLabel(id)
  const bot = useBotsStore((s) => (s.homes[target.botId] === id ? s.byId[target.botId] : undefined))
  return (
    <button
      type="button"
      disabled={!bot}
      title={target.name + ' · ' + label}
      onClick={() => bot && openBot(bot.id)}
      className="focus-ring inline-flex min-w-0 max-w-full items-center gap-1 rounded-md bg-surface px-1.5 py-0.5 text-small font-medium text-primary hover:underline disabled:text-tertiary"
    >
      {bot && <BotAvatar name={bot.name} avatar={bot.avatar} botId={bot.id} size={16} />}
      <span className="truncate">@{target.name}</span>
    </button>
  )
}

export function SentRecipients({
  sessionId,
  targets,
}: {
  sessionId: string
  targets: BotAddressee[]
}) {
  const chair = useChair(sessionId)
  const home = chair ? botHost(chair.id) : null
  return (
    <span className="mb-1 inline-flex max-w-full flex-wrap gap-1">
      {targets.map((t) => (
        <SentRecipient key={memberKey(t)} target={t} home={home} />
      ))}
    </span>
  )
}

function RoomOwner() {
  const { t } = useTranslation('bots')
  const identity = identityOf(useAccountStore((s) => s.status))
  return (
    <span className="mb-1 inline-flex items-center gap-1.5 text-hint text-secondary">
      {t('rooms.you')}
      <AccountAvatar identity={identity} size={24} />
    </span>
  )
}

export function RoomSender({ sessionId, user }: { sessionId: string; user?: boolean }) {
  const id = useSessionsStore((s) => s.byId[sessionId]?.bot?.botId)
  const chair = useBotsStore((s) => {
    const bot = id ? s.byId[id] : undefined
    return bot && botChatOfSession(bot, sessionId)?.room ? bot : undefined
  })
  if (!chair) return null
  if (user) return <RoomOwner />
  return (
    <button
      type="button"
      className="focus-ring mb-1 inline-flex items-center gap-1.5 rounded-md text-small font-medium text-secondary hover:text-primary"
      onClick={() => openBot(chair.id)}
    >
      <BotAvatar name={chair.name} avatar={chair.avatar} botId={chair.id} size={20} />
      {chair.name}
    </button>
  )
}

export function BotAddressReply({
  sessionId,
  entry,
}: {
  sessionId: string
  entry: BotHandoffEntry
}) {
  const { t } = useTranslation('bots')
  const chair = useChair(sessionId)
  const chat = chair ? botChatOfSession(chair, sessionId) : null
  const member = { hostId: entry.address?.targetHostId ?? null, botId: entry.botId }
  const home = clientHost(member.hostId, chair ? botHost(chair.id) : null)
  const name = useResolvedHostLabel(home)
  const target = useBotsStore((s) =>
    s.homes[entry.botId] === home ? s.byId[entry.botId] : undefined,
  )
  const work = entry.dispatches?.[0]
  const previous = useBotsStore((s) => {
    const id = entry.address?.previousRequestId
    const r = id && s.requestsById[id]
    return r && r.botId === entry.botId && s.homes[r.botId] === home ? r : undefined
  })
  const allowed =
    !chat?.room ||
    (!chat.room.archived &&
      chat.room.members.some((m) => m.botId === entry.botId && m.hostId === member.hostId))
  const status =
    entry.status === 'failed'
      ? t('rooms.failed')
      : entry.status === 'completed'
        ? t('rooms.done')
        : work
          ? t(`requestStatus.${work.status}`)
          : t('rooms.unconfirmed')
  return (
    <div data-entry-id={entry.id} className="flex min-w-0 flex-col items-start gap-1.5 text-ui">
      <div className="flex min-w-0 flex-wrap items-center gap-2 text-small text-secondary">
        <button
          type="button"
          disabled={!target}
          className="focus-ring inline-flex items-center gap-1.5 rounded-md font-medium text-primary hover:underline"
          onClick={() => openBot(entry.botId)}
        >
          {target && (
            <BotAvatar botId={target.id} name={target.name} avatar={target.avatar} size={20} />
          )}
          {entry.botName}
        </button>
        <span>
          {name} · {status}
        </span>
        {work?.sessionId && (
          <Button
            type="button"
            variant="ghost"
            size="xs"
            onClick={() => openSession(work.sessionId!, onHost(home, hostPath(work.projectPath)))}
          >
            {t('rooms.viewWork')}
          </Button>
        )}
        {previous?.sessionId && (
          <Button
            type="button"
            variant="ghost"
            size="xs"
            onClick={() =>
              openSession(previous.sessionId!, onHost(home, hostPath(previous.projectPath)))
            }
          >
            {t('rooms.previousWork')}
          </Button>
        )}
        {chair && chat && target && (
          <Button
            type="button"
            variant="ghost"
            size="xs"
            disabled={!allowed || target.paused}
            onClick={() => pickRecipient(chair, chat, member, work?.requestId)}
          >
            {t(allowed ? 'rooms.reply' : 'rooms.removed')}
          </Button>
        )}
      </div>
      {entry.summary && (
        <div
          className="ks-answer min-w-0 max-w-full select-text"
          data-selectable=""
          data-search-body=""
        >
          <Markdown markdown={entry.summary} streaming={false} />
        </div>
      )}
    </div>
  )
}

export function WorkRow({
  request: r,
  chair,
  mode,
}: {
  request: BotRequest
  chair: BotView
  mode?: 'new' | 'reused'
}) {
  const { t } = useTranslation('bots')
  const worker = useBotsStore((s) => s.byId[r.botId])
  const showWorker = worker && worker.id !== chair.id
  const hostName = useResolvedHostLabel(r.targetHostId, r.targetHostName)
  const status =
    r.gate && r.gate.phase !== 'started'
      ? t(`review.gates.${r.gate.phase}`)
      : r.status === 'delivered'
        ? t('rooms.done')
        : t(`requestStatus.${r.status}`)
  const review = r.acceptance ? t(`review.states.${r.acceptance.state}`) : null
  return (
    <div className="flex min-w-0 flex-col items-start gap-1 py-1">
      <span className="flex min-w-0 max-w-full flex-wrap items-center gap-1.5">
        {showWorker && (
          <button
            type="button"
            className="focus-ring inline-flex max-w-full items-center gap-1 rounded-md hover:underline"
            onClick={() => openBot(worker.id)}
          >
            <BotAvatar botId={worker.id} name={worker.name} avatar={worker.avatar} size={16} />
            <span className="truncate">{worker.name}</span>
          </button>
        )}
        <button
          type="button"
          className="focus-ring max-w-full truncate rounded-md text-start font-medium text-primary hover:underline"
          onClick={() => {
            if (chair.id !== r.botId) openBot(r.botId)
            openBotTask(r.botId, 'request', r.id)
          }}
        >
          {showWorker && worker.name === r.title ? t('rooms.task') : r.title}
        </button>
        <span>
          {status}
          {review && ' · ' + review}
        </span>
      </span>
      <span className="flex max-w-full flex-wrap items-center gap-x-2">
        <span className="truncate text-hint text-tertiary">
          {mode && r.sessionId ? t(mode === 'new' ? 'rooms.newWork' : 'rooms.resume') + ' · ' : ''}
          {r.workspace ? t('rooms.workspace') : r.projectName} · {hostName} ·{' '}
          {botEngineLabel(r, r.targetHostId)}
        </span>
        {r.sessionId && (
          <Button
            size="xs"
            variant="ghost"
            onClick={() =>
              openSession(r.sessionId!, onHost(r.targetHostId, hostPath(r.projectPath)))
            }
          >
            {t('rooms.viewWork')}
          </Button>
        )}
      </span>
      {(r.error || r.acceptance?.conflict || r.summary?.trim()) && (
        <span className="line-clamp-2 max-w-full whitespace-pre-wrap wrap-anywhere">
          {(r.error || r.acceptance?.conflict || r.summary)?.trim()}
        </span>
      )}
    </div>
  )
}

function Continued({ link, home }: { link: BotSessionLink; home: string | null }) {
  const { t } = useTranslation('bots')
  const hostId = clientHost(link.hostId, home)
  const label = useResolvedHostLabel(hostId)
  const session = useSessionsStore((s) => s.byId[link.sessionId])
  return (
    <Button
      variant="ghost"
      size="xs"
      className="max-w-full"
      disabled={!session}
      onClick={() => {
        if (session) openSession(session.id, onHost(hostId, hostPath(session.projectPath)))
      }}
    >
      <span className="truncate">
        {t('rooms.resume')} · {session?.title || link.sessionId} · {label} {session?.agentId}
      </span>
    </Button>
  )
}

export function Collaboration({ sessionId, entryId }: { sessionId: string; entryId: string }) {
  const { t } = useTranslation('bots')
  const chair = useChair(sessionId)
  const [open, setOpen] = useState(false)
  const entry = useEntry(sessionId, entryId, 'user')
  const requests = useBotsStore(useShallow((s) => workAt(s.requestsById, sessionId, entryId) ?? []))
  const handoffs = useHandoffs(sessionId, entryId)
  const receipts = useBotsStore(
    useShallow((s) =>
      handoffs.flatMap((h) =>
        (h.dispatches ?? []).flatMap((d) => {
          const request = s.requestsById[d.requestId]
          if (
            !request ||
            request.botId !== h.botId ||
            !chair ||
            s.homes[request.botId] !==
              clientHost(h.address?.targetHostId ?? null, s.homes[chair.id] ?? null)
          )
            return []
          return [request]
        }),
      ),
    ),
  )
  if (!chair || !entry || entry.from || entry.channel || entry.kettu || entry.approval) return null
  const home = botHost(chair.id)
  const matches = (o: { sessionId: string; messageId: string }) =>
    o.sessionId === sessionId && o.messageId === entryId
  const rooms = botChats(chair)
    .filter(isRoomChat)
    .filter((c) => c.room.origins?.some(matches))
  const created = (chair.delegation?.roles ?? []).filter(
    (role) => role.creation && matches(role.creation),
  )
  const workers = new Set(created.map((r) => idOf(home, r.creation!.botId)))
  const started = new Set<string>()
  const reused = new Set(
    (entry.continued ?? []).map((s) => idOf(clientHost(s.hostId, home), s.sessionId)),
  )
  const waiting = new Set<string>()
  const groups = new Map<string, BotRequest[]>()
  const linked = new Map([...requests, ...receipts].map((r) => [r.id, r]))
  const reusedIds = new Set(
    handoffs.flatMap((h) =>
      h.address?.reused ? (h.dispatches ?? []).map((d) => d.requestId) : [],
    ),
  )
  for (const r of linked.values()) {
    if (r.botId !== chair.id) workers.add(idOf(botHost(r.botId), r.botId))
    if (r.sessionId) (reusedIds.has(r.id) ? reused : started).add(idOf(r.targetHostId, r.sessionId))
    if (r.status === 'waiting_user') waiting.add(idOf(r.targetHostId, r.id))
    const key =
      r.source.chairItemId ??
      r.itemId ??
      r.acceptance?.itemId ??
      created.find((role) => role.creation?.botId === r.botId)?.creation?.itemId ??
      ''
    groups.set(key, [...(groups.get(key) ?? []), r])
  }
  for (const h of handoffs) {
    const target = clientHost(h.address?.targetHostId ?? null, home)
    if (h.botId !== chair.id || target !== home) workers.add(idOf(target, h.botId))
    for (const r of h.dispatches ?? []) {
      if (linked.has(r.requestId)) continue
      const hostId = clientHost(r.targetHostId, home)
      if (r.sessionId) (h.address?.reused ? reused : started).add(idOf(hostId, r.sessionId))
      if (r.status === 'waiting_user') waiting.add(idOf(hostId, r.requestId))
    }
  }
  for (const key of started) reused.delete(key)
  if (!requests.length && !workers.size && !rooms.length && !reused.size) return null
  const label = [
    workers.size && t('rooms.botsCount', { count: workers.size }),
    created.length && t('rooms.createdCount', { count: created.length }),
    started.size && t('rooms.sessionsCount', { count: started.size }),
    reused.size && t('rooms.reusedCount', { count: reused.size }),
    rooms.length && t('rooms.roomsCount', { count: rooms.length }),
    waiting.size && t('rooms.waitingCount', { count: waiting.size }),
  ]
    .filter(Boolean)
    .join(' · ')
  return (
    <div className="mt-1 flex min-w-0 flex-col text-small text-secondary">
      <button
        type="button"
        aria-expanded={open}
        onClick={() => setOpen(!open)}
        className="focus-ring flex min-w-0 items-center gap-1 self-start rounded-md py-1 text-start hover:text-primary"
      >
        <Glyph icon={open ? ArrowDown01Icon : ArrowRight01Icon} size={14} />
        {label || t('rooms.assignment')}
      </button>
      {open && (
        <div className="ms-1.5 flex min-w-0 flex-col gap-2 border-s border-(--border-subtle) ps-3">
          <span className="text-hint text-tertiary">
            {chair.name} · {t('rooms.assignment')}
          </span>
          {rooms.map((chat) => (
            <Button
              variant="outline"
              size="xs"
              className="max-w-full self-start"
              key={chat.id}
              onClick={() => enterRoom(chair.id, chat.id)}
            >
              <span className="truncate">
                {chat.title} · {t('rooms.openRoom')}
              </span>
            </Button>
          ))}
          {created.map((r) => (
            <div className="flex flex-col gap-1" key={r.id}>
              <button
                className="focus-ring max-w-full self-start rounded-md text-start font-medium wrap-anywhere hover:underline"
                onClick={() => openBot(r.creation!.botId)}
              >
                {t('rooms.created')} · {r.botName}
                {r.category !== r.botName && ' · ' + r.category}
              </button>
              <span className="wrap-anywhere">
                {r.responsibility !== r.botName &&
                  r.responsibility !== r.category &&
                  r.responsibility + ' · '}
                {t('rooms.readOnly')}
              </span>
              <span>
                {t('rooms.firstTask')} ·{' '}
                {t(
                  r.creation?.status === 'completed'
                    ? 'rooms.done'
                    : r.creation?.status === 'failed'
                      ? 'rooms.failed'
                      : r.creation?.status === 'running'
                        ? 'rooms.running'
                        : 'rooms.unconfirmed',
                )}
              </span>
            </div>
          ))}
          {[...groups].map(([id, items]) => (
            <section key={id} className="min-w-0">
              {id && (
                <strong className="text-hint">
                  {rooms.find((c) => c.room.itemId === id)?.title ?? items[0]?.projectName ?? id}
                </strong>
              )}
              {items.map((r) => (
                <WorkRow
                  key={r.id}
                  chair={chair}
                  request={r}
                  mode={reusedIds.has(r.id) ? 'reused' : 'new'}
                />
              ))}
            </section>
          ))}
          {handoffs
            .filter((h) => !h.dispatches?.some((d) => linked.has(d.requestId)))
            .map((h) => (
              <button
                className="focus-ring truncate rounded-md text-start hover:underline"
                type="button"
                key={h.id}
                onClick={() => {
                  const work = h.dispatches?.[0]
                  if (work?.sessionId)
                    openSession(
                      work.sessionId,
                      onHost(clientHost(work.targetHostId, home), hostPath(work.projectPath)),
                    )
                  else openBot(h.botId)
                }}
              >
                {h.botName} · {h.title && h.title !== h.botName && h.title + ' · '}
                {t(
                  h.status === 'failed'
                    ? 'rooms.failed'
                    : h.status === 'completed'
                      ? 'rooms.done'
                      : 'rooms.received',
                )}
              </button>
            ))}
          {entry.continued?.map((link) => (
            <Continued key={idOf(link.hostId, link.sessionId)} link={link} home={home} />
          ))}
        </div>
      )}
    </div>
  )
}
