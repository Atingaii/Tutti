import { lazy, Suspense, useEffect, useMemo, useState } from 'react'
import { ArrowLeft01Icon, ArrowRight01Icon } from '@hugeicons/core-free-icons'
import { useTranslation } from 'react-i18next'
import {
  SESSION_PAGE_SIZE,
  partsTotal,
  type SessionUsageFigures,
  type UsageScope,
  type UsageSummary,
} from '@shared/usage'
import { Icon } from '@renderer/components/affect/app-shell'
import { Button } from '@renderer/components/ui/button'
import {
  Dialog,
  DialogContent,
  DialogDescription,
  DialogTitle,
} from '@renderer/components/ui/dialog'
import { Skeleton } from '@renderer/components/ui/skeleton'
import { readsModelRequests } from '@renderer/features/requests/support'
import { useTokenUnit } from '@renderer/hooks/use-token-unit'
import { basename, exactCount, monthDayTime, tokens, usd } from '@renderer/lib/format'
import { hostAt, sessionHost } from '@renderer/lib/host'
import { useResolveHostLabel } from '@renderer/stores/hosts'
import { sessionTitle, useSessionsStore } from '@renderer/stores/sessions'
import type { UsagePage } from '@renderer/stores/usage'
import type { BotUsage, BotSessionUsage } from './bot-usage'
import type { AgentFilter } from './model'
import { usageAgentName } from './series'
import { useRangeText } from './text'

const RequestsPane = lazy(() => import('@renderer/features/requests/requests-pane'))

type Page = Pick<UsagePage, 'range' | 'filters' | 'used'>
type Selected = { id: string; title: string; context: string }
type ReadState = NonNullable<UsageSummary['sessions']> | 'error' | 'update' | null

function Loading() {
  return (
    <div aria-busy="true" className="grid gap-3 p-4">
      {[1, 2, 3].map((n) => (
        <Skeleton key={n} className="h-18" />
      ))}
    </div>
  )
}

function SessionRow({
  row,
  session,
  hostLabel,
  scope,
  onOpen,
  item,
}: {
  row: SessionUsageFigures
  session: Selected | undefined
  hostLabel: string
  scope: UsageScope
  onOpen: (s: Selected) => void
  item?: BotSessionUsage
}) {
  const { t } = useTranslation(['usage', 'requests'])
  const unit = useTokenUnit()
  const inspect = session && readsModelRequests(row.agentId)
  const folder = row.project ? basename(row.project) : t('breakdown.noProject')
  const context = [folder, usageAgentName(row.agentId), hostLabel].filter(Boolean).join(' · ')
  const input = row.input + row.cacheRead + row.cacheWrite
  const count = scope === 'kettu' ? row.turns : row.requests
  const fields = [
    [t('requests:totals.input'), tokens(input, unit), exactCount(input)],
    [
      t('requests:totals.cached'),
      input ? Math.round((row.cacheRead / input) * 1000) / 10 + '%' : '—',
      exactCount(row.cacheRead),
    ],
    [t('requests:totals.output'), tokens(row.output, unit), exactCount(row.output)],
    [
      t('requests:totals.reasoning'),
      row.reasoning === null ? '—' : tokens(row.reasoning, unit),
      row.reasoning === null ? undefined : exactCount(row.reasoning),
    ],
  ]
  if (item)
    fields.push([t('metrics.cost'), item.parts.cost === null ? t('noPrice') : usd(item.parts.cost)])
  const body = (
    <>
      <span className="flex min-w-0 items-center gap-2">
        {item && (
          <span className="shrink-0 rounded bg-(--bg-hover) px-1.5 py-0.5 text-xs text-(--text-secondary)">
            {t(item.role === 'main' ? 'bot.main' : 'bot.work')}
          </span>
        )}
        <b className="flex-1 truncate" title={session?.title}>
          {session?.title ?? t(row.source === 'log' ? 'detail.external' : 'detail.unlinked')}
        </b>
        {item && (
          <span
            className="k-num hidden shrink-0 text-xs sm:inline"
            title={exactCount(partsTotal(item.parts))}
          >
            {tokens(partsTotal(item.parts), unit)} {t('metrics.tokens')}
          </span>
        )}
        <span className="k-num shrink-0 font-medium">
          {scope === 'kettu'
            ? t(count === 1 ? 'units.turn' : 'units.turns', { value: exactCount(count) })
            : t(count === 1 ? 'units.request' : 'units.requests', { value: exactCount(count) })}
        </span>
        {inspect && <Icon icon={ArrowRight01Icon} size={15} />}
      </span>
      <span className="block truncate text-xs text-(--text-tertiary)" title={context}>
        {context} · {monthDayTime(row.last)}
      </span>
      <span className="k-num mt-1 flex flex-wrap gap-x-4 gap-y-1 text-xs">
        {item && (
          <span className="sm:hidden" title={exactCount(partsTotal(item.parts))}>
            <span className="text-(--text-tertiary)">{t('metrics.tokens')}</span>{' '}
            {tokens(partsTotal(item.parts), unit)}
          </span>
        )}
        {fields.map(([label, value, exact]) => (
          <span key={label} title={exact}>
            <span className="text-(--text-tertiary)">{label}</span> {value}
          </span>
        ))}
      </span>
    </>
  )

  return inspect ? (
    <button type="button" className="k-u-session" onClick={() => onOpen({ ...session, context })}>
      {body}
    </button>
  ) : (
    <div className="k-u-session">{body}</div>
  )
}

function BotRows({
  bot,
  scope,
  onOpen,
}: {
  bot: BotUsage
  scope: UsageScope
  onOpen: (s: Selected) => void
}) {
  const { t } = useTranslation('usage')
  const unit = useTokenUnit()
  const hostName = useResolveHostLabel()
  const [offset, setOffset] = useState(0)
  const rows = useMemo(
    () => [...bot.sessions.values()].sort((a, b) => b.row.last - a.row.last),
    [bot],
  )
  const parts = bot.parts
  const input = parts.input + parts.cacheRead + parts.cacheWrite
  const totals = [
    [t('metrics.tokens'), tokens(partsTotal(parts), unit)],
    scope === 'kettu'
      ? [t('metrics.turns'), exactCount(parts.turns)]
      : [t('metrics.requests'), exactCount(parts.requests)],
    [t('bot.estimate'), parts.cost === null ? t('noPrice') : usd(parts.cost)],
    [t('bot.hit'), input ? Math.round((parts.cacheRead * 1000) / input) / 10 + '%' : '—'],
  ]
  return (
    <>
      <dl className="grid grid-cols-2 gap-3 border-b border-(--border-subtle) bg-(--usage-well) px-4 py-3 sm:grid-cols-4">
        {totals.map(([label, value]) => (
          <div key={label}>
            <dt className="text-xs text-(--text-secondary)">{label}</dt>
            <dd className="k-num mt-1 font-semibold">{value}</dd>
          </div>
        ))}
      </dl>
      {parts.unpricedTokens > 0 && (
        <p className="px-4 pt-2 text-xs text-(--text-secondary)">{t('bot.unpriced')}</p>
      )}
      {rows.slice(offset, offset + SESSION_PAGE_SIZE).map((item) => {
        const hostLabel = hostName(item.hostId)
        return (
          <SessionRow
            key={JSON.stringify([item.hostId, item.id])}
            row={item.row}
            item={item}
            hostLabel={hostLabel}
            scope={scope}
            session={{ id: item.id, title: item.title, context: hostLabel }}
            onOpen={onOpen}
          />
        )
      })}
      {rows.length > SESSION_PAGE_SIZE && (
        <div className="flex items-center justify-end gap-2 p-3">
          <Button
            variant="outline"
            size="sm"
            disabled={!offset}
            onClick={() => setOffset(offset - SESSION_PAGE_SIZE)}
          >
            {t('detail.previous')}
          </Button>
          <Button
            variant="outline"
            size="sm"
            disabled={offset + SESSION_PAGE_SIZE >= rows.length}
            onClick={() => setOffset(offset + SESSION_PAGE_SIZE)}
          >
            {t('detail.next')}
          </Button>
        </div>
      )}
    </>
  )
}

function ComputerRows({
  page,
  agent,
  hostId,
  onOpen,
}: {
  page: Page
  agent: AgentFilter
  hostId: string | null
  onOpen: (s: Selected) => void
}) {
  const { t } = useTranslation(['usage', 'requests'])
  const hostLabel = useResolveHostLabel()(hostId)
  const [offset, setOffset] = useState(0)
  const [attempt, setAttempt] = useState(0)
  const [data, setData] = useState<ReadState>(null)
  const {
    range: { from, to },
    filters: { scope, model, project },
  } = page
  const summaries = useSessionsStore((s) => s.byId)
  const linked = useMemo(() => {
    const index = new Map<string, Selected>()
    for (const session of Object.values(summaries)) {
      if (!session.acpSessionId || sessionHost(session.id) !== hostId) continue
      const key = JSON.stringify([session.agentId, session.acpSessionId])
      index.set(key, { id: session.id, title: sessionTitle(session), context: hostLabel })
    }
    return index
  }, [summaries, hostId, hostLabel])

  useEffect(() => {
    let current = true
    void hostAt(hostId, 'usage.summary', {
      dayStarts: [],
      from,
      to,
      scope,
      ...(project !== null ? { project } : {}),
      ...(model !== null ? { model } : {}),
      sessions: { offset, ...(agent === 'all' ? {} : { agentId: agent }) },
    }).then(
      (result) => {
        if (current) setData(result.sessions ?? 'update')
      },
      () => {
        if (current) setData('error')
      },
    )
    return () => {
      current = false
    }
  }, [hostId, agent, from, to, scope, project, model, offset, attempt])

  const retry = (next: number) => {
    setData(null)
    setOffset(next)
    setAttempt((n) => n + 1)
  }
  return (
    <section aria-label={hostLabel}>
      {data === null ? (
        <Loading />
      ) : typeof data === 'string' ? (
        <div className="flex items-center justify-between gap-3 p-4" role="status">
          <span>
            {hostLabel} · {t(data === 'error' ? 'detail.failed' : 'detail.update')}
          </span>
          <Button variant="outline" size="sm" onClick={() => retry(offset)}>
            {t('detail.retry')}
          </Button>
        </div>
      ) : (
        <>
          {data.rows.map((row, position) => (
            <SessionRow
              key={JSON.stringify([row.agentId, row.acpSessionId, row.project, position])}
              row={row}
              session={linked.get(JSON.stringify([row.agentId, row.acpSessionId]))}
              hostLabel={hostLabel}
              scope={scope}
              onOpen={onOpen}
            />
          ))}
          {!data.rows.length && (
            <p className="px-4 py-3 text-xs text-(--text-tertiary)">
              {hostLabel} · {t('detail.empty')}
            </p>
          )}
          {(offset > 0 || data.more) && (
            <div className="flex items-center justify-end gap-2 p-3">
              <Button
                variant="outline"
                size="sm"
                disabled={!offset}
                onClick={() => retry(Math.max(0, offset - SESSION_PAGE_SIZE))}
              >
                {t('detail.previous')}
              </Button>
              <Button
                variant="outline"
                size="sm"
                disabled={!data.more}
                onClick={() => retry(offset + data.rows.length)}
              >
                {t('detail.next')}
              </Button>
            </div>
          )}
        </>
      )}
    </section>
  )
}

export function RequestDetails({
  bot,
  page,
  agent,
  close,
}: {
  page: Page
  agent: AgentFilter
  bot?: BotUsage
  close: () => void
}) {
  const { t } = useTranslation('usage')
  const [selected, setSelected] = useState<Selected | null>(null)
  const rangeText = useRangeText()
  const hosts = Object.keys(page.used).filter(
    (id) => agent === 'all' || page.used[id]?.includes(agent),
  )
  return (
    <Dialog
      open
      onOpenChange={(open) => {
        if (!open) close()
      }}
    >
      <DialogContent
        className={`flex ${bot && !selected ? 'max-h-[min(44rem,88dvh)]' : 'h-[min(44rem,88dvh)]'} flex-col gap-0 overflow-hidden p-0 sm:max-w-2xl`}
      >
        <div className="flex shrink-0 items-center gap-2 border-b border-(--border-subtle) py-4 pr-12 pl-4">
          {selected && (
            <Button
              variant="ghost"
              size="icon-sm"
              aria-label={t('detail.back')}
              onClick={() => setSelected(null)}
            >
              <Icon icon={ArrowLeft01Icon} size={18} />
            </Button>
          )}
          <div className="min-w-0">
            <DialogTitle className="truncate">
              {selected?.title ?? (bot ? t('bot.title', { name: bot.name }) : t('detail.title'))}
            </DialogTitle>
            <DialogDescription className="mt-1 line-clamp-2 text-xs wrap-anywhere">
              {selected
                ? t('detail.full') + ' · ' + selected.context
                : rangeText(page.range.from, page.range.to) +
                  ' · ' +
                  t(bot ? 'bot.hint' : 'detail.hint')}
            </DialogDescription>
          </div>
        </div>
        <div hidden={!!selected} className="min-h-0 flex-1 overflow-y-auto">
          {bot ? (
            <BotRows bot={bot} scope={page.filters.scope} onOpen={setSelected} />
          ) : (
            hosts.map((id) => (
              <ComputerRows
                key={id}
                page={page}
                agent={agent}
                hostId={id || null}
                onOpen={setSelected}
              />
            ))
          )}
          {!bot && !hosts.length && (
            <p className="p-4 text-(--text-tertiary)">{t('detail.empty')}</p>
          )}
        </div>
        {selected && (
          <Suspense fallback={<Loading />}>
            <RequestsPane key={selected.id} panel={selected.id} />
          </Suspense>
        )}
      </DialogContent>
    </Dialog>
  )
}
