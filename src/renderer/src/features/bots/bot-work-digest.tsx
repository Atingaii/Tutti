import { useMemo, useState } from 'react'
import { ArrowRight01Icon, ArrowUp01Icon, Task01Icon } from '@hugeicons/core-free-icons'
import { useTranslation } from 'react-i18next'
import { useShallow } from 'zustand/react/shallow'
import { botDeliveryWaits } from '@shared/bot-delivery'
import { aggregateBotNeedsYou } from '@shared/bot-needs-you'
import {
  botChats,
  botTaskIdOf,
  groupBotAttempts,
  type BotRequest,
  type BotView,
} from '@shared/bots'
import { emitAppEvent } from '@renderer/app/events'
import { Button } from '@renderer/components/ui/button'
import {
  Popover,
  PopoverContent,
  PopoverTitle,
  PopoverTrigger,
} from '@renderer/components/ui/popover'
import { addDraftQuote, quoteToken } from '@renderer/features/session/composer/draft-quotes'
import { flushDraft, readDraft, writeDraft } from '@renderer/features/session/composer/drafts'
import { Glyph } from '@renderer/features/shell/glyph'
import { errorMessage, host } from '@renderer/lib/host'
import { useNow } from '@renderer/lib/use-now'
import { openBotColumn, openBotTask, setBotRecord } from '@renderer/stores/bot-panel'
import { requestsOfBot, useBotsStore } from '@renderer/stores/bots'
import { revealMessage } from '@renderer/stores/reveal'
import { openBot } from '@renderer/stores/view'
import { WorkRow } from '@renderer/features/session/entries/collaboration'
import { openBotChat } from './open-bot-chat'
import { useSessionsStore } from '@renderer/stores/sessions'
import { BotResultMaterials, BotResultMetadata } from './bot-result-metadata'
import { TaskReviewProgress } from './bot-task-rows'
import {
  botDoneWeekStart,
  botTaskLists,
  isInterruptedWaitingRequest,
  isOwnerTask,
} from './bot-tasks'
import { revealBotRequest } from './reveal-request'

const VISIBLE_PER_GROUP = 4

type DigestSectionName = 'needsYou' | 'results' | 'ongoing'

function useWorkDigest(bot: BotView, sessionId: string) {
  const now = useNow()
  const requests = useBotsStore(
    useShallow((s) =>
      requestsOfBot(s.requestsById, bot.id).filter(
        (request) =>
          request.source.sessionId === sessionId &&
          !request.handoffChain &&
          !request.supersededBy &&
          isOwnerTask(bot, request),
      ),
    ),
  )
  return useMemo(() => {
    const { items } = aggregateBotNeedsYou({ bot, requests, now })
    const { rows } = groupBotAttempts(requests)
    const lists = botTaskLists(rows, now)
    const results = rows
      .filter(
        (request) =>
          request.status === 'delivered' &&
          !request.reviewOf &&
          !request.checkFor &&
          request.archivedAt === null &&
          request.delivery?.choice !== 'discard' &&
          (!botDeliveryWaits(request.delivery) || !!request.delivery?.results?.length) &&
          (request.endedAt ?? request.updatedAt) >= botDoneWeekStart(now),
      )
      .sort((a, b) => (b.endedAt ?? b.updatedAt) - (a.endedAt ?? a.updatedAt))
    return {
      needs: items.flatMap((item) => ('requestId' in item ? [item.request] : [])),
      results,
      ongoing: [...lists.running, ...lists.queued, ...lists.host],
    }
  }, [bot, now, requests])
}

export function BotWorkDigest({
  bot,
  sessionId,
  offline,
}: {
  bot: BotView
  sessionId: string
  offline: boolean
}) {
  const { t } = useTranslation('bots')
  const [open, setOpen] = useState(false)
  const [focusComposer, setFocusComposer] = useState(false)
  const [openingCard, setOpeningCard] = useState(false)
  const [cardError, setCardError] = useState('')
  const { needs, results, ongoing } = useWorkDigest(bot, sessionId)
  const changes = useBotsStore((s) =>
    s.returnChanges?.sessionId === sessionId ? s.returnChanges : undefined,
  )
  const tasks = useBotsStore(
    useShallow(
      (s) =>
        changes?.requestIds.flatMap((id) => {
          const r = s.requestsById[id]
          return r &&
            r.botId === bot.id &&
            !r.supersededBy &&
            r.archivedAt === null &&
            r.source.sessionId === sessionId
            ? [r]
            : []
        }) ?? [],
    ),
  )
  const roles =
    bot.delegation?.roles.filter(
      (role) => role.creation?.sessionId === sessionId && changes?.botIds.includes(role.botId),
    ) ?? []
  const rooms = changes
    ? botChats(bot).filter(
        (c) => c.room && !c.room.archived && !c.archived && changes.roomIds.includes(c.id),
      )
    : []
  const handed =
    bot.handoffs?.filter((h) => h.fromBotId === bot.id && changes?.handoffIds.includes(h.id)) ?? []
  const changed = tasks.length + roles.length + rooms.length + handed.length > 0
  const summary = useSessionsStore(
    useShallow((s) => {
      const current = s.byId[sessionId]
      return {
        interrupted: !!current?.interrupted && current.status !== 'running',
        permissionCount: current?.permissionCount ?? 0,
      }
    }),
  )
  const { interrupted } = summary
  const nativeWaitCount = Math.max(
    0,
    summary.permissionCount -
      needs.filter(
        (request) =>
          request.status === 'waiting_user' &&
          request.escalatedSessionId === sessionId &&
          request.escalatedEntryId,
      ).length,
  )
  const sections: { name: DigestSectionName; requests: BotRequest[]; count: number }[] = [
    {
      name: 'needsYou',
      requests: needs,
      count: needs.length + nativeWaitCount + Number(interrupted),
    },
    { name: 'results', requests: results, count: results.length },
    { name: 'ongoing', requests: ongoing, count: ongoing.length },
  ]
  const visible = sections.filter((section) => section.count > 0)
  if (!changed && visible.length === 0) return null

  const openTask = (request: BotRequest) => {
    setOpen(false)
    openBotTask(bot.id, 'request', request.id)
  }
  const seeMore = (name: DigestSectionName) => {
    setOpen(false)
    if (name === 'results') setBotRecord(bot.id, true)
    else openBotColumn(bot.id, 'tasks')
  }
  const openNativeCard = async () => {
    setOpeningCard(true)
    setCardError('')
    try {
      const { entries } = await host('sessions.requests', { sessionId })
      const entry = entries[0]
      if (!entry) {
        setCardError(t('workDigest.cardUnavailable'))
        return
      }
      revealMessage({ sessionId, entryId: entry.id, pos: null })
      setOpen(false)
    } catch (error) {
      setCardError(errorMessage(error))
    } finally {
      setOpeningCard(false)
    }
  }
  const refer = (request: BotRequest) => {
    const id = botTaskIdOf(request)
    const itemId = request.itemId ?? request.acceptance?.itemId
    const pointer = itemId ? t('workDigest.itemReference', { id: itemId }) : ''
    const result = request.delivery?.results?.[0]
    const version = result
      ? t('results.reference', { revision: result.revision, requestId: request.id })
      : ''
    const text = [t('workDigest.taskReference', { id, title: request.title }), pointer, version]
      .filter(Boolean)
      .join(' · ')
    const existing = readDraft(sessionId)
    const quote = addDraftQuote(sessionId, existing, { text })
    if (!quote) return
    setFocusComposer(true)
    setOpen(false)
    writeDraft(sessionId, `${quoteToken(quote.id)} ${existing}`)
    flushDraft(sessionId)
    emitAppEvent({ kind: 'draft-written', draft: sessionId, focus: true })
  }

  return (
    <Popover
      open={open}
      onOpenChange={(next) => {
        if (next) {
          setFocusComposer(false)
          setCardError('')
        }
        if (!next && changes && useBotsStore.getState().returnChanges === changes)
          useBotsStore.setState({ returnChanges: undefined })
        setOpen(next)
      }}
    >
      <PopoverTrigger
        render={
          <Button
            variant="ghost"
            size="xs"
            data-bot-work-digest=""
            className="h-auto max-w-full flex-wrap justify-start gap-x-2 gap-y-1 self-start px-2 py-1 text-secondary"
          />
        }
      >
        <Glyph icon={Task01Icon} size={14} />
        <span className="sr-only">{t('workDigest.title')}</span>
        {changed && <span className="font-medium text-primary">{t('rooms.sinceAway')}</span>}
        {visible.map(({ name, count }) => (
          <span key={name} className={name === 'needsYou' ? 'font-medium text-warning' : undefined}>
            {t(`workDigest.${name}`)} <b className="font-medium tabular-nums">{count}</b>
          </span>
        ))}
        <Glyph icon={ArrowUp01Icon} size={13} />
      </PopoverTrigger>
      <PopoverContent
        side="top"
        align="start"
        finalFocus={focusComposer ? false : undefined}
        className="max-h-[min(50dvh,var(--available-height))] w-sm max-w-(--available-width) overflow-y-auto overscroll-contain border border-subtle"
      >
        <PopoverTitle className="sr-only">{t('workDigest.title')}</PopoverTitle>
        {offline && <p className="px-2 text-caption text-secondary">{t('workDigest.offline')}</p>}
        {changed && (
          <section className="grid min-w-0 gap-1 border-b border-subtle p-2 text-caption text-secondary">
            <h3 className="font-medium">{t('rooms.updates')}</h3>
            {roles.map((r) => (
              <Button
                key={r.id}
                size="xs"
                variant="ghost"
                className="max-w-full justify-start"
                onClick={() => {
                  setOpen(false)
                  openBot(r.botId)
                }}
              >
                <span className="truncate">
                  {t('rooms.created')} · {r.botName} · {r.responsibility}
                </span>
              </Button>
            ))}
            {rooms.slice(0, VISIBLE_PER_GROUP).map((r) => (
              <Button
                key={r.id}
                size="xs"
                variant="ghost"
                className="max-w-full justify-start"
                onClick={() => {
                  setOpen(false)
                  openBot(bot.id, { roomId: r.id })
                }}
              >
                <span className="truncate">
                  {r.title} · {t('rooms.openRoom')}
                </span>
              </Button>
            ))}
            {handed.slice(0, VISIBLE_PER_GROUP).map((h) => (
              <Button
                key={h.id}
                size="xs"
                variant="ghost"
                className="max-w-full justify-start"
                onClick={() => {
                  setOpen(false)
                  openBotChat(bot.id, h.fromSessionId, h.entryId ?? h.messageId)
                }}
              >
                <span className="truncate">
                  {h.title} ·{' '}
                  {t(
                    h.status === 'completed'
                      ? 'handoff.back'
                      : h.status === 'failed'
                        ? 'rooms.failed'
                        : 'rooms.running',
                  )}
                </span>
              </Button>
            ))}
            {tasks.slice(0, VISIBLE_PER_GROUP).map((r) => (
              <WorkRow key={r.id} request={r} chair={bot} />
            ))}
          </section>
        )}
        {visible.map(({ name, requests, count }) => (
          <section key={name} data-bot-digest-group={name} className="grid min-w-0 gap-1">
            <h3 className="px-2 text-caption font-medium text-secondary">
              {t(`workDigest.${name}`)} <span className="tabular-nums">{count}</span>
            </h3>
            {name === 'needsYou' && (nativeWaitCount > 0 || interrupted) && (
              <div className="grid min-w-0 gap-1 px-2">
                <div className="flex flex-wrap items-center justify-between gap-1">
                  <p className="min-w-0 text-small text-secondary">
                    {nativeWaitCount > 0 &&
                      t('workDigest.inConversation', { count: nativeWaitCount })}
                    {nativeWaitCount > 0 && interrupted && ' · '}
                    {interrupted && t('workDigest.conversationInterrupted')}
                  </p>
                  {nativeWaitCount > 0 && !offline && (
                    <Button
                      size="xs"
                      variant="ghost"
                      disabled={openingCard}
                      onClick={() => void openNativeCard()}
                    >
                      {t('workDigest.openCard')}
                    </Button>
                  )}
                </div>
                {cardError && (
                  <p role="alert" className="text-caption text-danger wrap-anywhere">
                    {cardError}
                  </p>
                )}
              </div>
            )}
            {requests.slice(0, VISIBLE_PER_GROUP).map((request) => {
              const canReveal =
                !offline &&
                request.status === 'waiting_user' &&
                request.escalatedSessionId === sessionId &&
                request.escalatedEntryId
              return (
                <div
                  key={botTaskIdOf(request)}
                  className="flex min-w-0 items-start gap-1 rounded-md px-2 py-1.5 hover:bg-hover"
                >
                  <div className="grid min-w-0 flex-1 gap-0.5">
                    <button
                      type="button"
                      title={request.title}
                      className="focus-ring truncate rounded-sm text-left text-small font-medium text-primary"
                      onClick={() => openTask(request)}
                    >
                      {request.title}
                    </button>
                    {name === 'results' ? (
                      <>
                        <BotResultMetadata request={request} />
                        <BotResultMaterials request={request} compact />
                        {request.acceptance && <TaskReviewProgress request={request} />}
                      </>
                    ) : (
                      <span className="truncate text-caption text-secondary">
                        {isInterruptedWaitingRequest(request)
                          ? t('needsYou.kinds.interrupted')
                          : t(`workDigest.status.${request.status}`)}
                      </span>
                    )}
                  </div>
                  {canReveal ? (
                    <Button
                      size="xs"
                      variant="ghost"
                      onClick={() => {
                        setOpen(false)
                        void revealBotRequest(sessionId, request)
                      }}
                    >
                      {t('workDigest.openCard')}
                    </Button>
                  ) : (
                    !offline &&
                    !bot.paused && (
                      <Button size="xs" variant="ghost" onClick={() => refer(request)}>
                        {t('workDigest.refer')}
                      </Button>
                    )
                  )}
                </div>
              )
            })}
            {requests.length > VISIBLE_PER_GROUP && (
              <Button
                variant="ghost"
                size="xs"
                className="justify-self-start"
                onClick={() => seeMore(name)}
              >
                {t('workDigest.more', { count: requests.length - VISIBLE_PER_GROUP })}
                <Glyph icon={ArrowRight01Icon} size={13} />
              </Button>
            )}
          </section>
        ))}
      </PopoverContent>
    </Popover>
  )
}
