import { useEffect, useRef, useState } from 'react'
import { PencilEdit01Icon } from '@hugeicons/core-free-icons'
import { useTranslation } from 'react-i18next'
import { useShallow } from 'zustand/react/shallow'
import {
  BOT_BRIEF_SECTIONS,
  type BotBriefSection,
  type BotItem,
  type BotItemAction,
  type BotItemDecision,
  type BotItemResult,
  type BotItemSuggestion,
} from '@shared/bot-items'
import { botChatOfSession, botChats, type BotRequest, type BotView } from '@shared/bots'
import { Button } from '@renderer/components/ui/button'
import { Empty, EmptyDescription } from '@renderer/components/ui/empty'
import { Input } from '@renderer/components/ui/input'
import { Skeleton } from '@renderer/components/ui/skeleton'
import { Spinner } from '@renderer/components/ui/spinner'
import { Textarea } from '@renderer/components/ui/textarea'
import { Glyph } from '@renderer/features/shell/glyph'
import { fullTime, monthDayTime } from '@renderer/lib/format'
import { errorCode, errorMessage, hostAt } from '@renderer/lib/host'
import { openBotTask, setBotPanelOverlay, setBotRecord } from '@renderer/stores/bot-panel'
import { requestsOfBot, useBotsStore } from '@renderer/stores/bots'
import { BotResultMaterials, BotResultMetadata } from './bot-result-metadata'
import { isOwnerTask } from './bot-tasks'
import { LevelMenu } from './grant-rows'
import { openBotChat } from './open-bot-chat'

type Run = (action: BotItemAction) => Promise<boolean>
type Read = Extract<BotItemAction, { kind: 'list' | 'search' }>
type Change<T = Extract<BotItemAction, { revision: number }>> = T extends unknown
  ? Omit<T, 'itemId' | 'revision'>
  : never
type Save = (change: Change) => Promise<boolean>

export default function BotItems({
  bot,
  home,
  initialId,
}: {
  bot: BotView
  home: string | null
  initialId?: string
}) {
  const { t } = useTranslation('bots')
  const [result, setResult] = useState<BotItemResult | null>(null)
  const [busy, setBusy] = useState(true)
  const [error, setError] = useState('')
  const [page, setPage] = useState<Read>({ kind: 'list' })
  const [query, setQuery] = useState('')
  const [since, setSince] = useState('')
  const [sessionId, setSessionId] = useState('')
  const [title, setTitle] = useState('')
  const [creating, setCreating] = useState(false)
  const enabled = !!bot.coordination?.enabled
  const botId = bot.id
  const item = result?.item
  const chats = botChats(bot).flatMap((chat) =>
    chat.kind !== 'channel' && chat.sessionId ? [chat.sessionId] : [],
  )
  const requests = useBotsStore(
    useShallow((s) =>
      requestsOfBot(s.requestsById, botId).filter((r) => !r.handoffChain && isOwnerTask(bot, r)),
    ),
  )
  const byId = new Map(requests.map((r) => [r.id, r]))
  const visible = (entry: BotItem) => entry.requestIds.every((id) => byId.has(id))

  useEffect(() => {
    let active = true
    const action: BotItemAction = initialId
      ? { kind: 'detail', itemId: initialId }
      : { kind: 'list' }
    void hostAt(home, 'bots.items', { botId, action })
      .then((response) => {
        if (active) setResult(response)
      })
      .catch((cause: unknown) => {
        if (active) setError(errorMessage(cause))
      })
      .finally(() => {
        if (active) setBusy(false)
      })
    return () => {
      active = false
    }
  }, [botId, home, initialId])

  const run: Run = async (action) => {
    if (busy) return false
    setBusy(true)
    setError('')
    try {
      const response = await hostAt(home, 'bots.items', { botId, action })
      if (action.kind === 'list' || action.kind === 'search') setPage(action)
      if (action.kind === 'create') {
        setCreating(false)
        setTitle('')
      }
      setResult(response)
      return true
    } catch (cause) {
      if (
        errorCode(cause) === 'forbidden' ||
        action.kind === 'detail' ||
        action.kind === 'return'
      ) {
        setResult(null)
      }
      setError(errorMessage(cause))
      return false
    } finally {
      setBusy(false)
    }
  }

  const search = (archived = page.archived) => {
    const term = query.trim()
    void run(
      term
        ? {
            kind: 'search',
            query: term,
            archived,
            ...(sessionId && { sessionId }),
            ...(since && { since: new Date(`${since}T00:00`).getTime() }),
          }
        : { kind: 'list', archived },
    )
  }

  const reloadId = item?.id ?? initialId
  const unavailable = result?.unavailable || (item && !visible(item))
  const list = result?.items.filter(visible) ?? []
  return (
    <div
      className="mt-1 grid min-w-0 gap-3 rounded-xl border border-subtle bg-card p-3 text-control wrap-anywhere"
      aria-busy={busy}
    >
      {!enabled && <p className="text-secondary">{t('items.disabled')}</p>}
      {busy && (result ? <Spinner /> : <Skeleton className="h-16" />)}
      {(error || unavailable) && (
        <div role="alert" className="flex flex-wrap items-center justify-between gap-2 text-danger">
          {error || t('review.unavailable')}
          <Button
            size="xs"
            variant="outline"
            disabled={busy}
            onClick={() => void run(reloadId ? { kind: 'detail', itemId: reloadId } : page)}
          >
            {t('items.reload')}
          </Button>
        </div>
      )}
      {result && !unavailable && (
        <div className="grid min-w-0 gap-3" inert={busy}>
          {item ? (
            <>
              <div className="flex flex-wrap items-center gap-2">
                {!initialId && (
                  <Button size="xs" variant="ghost" onClick={() => void run(page)}>
                    {t('items.back')}
                  </Button>
                )}
                <ItemHeading
                  key={`${item.id}:${item.revision}`}
                  item={item}
                  rename={enabled && !item.archived ? run : undefined}
                />
                <span className="text-small text-secondary">
                  {t('review.revision', { revision: item.revision })}
                </span>
                <Button
                  size="xs"
                  variant="ghost"
                  onClick={() => void run({ kind: 'detail', itemId: item.id })}
                >
                  {t('items.reload')}
                </Button>
                {enabled && (
                  <Button
                    size="xs"
                    variant="outline"
                    onClick={() =>
                      void run({
                        kind: item.archived ? 'restore' : 'archive',
                        itemId: item.id,
                        revision: item.revision,
                      })
                    }
                  >
                    {item.archived ? t('items.restore') : t('items.archive')}
                  </Button>
                )}
              </div>
              {result.brief && (
                <p className="rounded-md bg-subtle p-2 whitespace-pre-wrap">{result.brief}</p>
              )}
              {!!result.affectedRequestIds?.length && (
                <p role="status">
                  {t('items.affected', { total: result.affectedRequestIds.length })}
                </p>
              )}
              <ItemDetails
                key={item.id}
                bot={bot}
                home={home}
                item={item}
                byId={byId}
                save={
                  enabled && !item.archived
                    ? (change) => run({ ...change, itemId: item.id, revision: item.revision })
                    : undefined
                }
              />
            </>
          ) : (
            <>
              <form
                className="flex flex-wrap items-center gap-2"
                onSubmit={(event) => {
                  event.preventDefault()
                  search()
                }}
              >
                <Input
                  className="w-auto min-w-32 flex-auto"
                  type="search"
                  aria-label={t('items.search')}
                  placeholder={t('items.search')}
                  value={query}
                  maxLength={500}
                  onChange={(event) => {
                    setQuery(event.target.value)
                    if (!event.target.value.trim()) {
                      setSince('')
                      setSessionId('')
                    }
                  }}
                />
                <Button type="submit" size="sm" variant="outline">
                  {t('items.find')}
                </Button>
                <Button
                  size="sm"
                  variant="quiet"
                  aria-pressed={!!page.archived}
                  onClick={() => search(!page.archived)}
                >
                  {t('items.archived')}
                </Button>
                {enabled && chats.length > 0 && !page.archived && (
                  <Button
                    size="sm"
                    variant="secondary"
                    aria-expanded={creating}
                    onClick={() => setCreating(!creating)}
                  >
                    {t('items.new')}
                  </Button>
                )}
                {query.trim() && (
                  <details className="w-full text-small text-secondary">
                    <summary className="cursor-pointer focus-ring">{t('items.filters')}</summary>
                    <div className="mt-1 flex min-w-0 flex-wrap items-center gap-2">
                      <LevelMenu
                        label={t('items.chat')}
                        levels={['', ...chats]}
                        value={sessionId}
                        words={(id) => {
                          const chat = botChatOfSession(bot, id)
                          return chat
                            ? chat.title ||
                                t(chat.kind === 'main' ? 'chats.main' : 'chats.untitled')
                            : t('items.allChats')
                        }}
                        onChange={setSessionId}
                      />
                      <label className="flex flex-wrap items-center gap-1">
                        {t('items.since')}
                        <Input
                          type="date"
                          className="w-auto max-w-full"
                          value={since}
                          onChange={(event) => setSince(event.target.value)}
                        />
                      </label>
                    </div>
                  </details>
                )}
              </form>
              {creating && enabled && !page.archived && (
                <form
                  className="flex flex-wrap items-center gap-2"
                  onSubmit={(event) => {
                    event.preventDefault()
                    if (title.trim()) void run({ kind: 'create', title: title.trim() })
                  }}
                >
                  <Input
                    className="min-w-32 flex-1"
                    value={title}
                    aria-label={t('items.name')}
                    placeholder={t('items.name')}
                    maxLength={200}
                    onChange={(event) => setTitle(event.target.value)}
                  />
                  <Button type="submit" size="sm" disabled={!title.trim()}>
                    {t('items.create')}
                  </Button>
                </form>
              )}
              {result.semantic === 'unavailable' && (
                <p className="text-small text-secondary">{t('items.exact')}</p>
              )}
              {result.ambiguous && <p>{t('items.ambiguous')}</p>}
              {list.length === 0 ? (
                <Empty className="p-3">
                  <EmptyDescription>
                    {chats.length ? t('items.empty') : t('items.startChat')}
                  </EmptyDescription>
                </Empty>
              ) : (
                <ul className="grid gap-1">
                  {list.map((entry) => (
                    <li key={entry.id} className="min-w-0">
                      <button
                        type="button"
                        className="flex w-full flex-wrap items-center gap-2 rounded-md p-2 text-left focus-ring hover:bg-accent"
                        onClick={() =>
                          void run({
                            kind:
                              enabled && bot.coordination?.briefs && !entry.archived
                                ? 'return'
                                : 'detail',
                            itemId: entry.id,
                          })
                        }
                      >
                        <span className="min-w-0 flex-auto truncate font-medium">
                          {entry.title}
                        </span>
                        <span className="text-small text-secondary">
                          {t('items.tasks', { total: entry.requestIds.length })} ·{' '}
                          {monthDayTime(entry.updatedAt)}
                        </span>
                      </button>
                    </li>
                  ))}
                </ul>
              )}
              <div className="flex flex-wrap gap-2">
                {!!page.offset && (
                  <Button
                    size="xs"
                    variant="outline"
                    onClick={() => void run({ ...page, offset: 0 })}
                  >
                    {t('items.first')}
                  </Button>
                )}
                {result.nextOffset !== undefined && (
                  <Button
                    size="xs"
                    variant="outline"
                    onClick={() => void run({ ...page, offset: result.nextOffset })}
                  >
                    {t('items.more')}
                  </Button>
                )}
              </div>
            </>
          )}
        </div>
      )}
    </div>
  )
}

function ItemHeading({ item, rename }: { item: BotItem; rename?: Run }) {
  const { t } = useTranslation('bots')
  const [title, setTitle] = useState<string | null>(null)
  if (rename && title !== null) {
    const next = title.trim()
    return (
      <form
        className="flex min-w-0 basis-full flex-wrap items-center gap-1"
        onSubmit={async (event) => {
          event.preventDefault()
          if (!next || next === item.title) return
          if (
            await rename({ kind: 'rename', itemId: item.id, revision: item.revision, title: next })
          )
            setTitle(null)
        }}
      >
        <Input
          aria-label={t('items.name')}
          value={title}
          maxLength={200}
          autoFocus
          onChange={(event) => setTitle(event.target.value)}
        />
        <Button type="submit" size="xs" disabled={!next || next === item.title}>
          {t('items.save')}
        </Button>
        <Button type="button" size="xs" variant="ghost" onClick={() => setTitle(null)}>
          {t('work.cancel')}
        </Button>
      </form>
    )
  }
  return (
    <div className="flex min-w-0 flex-auto items-center gap-1">
      <h3 className="min-w-0 font-medium">{item.title}</h3>
      {rename && (
        <Button
          type="button"
          size="icon-xs"
          variant="ghost"
          aria-label={t('workDigest.renameItem')}
          onClick={() => setTitle(item.title)}
        >
          <Glyph icon={PencilEdit01Icon} size={13} />
        </Button>
      )}
    </div>
  )
}

function ItemDetails({
  bot,
  home,
  item,
  byId,
  save,
}: {
  bot: BotView
  home: string | null
  item: BotItem
  byId: Map<string, BotRequest>
  save?: Save
}) {
  const { t } = useTranslation('bots')
  const [editing, setEditing] = useState<BotBriefSection | null>(null)
  const [text, setText] = useState('')
  const [filter, setFilter] = useState('')
  const [unlinking, setUnlinking] = useState<string | null>(null)
  const [moving, setMoving] = useState<string | null>(null)
  const [decision, setDecision] = useState<BotItemDecision | 'new' | null>(null)
  const [shownDecisions, setShownDecisions] = useState(8)
  const linked = new Set(item.requestIds)
  const sources = new Map(item.sources?.map((ref) => [ref.requestId, ref]))
  const candidates = Array.from(byId.values())
    .filter(
      (request) =>
        !linked.has(request.id) &&
        [request.title, request.projectName, request.targetHostName]
          .join(' ')
          .toLowerCase()
          .includes(filter.toLowerCase().trim()),
    )
    .slice(0, 8)
  return (
    <>
      <dl className="divide-y divide-subtle">
        {BOT_BRIEF_SECTIONS.map((section) => (
          <div key={section} className="grid gap-1 py-2">
            <dt className="flex flex-wrap items-center justify-between gap-1 font-medium">
              {t(`items.sections.${section}`)}
              {save && !editing && (
                <Button
                  size="xs"
                  variant="ghost"
                  onClick={() => {
                    setEditing(section)
                    setText(item.manual[section] ?? '')
                  }}
                >
                  {t('items.editNote')}
                </Button>
              )}
            </dt>
            <dd className="grid gap-1 whitespace-pre-wrap select-text">
              {item.automatic[section] && (
                <p className="text-secondary">{item.automatic[section]}</p>
              )}
              {save && editing === section ? (
                <>
                  <Textarea
                    value={text}
                    maxLength={4000}
                    aria-label={t(`items.sections.${section}`)}
                    onChange={(event) => setText(event.target.value)}
                  />
                  <div className="flex flex-wrap gap-1">
                    <Button
                      size="xs"
                      onClick={async () => {
                        if (await save({ kind: 'edit', section, text: text.trim() }))
                          setEditing(null)
                      }}
                    >
                      {t('items.save')}
                    </Button>
                    <Button size="xs" variant="ghost" onClick={() => setEditing(null)}>
                      {t('work.cancel')}
                    </Button>
                  </div>
                </>
              ) : item.manual[section] ? (
                <p>{t('items.note', { note: item.manual[section] })}</p>
              ) : (
                !item.automatic[section] && (
                  <span className="text-tertiary">{t('items.blank')}</span>
                )
              )}
            </dd>
          </div>
        ))}
      </dl>
      {!!item.delegations?.length && (
        <details>
          <summary className="cursor-pointer font-medium focus-ring">
            {t('items.delegations', { total: item.delegations.length })}
          </summary>
          <div className="mt-2 grid gap-2">
            {item.delegations.map((link) => (
              <div className="grid gap-1 text-small" key={link.handoffId}>
                <span className="wrap-anywhere">
                  {link.title} · {t(`delegation.last.${link.status}`)}
                </span>
                {link.entryId && (
                  <button
                    type="button"
                    className="w-fit text-secondary underline focus-ring"
                    onClick={() => {
                      setBotRecord(bot.id, false)
                      setBotPanelOverlay(bot.id, false)
                      openBotChat(bot.id, link.sessionId, link.entryId)
                    }}
                  >
                    {t('tasks.seeInChat')}
                  </button>
                )}
              </div>
            ))}
          </div>
        </details>
      )}
      <details>
        <summary className="cursor-pointer font-medium focus-ring">
          {t('items.tasks', { total: linked.size })}
        </summary>
        <div className="mt-2 grid gap-2">
          {item.requestIds.map((requestId) => {
            const request = byId.get(requestId)
            const source = sources.get(requestId)
            return (
              <div key={requestId} className="grid min-w-0 gap-1">
                <div className="flex min-w-0 items-center gap-2">
                  <button
                    className="min-w-0 flex-1 text-left underline decoration-border underline-offset-2 focus-ring"
                    type="button"
                    onClick={() => openBotTask(bot.id, 'request', requestId)}
                  >
                    {request?.title}
                  </button>
                </div>
                {request?.status === 'delivered' && (
                  <>
                    <BotResultMetadata request={request} />
                    <BotResultMaterials request={request} compact />
                  </>
                )}
                {save && unlinking !== requestId && moving !== requestId && (
                  <div className="flex flex-wrap items-center gap-1">
                    <Button
                      size="xs"
                      variant="ghost"
                      onClick={() => {
                        setMoving(requestId)
                        setUnlinking(null)
                      }}
                    >
                      {t('workDigest.moveItem')}
                    </Button>
                    <Button
                      size="xs"
                      variant="ghost"
                      onClick={() => {
                        setUnlinking(requestId)
                        setMoving(null)
                      }}
                    >
                      {t('items.unlink')}
                    </Button>
                  </div>
                )}
                {save && moving === requestId && (
                  <MoveItemWork
                    key={`${item.revision}:${requestId}`}
                    botId={bot.id}
                    home={home}
                    sourceId={item.id}
                    requestId={requestId}
                    byId={byId}
                    save={save}
                    onClose={() => setMoving(null)}
                  />
                )}
                {source && (
                  <Original
                    key={source.messageId}
                    bot={bot}
                    home={home}
                    itemId={item.id}
                    sessionId={source.sessionId}
                    messageId={source.messageId}
                  />
                )}
                {save && unlinking === requestId && (
                  <div className="flex flex-wrap items-center gap-2">
                    <p className="text-small">{t('items.unlinkWarning')}</p>
                    <Button
                      size="xs"
                      variant="destructive-outline"
                      onClick={async () => {
                        if (await save({ kind: 'unlink', requestId })) setUnlinking(null)
                      }}
                    >
                      {t('items.unlink')}
                    </Button>
                    <Button size="xs" variant="ghost" onClick={() => setUnlinking(null)}>
                      {t('work.cancel')}
                    </Button>
                  </div>
                )}
              </div>
            )
          })}
          {save && (
            <>
              <Input
                value={filter}
                type="search"
                aria-label={t('items.findTask')}
                placeholder={t('items.findTask')}
                onChange={(event) => setFilter(event.target.value)}
              />
              {candidates.map((request) => (
                <div key={request.id} className="flex min-w-0 items-center gap-2">
                  <div className="grid min-w-0 flex-1">
                    <span className="truncate">{request.title}</span>
                    <span className="text-small text-secondary">
                      {request.projectName} · {request.targetHostName} ·{' '}
                      {monthDayTime(request.createdAt)}
                    </span>
                  </div>
                  <Button
                    size="xs"
                    variant="outline"
                    onClick={() => void save({ kind: 'link', requestId: request.id })}
                  >
                    {t('items.link')}
                  </Button>
                </div>
              ))}
            </>
          )}
        </div>
      </details>
      <div className="flex flex-wrap items-center justify-between gap-2">
        <h4 className="font-medium">{t('items.history')}</h4>
        {save && !decision && (
          <Button size="xs" variant="outline" onClick={() => setDecision('new')}>
            {t('items.addDecision')}
          </Button>
        )}
      </div>
      {save && decision && (
        <DecisionEditor
          key={decision === 'new' ? 'new' : decision.id}
          previous={decision === 'new' ? undefined : decision}
          item={item}
          byId={byId}
          save={save}
          close={() => setDecision(null)}
        />
      )}
      {item.decisions
        .slice(-shownDecisions)
        .reverse()
        .map((entry) => (
          <div key={entry.id} className="grid min-w-0 gap-1 border-t border-subtle pt-2">
            <div className="flex flex-wrap items-center gap-2 text-small text-secondary">
              <b>{t(`items.states.${entry.state}`)}</b>
              <span>
                {fullTime(entry.at)} · {t('review.revision', { revision: entry.revision })}
              </span>
              {entry.expiresAt && (
                <span>{t('items.expires', { at: fullTime(entry.expiresAt) })}</span>
              )}
              {entry.requestId && <span>{byId.get(entry.requestId)?.title}</span>}
              {save && entry.state !== 'revoked' && entry.state !== 'superseded' && (
                <Button size="xs" variant="ghost" onClick={() => setDecision(entry)}>
                  {t('items.correct')}
                </Button>
              )}
            </div>
            <p className="whitespace-pre-wrap select-text">{entry.text}</p>
            {entry.messageId && (
              <Original
                bot={bot}
                home={home}
                itemId={item.id}
                sessionId={entry.sessionId}
                messageId={entry.messageId}
              />
            )}
          </div>
        ))}
      {item.decisions.length > shownDecisions && (
        <Button size="xs" variant="ghost" onClick={() => setShownDecisions(shownDecisions + 8)}>
          {t('items.older')}
        </Button>
      )}
      {item.suggestions.map((suggestion) => (
        <Draft key={suggestion.id} suggestion={suggestion} save={save} />
      ))}
    </>
  )
}

const DECISION_STATES = ['proposal', 'pending', 'confirmed', 'constraint'] as const
type DecisionState = (typeof DECISION_STATES)[number] | 'revoked'

function MoveItemWork({
  botId,
  home,
  sourceId,
  requestId,
  byId,
  save,
  onClose,
}: {
  botId: string
  home: string | null
  sourceId: string
  requestId: string
  byId: Map<string, BotRequest>
  save: Save
  onClose: () => void
}) {
  const { t } = useTranslation('bots')
  const [offset, setOffset] = useState(0)
  const [retry, setRetry] = useState(0)
  const [page, setPage] = useState<{
    offset: number
    retry: number
    result?: BotItemResult
    error?: string
  } | null>(null)
  useEffect(() => {
    let active = true
    void hostAt(home, 'bots.items', { botId, action: { kind: 'list', offset } })
      .then((result) => {
        if (active) setPage({ offset, retry, result })
      })
      .catch((cause: unknown) => {
        if (active) setPage({ offset, retry, error: errorMessage(cause) })
      })
    return () => {
      active = false
    }
  }, [botId, home, offset, retry])
  const current = page?.offset === offset && page.retry === retry ? page : null
  const nextOffset = current?.result?.nextOffset
  const targets = current?.result?.items.filter(
    (target) =>
      target.id !== sourceId && !target.archived && target.requestIds.every((id) => byId.has(id)),
  )
  return (
    <div className="grid min-w-0 gap-1 rounded-md border border-subtle p-2" aria-busy={!current}>
      {!current && <Skeleton className="h-8" />}
      {current?.error && (
        <>
          <p role="alert" className="text-small text-danger">
            {current.error}
          </p>
          <Button size="xs" variant="outline" onClick={() => setRetry((value) => value + 1)}>
            {t('items.reload')}
          </Button>
        </>
      )}
      {targets?.length === 0 && (
        <p className="text-small text-secondary">{t('workDigest.noMoveTarget')}</p>
      )}
      {targets?.map((target) => (
        <Button
          key={target.id}
          size="xs"
          variant="outline"
          className="h-auto min-w-0 justify-start text-left whitespace-normal"
          onClick={async () => {
            const moved = await save({
              kind: 'move',
              requestId,
              targetItemId: target.id,
              targetRevision: target.revision,
            })
            if (moved) onClose()
          }}
        >
          {t('workDigest.moveTo', { title: target.title })}
        </Button>
      ))}
      <div className="flex flex-wrap gap-1">
        {offset > 0 && (
          <Button size="xs" variant="ghost" onClick={() => setOffset(0)}>
            {t('items.first')}
          </Button>
        )}
        {nextOffset !== undefined && (
          <Button size="xs" variant="ghost" onClick={() => setOffset(nextOffset)}>
            {t('items.more')}
          </Button>
        )}
        <Button size="xs" variant="ghost" onClick={onClose}>
          {t('work.cancel')}
        </Button>
      </div>
    </div>
  )
}

function DecisionEditor({
  previous,
  item,
  byId,
  save,
  close,
}: {
  previous?: BotItemDecision
  item: BotItem
  byId: Map<string, BotRequest>
  save: Save
  close: () => void
}) {
  const { t } = useTranslation('bots')
  const [state, setState] = useState<DecisionState>(
    previous && previous.state !== 'superseded' ? previous.state : 'proposal',
  )
  const [text, setText] = useState(previous?.text ?? '')
  const [requestId, setRequestId] = useState(previous?.requestId ?? '')
  const [expires, setExpires] = useState(() => {
    if (!previous?.expiresAt) return ''
    const date = new Date(previous.expiresAt)
    return new Date(date.getTime() - date.getTimezoneOffset() * 60_000).toISOString().slice(0, 16)
  })
  return (
    <div className="grid gap-2 rounded-md bg-subtle p-2">
      <div className="flex min-w-0 flex-wrap items-center gap-2">
        <LevelMenu<DecisionState>
          label={t('items.state')}
          value={state}
          levels={previous ? [...DECISION_STATES, 'revoked'] : DECISION_STATES}
          words={(value) => t(`items.states.${value}`)}
          onChange={setState}
        />
        {previous ? (
          <span className="truncate">{byId.get(requestId)?.title ?? t('items.whole')}</span>
        ) : (
          item.requestIds.length > 0 && (
            <LevelMenu
              label={t('items.scope')}
              value={requestId}
              levels={['', ...item.requestIds]}
              words={(value) => byId.get(value)?.title ?? t('items.whole')}
              onChange={setRequestId}
            />
          )
        )}
      </div>
      <Textarea
        value={text}
        maxLength={2000}
        onChange={(e) => setText(e.target.value)}
        aria-label={t('items.decision')}
        placeholder={t('items.decision')}
      />
      {state !== 'revoked' && (
        <label className="flex min-w-0 flex-wrap items-center gap-2 text-small text-secondary">
          {t('items.expiry')}
          <Input
            type="datetime-local"
            className="w-auto max-w-full"
            value={expires}
            onChange={(event) => setExpires(event.target.value)}
          />
        </label>
      )}
      <p className="text-small text-secondary">{t('items.effect')}</p>
      <div className="flex gap-2">
        <Button
          size="xs"
          disabled={!text.trim()}
          onClick={async () => {
            if (
              await save({
                kind: 'decide',
                text: text.trim(),
                state,
                ...(previous && { replaces: previous.id }),
                ...(requestId && { requestId }),
                ...(expires && state !== 'revoked' && { expiresAt: new Date(expires).getTime() }),
              })
            )
              close()
          }}
        >
          {t('items.save')}
        </Button>
        <Button size="xs" variant="ghost" onClick={close}>
          {t('work.cancel')}
        </Button>
      </div>
    </div>
  )
}

function Original({
  bot,
  home,
  itemId,
  sessionId,
  messageId,
}: {
  bot: BotView
  home: string | null
  itemId: string
  sessionId: string
  messageId: string
}) {
  const { t } = useTranslation('bots')
  const [result, setResult] = useState<BotItemResult | null>(null)
  const [busy, setBusy] = useState(false)
  const source = useRef<HTMLDivElement>(null)
  const chat = botChatOfSession(bot, sessionId)
  async function read(jump = false) {
    setBusy(true)
    try {
      const response = await hostAt(home, 'bots.items', {
        botId: bot.id,
        action: { kind: 'original', itemId, sessionId, messageId },
      })
      if (!source.current) return
      setResult(response)
      if (
        jump &&
        chat &&
        !chat.archived &&
        chat.kind !== 'channel' &&
        response.messages?.some((message) => message.id === messageId)
      ) {
        setBotRecord(bot.id, false)
        setBotPanelOverlay(bot.id, false)
        openBotChat(bot.id, sessionId, messageId)
      }
    } catch {
      setResult({ items: [], unavailable: true })
    } finally {
      setBusy(false)
    }
  }
  return (
    <div ref={source} className="grid gap-1">
      <Button
        size="xs"
        variant="link"
        className="w-fit"
        aria-expanded={!!result}
        disabled={busy}
        onClick={() => (result ? setResult(null) : void read())}
      >
        {busy && <Spinner />}
        {result ? t('items.hide') : t('review.original')}
      </Button>
      {result &&
        (result.messages?.length ? (
          <div className="grid gap-2 rounded-md bg-subtle p-2">
            <p className="text-small text-secondary">
              {chat?.title || t(chat?.kind === 'main' ? 'chats.main' : 'chats.untitled')}
            </p>
            {result.messages.map((message) => (
              <div
                key={message.id}
                className={message.id === messageId ? 'rounded-md bg-card p-2' : 'text-secondary'}
              >
                <p className="text-small">
                  {message.role === 'user' ? t('items.you') : bot.name} · {fullTime(message.at)}
                </p>
                <p className="whitespace-pre-wrap select-text">{message.text}</p>
              </div>
            ))}
            {chat && !chat.archived && chat.kind !== 'channel' && (
              <Button size="xs" variant="outline" disabled={busy} onClick={() => void read(true)}>
                {t('tasks.seeInChat')}
              </Button>
            )}
          </div>
        ) : (
          <p role="alert">{t('review.unavailable')}</p>
        ))}
    </div>
  )
}

const DRAFT_FIELDS = ['trigger', 'parameters', 'steps', 'permissions', 'criteria'] as const

function Draft({ suggestion, save }: { suggestion: BotItemSuggestion; save?: Save }) {
  const { t } = useTranslation('bots')
  const [draft, setDraft] = useState(suggestion.draft)
  const [saved, setSaved] = useState(false)
  return (
    <details>
      <summary className="cursor-pointer font-medium focus-ring">
        {t(`items.draft.${draft.kind}`)}
      </summary>
      <div className="mt-2 grid gap-2">
        <p className="text-small text-secondary">{t('items.draft.hint')}</p>
        {DRAFT_FIELDS.map((field) => (
          <label key={field} className="grid gap-1">
            {t(`items.draft.${field}`)}
            <Textarea
              maxLength={2000}
              readOnly={!save}
              value={draft[field]}
              onChange={(event) => {
                setSaved(false)
                setDraft({ ...draft, [field]: event.target.value })
              }}
            />
          </label>
        ))}
        {save && (
          <div className="flex flex-wrap items-center gap-2">
            <Button
              size="xs"
              disabled={DRAFT_FIELDS.some((field) => !draft[field].trim())}
              onClick={async () =>
                setSaved(await save({ kind: 'draft', suggestionId: suggestion.id, draft }))
              }
            >
              {t('items.save')}
            </Button>
            <Button
              size="xs"
              variant="ghost"
              onClick={() => void save({ kind: 'ignore', suggestionId: suggestion.id })}
            >
              {t('items.draft.ignore')}
            </Button>
            {saved && <span role="status">{t('items.draft.saved')}</span>}
          </div>
        )}
      </div>
    </details>
  )
}
