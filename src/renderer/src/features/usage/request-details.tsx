import { lazy, Suspense, useEffect, useMemo, useState } from 'react'
import { ArrowLeft01Icon, ArrowRight01Icon } from '@hugeicons/core-free-icons'
import { useTranslation } from 'react-i18next'
import {
  SESSION_PAGE_SIZE,
  partsTotal,
  type SessionUsageFigures,
  type TokenParts,
  type UsageScope,
  type UsageSummary,
  type ApiSample,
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
import { confirmedOwner, ownerParams } from '@renderer/stores/usage'
import { sessionTitle, useSessionsStore } from '@renderer/stores/sessions'
import type { UsagePage } from '@renderer/stores/usage'
import type { AgentId } from '@shared/thread'
import { matchesAgentFilter, type AgentFilter } from './model'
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
}: {
  row: SessionUsageFigures
  session: Selected | undefined
  hostLabel: string
  scope: UsageScope
  onOpen: (s: Selected) => void
}) {
  const { t } = useTranslation(['usage', 'requests'])
  const unit = useTokenUnit()
  const inspect = session && readsModelRequests(row.agentId)
  const folder = row.project ? basename(row.project) : t('breakdown.noProject')
  const context = [folder, usageAgentName(row.agentId), hostLabel].filter(Boolean).join(' · ')
  const input = row.input + row.cacheRead + row.cacheWrite
  const total = input + row.output + (row.reasoning ?? 0)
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
  if (row.botRole || row.workflowStep)
    fields.push([t('metrics.cost'), row.cost == null ? t('noPrice') : usd(row.cost)])
  const body = (
    <>
      <span className="flex min-w-0 items-center gap-2">
        {(row.botRole || row.workflowStep) && (
          <span className="max-w-40 shrink-0 truncate rounded bg-(--bg-hover) px-1.5 py-0.5 text-xs text-(--text-secondary)">
            {row.workflowStep ?? t(row.botRole === 'main' ? 'bot.main' : 'bot.work')}
          </span>
        )}
        <b className="flex-1 truncate" title={session?.title}>
          {session?.title ?? t(row.source === 'log' ? 'detail.external' : 'detail.unlinked')}
        </b>
        {(row.botRole || row.workflowStep) && (
          <span className="k-num hidden shrink-0 text-xs sm:inline" title={exactCount(total)}>
            {tokens(total, unit)} {t('metrics.tokens')}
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
        {(row.botRole || row.workflowStep) && (
          <span className="sm:hidden" title={exactCount(total)}>
            <span className="text-(--text-tertiary)">{t('metrics.tokens')}</span>{' '}
            {tokens(total, unit)}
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

function BotTotals({ parts, scope }: { parts: TokenParts; scope: UsageScope }) {
  const { t } = useTranslation('usage')
  const unit = useTokenUnit()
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
    </>
  )
}

function Health({ samples, host }: { samples: ApiSample[]; host: string }) {
  const { t } = useTranslation('usage')
  const [provider, setProvider] = useState('')
  const ids = [...new Set(samples.map((s) => s.providerId))]
  const rows =
    provider && ids.includes(provider) ? samples.filter((s) => s.providerId === provider) : samples
  if (!rows.length) return null
  const ok = rows.filter((s) => s.status >= 200 && s.status < 300)
  const avg = (ms: number[]) =>
    ms.length ? Math.round(ms.reduce((a, b) => a + b, 0) / ms.length) + ' ms' : '—'
  const retries = rows.filter((r) => r.retry !== null)
  const value = (x: ApiSample) =>
    x.status === 0
      ? t('health.interrupted')
      : x.status === 408 || x.status === 504
        ? t('health.timeout')
        : x.status === 429
          ? t('health.limited')
          : 'HTTP ' + x.status
  return (
    <details className="mx-4 my-2 rounded-xl border border-(--border-subtle) text-xs">
      <summary className="cursor-pointer px-3 py-2 font-medium">
        {host} · {t('health.title')} · {t('health.rate')}{' '}
        {((ok.length / rows.length) * 100).toFixed(1)}%
      </summary>
      <div className="space-y-2 px-3 pb-3">
        <p className="text-muted-foreground">{t('health.hint')}</p>
        <select
          aria-label={t('health.providers')}
          className="max-w-full rounded-lg border bg-background p-1"
          value={provider}
          onChange={(e) => setProvider(e.target.value)}
        >
          <option value="">{t('health.providers')}</option>
          {ids.map((id) => (
            <option key={id} value={id}>
              {id}
            </option>
          ))}
        </select>
        <div className="grid grid-cols-2 gap-2 tabular-nums sm:grid-cols-3">
          {[
            [t('health.samples'), rows.length],
            [t('health.failed'), rows.length - ok.length],
            [t('health.retries'), retries.length ? retries.filter((r) => r.retry).length : '—'],
            [t('health.mean'), avg(ok.map((r) => r.duration))],
            [t('health.first'), avg(ok.flatMap((r) => (r.firstMs === null ? [] : [r.firstMs])))],
            [
              t('health.errors'),
              rows.filter((r) => [408, 504].includes(r.status)).length +
                ' / ' +
                rows.filter((r) => r.status === 429).length,
            ],
          ].map(([k, v]) => (
            <div key={k} className="flex flex-col gap-1">
              <span className="text-muted-foreground">{k}</span>
              <strong>{v}</strong>
            </div>
          ))}
        </div>
        <div className="max-h-48 overflow-y-auto">
          <div className="text-muted-foreground">{t('health.models')}</div>
          {rows
            .slice()
            .reverse()
            .map((r, i) => (
              <div key={i} className="flex flex-wrap gap-2 border-t border-(--border-subtle) py-1">
                <span className="min-w-0 flex-1 wrap-anywhere">
                  {r.model} → {r.returned ?? '—'}
                </span>
                <span>
                  {value(r)} · {r.duration} ms
                </span>
              </div>
            ))}
        </div>
      </div>
    </details>
  )
}
function ComputerRows({
  page,
  agent,
  hostId,
  onOpen,
}: {
  page: Page
  agent: AgentId | 'all'
  hostId: string | null
  onOpen: (s: Selected) => void
}) {
  const { t } = useTranslation(['usage', 'requests'])
  const hostLabel = useResolveHostLabel()(hostId)
  const [offset, setOffset] = useState(0)
  const [attempt, setAttempt] = useState(0)
  const [data, setData] = useState<ReadState>(null)
  const [health, setHealth] = useState<ApiSample[]>([])
  const {
    range: { from, to },
    filters: { scope, model, project, bot },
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
      ...ownerParams(bot),
      ...(project !== null ? { project } : {}),
      ...(model !== null ? { model } : {}),
      sessions: { offset, ...(agent === 'all' ? {} : { agentId: agent }) },
    }).then(
      (result) => {
        if (current) setHealth(result.apiHealth ?? [])
        if (current)
          setData(
            !confirmedOwner(result, ownerParams(bot)) ? 'update' : (result.sessions ?? 'update'),
          )
      },
      () => {
        if (current) setData('error')
      },
    )
    return () => {
      current = false
    }
  }, [hostId, agent, from, to, scope, project, model, bot, offset, attempt])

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
          {!bot && health.length > 0 && <Health host={hostLabel} samples={health} />}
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
  parts,
  page,
  agent,
  close,
}: {
  page: Page
  agent: AgentFilter
  parts: TokenParts
  close: () => void
}) {
  const { t } = useTranslation('usage')
  const bot = page.filters.bot
  const [selected, setSelected] = useState<Selected | null>(null)
  const rangeText = useRangeText()
  const hosts = Object.keys(page.used).filter(
    (id) => agent === 'all' || page.used[id]?.some((a) => matchesAgentFilter(a, agent)),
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
                  t(bot?.workflow ? 'workflow.hint' : bot ? 'bot.hint' : 'detail.hint')}
            </DialogDescription>
          </div>
        </div>
        <div hidden={!!selected} className="min-h-0 flex-1 overflow-y-auto">
          {bot && <BotTotals parts={parts} scope={page.filters.scope} />}
          {hosts.flatMap((id) => {
            const filters =
              typeof agent === 'string' ? [agent] : agent.filter((a) => page.used[id]?.includes(a))
            return filters.map((filter) => (
              <ComputerRows
                key={JSON.stringify([id, filter])}
                page={page}
                agent={filter}
                hostId={id || null}
                onOpen={setSelected}
              />
            ))
          })}
          {!hosts.length && <p className="p-4 text-(--text-tertiary)">{t('detail.empty')}</p>}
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
