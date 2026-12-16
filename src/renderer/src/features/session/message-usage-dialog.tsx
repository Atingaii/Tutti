import { useEffect, useState } from 'react'
import { useTranslation } from 'react-i18next'
import { partsTotal, type TokenParts, type UsageSegment } from '@shared/usage'
import {
  Dialog,
  DialogContent,
  DialogDescription,
  DialogHeader,
  DialogTitle,
} from '@renderer/components/ui/dialog'
import { useIsMobile } from '@renderer/hooks/use-mobile'
import { Button } from '@renderer/components/ui/button'
import { Spinner } from '@renderer/components/ui/spinner'
import { readUsageHosts } from '@renderer/lib/usage-reads'
import { hostAt } from '@renderer/lib/host'
import { exactCount, fullTime, money } from '@renderer/lib/format'
import { agentName } from '@renderer/stores/agents'
import { hostOfSession, sessionTitle, useSessionsStore } from '@renderer/stores/sessions'
import { addInto, ZERO } from '@renderer/features/usage/model'
import { selectSessionFamilyMembers } from './session-family-model'

interface Line {
  title: string
  agent: string
  id: string
  rows: UsageSegment[]
}
interface Report {
  lines: Line[]
  splitAt?: number
  unavailable: number
  recorded: boolean
  readAt: number
}

async function readUsage(
  sessionId: string,
  since: number,
  signal: AbortSignal,
  progress: (report: Report) => void,
): Promise<Report> {
  const { byId } = useSessionsStore.getState()
  const current = byId[sessionId]
  if (!current) throw new Error('Session unavailable')
  // Follow descendants only. Selecting a worker's message never bills its siblings.
  const ids = new Set([sessionId])
  const members = [current]
  for (const member of selectSessionFamilyMembers(byId, sessionId)) {
    if (member.parentId && ids.has(member.parentId) && !ids.has(member.id)) {
      ids.add(member.id)
      members.push(member)
    }
  }
  let splitAt: number | undefined
  const batches = new Map<string | null, string[]>()
  for (const member of members) {
    const host = hostOfSession(member)
    const group = batches.get(host) ?? []
    group.push(member.id)
    batches.set(host, group)
    if (
      member.parentId === sessionId &&
      member.createdAt >= since &&
      (splitAt === undefined || member.createdAt < splitAt)
    )
      splitAt = member.createdAt
  }
  const received = new Map<string, UsageSegment[]>()
  let recorded = false
  function snapshot(): Report {
    const lines = members.map((m) => ({
      title: sessionTitle(m),
      agent: agentName(m.agentId, hostOfSession(m)),
      id: m.id,
      rows: received.get(m.id) ?? [],
    }))
    return {
      lines,
      unavailable: members.length - received.size,
      recorded,
      readAt: Date.now(),
      ...(splitAt !== undefined ? { splitAt } : {}),
    }
  }
  await readUsageHosts([...batches], signal, async ([host, sessionIds]) => {
    const response = await hostAt(host, 'sessions.usages', {
      sessionIds,
      since,
      ...(splitAt !== undefined ? { splitAt } : {}),
    }).catch(() => null)
    // Older hosts answer with lifetime figures. Never present these as the selected interval.
    if (signal.aborted || response?.since !== since) return
    const requested = new Set(sessionIds)
    for (const item of response.sessions) {
      if (!Array.isArray(item.segments) || !requested.has(item.sessionId)) continue
      received.set(item.sessionId, item.segments)
      if (item.source === 'kettu' && item.segments.length) recorded = true
    }
    if (received.size && received.size < members.length) progress(snapshot())
  })
  if (!received.size) throw new Error('Usage interval unavailable')
  return snapshot()
}

function Stats({
  label,
  rows,
  compact,
  strong = false,
}: {
  label: string
  rows: UsageSegment[]
  compact: boolean
  strong?: boolean
}) {
  const { t } = useTranslation('session')
  const value: TokenParts = { ...ZERO }
  for (const row of rows) addInto(value, row)
  const price =
    value.cost === null
      ? '—'
      : (rows.some((row) => row.estimated) ? '≈ ' : '') +
        money(value.cost, 'USD') +
        (value.unpricedTokens ? ' *' : '')
  const details = [
    ['input', value.input],
    ['read', value.cacheRead],
    ['write', value.cacheWrite],
    ['output', value.output + value.reasoning],
    ['records', value.requests],
  ] as const
  const count = rows.length ? exactCount(partsTotal(value)) : '—'
  if (compact)
    return (
      <tr>
        <td className="py-2 wrap-anywhere">
          <details>
            <summary className="cursor-pointer text-foreground">
              <span className={strong ? 'font-medium' : 'text-muted-foreground'}>{label}</span>
              <span className="mt-1 flex flex-wrap justify-between gap-x-3 pl-4 tabular-nums">
                <span>{count} Token</span>
                <span>{price}</span>
              </span>
            </summary>
            <dl className="mt-2 grid grid-cols-2 gap-y-1 pl-4 text-muted-foreground">
              {details.map(([key, n]) => (
                <div key={key} className="contents">
                  <dt>{t(`usageSince.${key}`)}</dt>
                  <dd className="text-right tabular-nums">{rows.length ? exactCount(n) : '—'}</dd>
                </div>
              ))}
            </dl>
          </details>
        </td>
      </tr>
    )
  return (
    <tr className={strong ? 'font-medium text-foreground' : 'text-muted-foreground'}>
      <th scope="row" className="max-w-64 truncate py-2 pr-4 text-left font-medium" title={label}>
        {label}
      </th>
      <td className="whitespace-nowrap py-2 pl-4 text-right tabular-nums">{count}</td>
      {details.map(([key, number]) => (
        <td key={key} className="whitespace-nowrap py-2 pl-4 text-right tabular-nums">
          {rows.length ? exactCount(number) : '—'}
        </td>
      ))}
      <td
        className="whitespace-nowrap py-2 pl-4 text-right tabular-nums"
        title={value.unpricedTokens ? t('usageSince.partial') : undefined}
      >
        {price}
      </td>
    </tr>
  )
}

function ReportTable({ report }: { report: Report }) {
  const { t } = useTranslation('session')
  const compact = useIsMobile()
  const [main, ...children] = report.lines
  if (!main) return null
  const childRows = children.flatMap((line) => line.rows)
  const all = [...main.rows, ...childRows]
  if (!all.length)
    return <p className="py-5 text-center text-muted-foreground">{t('usageSince.empty')}</p>
  return (
    <>
      <div className="min-h-0 overflow-auto rounded-lg border px-3">
        <table className="w-full text-small">
          {!compact && (
            <thead className="sticky top-0 bg-popover text-muted-foreground">
              <tr>
                {(
                  ['group', 'total', 'input', 'read', 'write', 'output', 'records', 'cost'] as const
                ).map((k) => (
                  <th
                    key={k}
                    scope="col"
                    className={
                      k === 'group'
                        ? 'py-2 text-left font-medium'
                        : 'whitespace-nowrap py-2 pl-4 text-right font-medium'
                    }
                  >
                    {t(`usageSince.${k}`)}
                  </th>
                ))}
              </tr>
            </thead>
          )}
          <tbody className="divide-y">
            <Stats compact={compact} strong label={t('usageSince.main')} rows={main.rows} />
            {children.length > 0 && (
              <Stats
                compact={compact}
                strong
                label={t('usageSince.children', { count: children.length })}
                rows={childRows}
              />
            )}
            <Stats compact={compact} strong label={t('usageSince.all')} rows={all} />
            {report.splitAt !== undefined && (
              <>
                <Stats
                  compact={compact}
                  label={t('usageSince.before')}
                  rows={main.rows.filter((r) => !r.afterDispatch)}
                />
                <Stats
                  compact={compact}
                  label={t('usageSince.after')}
                  rows={main.rows.filter((r) => r.afterDispatch)}
                />
              </>
            )}
          </tbody>
          <tbody className="divide-y border-t">
            {report.lines.flatMap((line) => {
              const models = new Map<string, UsageSegment[]>()
              for (const row of line.rows) {
                const list = models.get(row.model) ?? []
                list.push(row)
                models.set(row.model, list)
              }
              return [...models].map(([model, rows]) => (
                <Stats
                  compact={compact}
                  key={JSON.stringify([line.id, model])}
                  label={[line === main ? t('usageSince.main') : line.title, line.agent, model]
                    .filter(Boolean)
                    .join(' · ')}
                  rows={rows}
                />
              ))
            })}
          </tbody>
        </table>
      </div>
      {report.splitAt !== undefined && (
        <p>{t('usageSince.split', { at: fullTime(report.splitAt) })}</p>
      )}
      {report.recorded && <p>{t('usageSince.recorded')}</p>}
      {all.some((row) => row.unpricedTokens > 0) && <p>{t('usageSince.partial')}</p>}
    </>
  )
}

export default function MessageUsageDialog({
  sessionId,
  since,
  close,
}: {
  sessionId: string
  since: number
  close: () => void
}) {
  const { t } = useTranslation('session')
  const [report, setReport] = useState<Report | null>(null)
  const [state, setState] = useState<'loading' | 'failed' | 'ready'>('loading')
  const [attempt, retry] = useState(0)
  useEffect(() => {
    const controller = new AbortController()
    const { signal } = controller
    void readUsage(sessionId, since, signal, setReport).then(
      (next) => {
        if (!signal.aborted) {
          setReport(next)
          setState('ready')
        }
      },
      () => {
        if (!signal.aborted) setState('failed')
      },
    )
    return () => {
      controller.abort()
    }
  }, [attempt, sessionId, since])
  return (
    <Dialog
      open
      onOpenChange={(open) => {
        if (!open) close()
      }}
    >
      <DialogContent className="flex max-h-[85dvh] min-w-0 flex-col gap-3 text-small sm:max-w-[min(62rem,92vw)]">
        <DialogHeader>
          <DialogTitle>{t('usageSince.title')}</DialogTitle>
          <DialogDescription>{t('usageSince.scope', { at: fullTime(since) })}</DialogDescription>
        </DialogHeader>
        {state === 'loading' && !report && <Spinner className="mx-auto my-6 size-5" />}
        {state === 'failed' && (
          <p role="alert" className="text-destructive">
            {t('usageSince.unavailable')}
          </p>
        )}
        {state === 'loading' && report && <Spinner className="mx-auto size-4" />}
        {state !== 'loading' && !!report?.unavailable && (
          <p role="status" className="text-muted-foreground">
            {t('usageSince.missing', { count: report.unavailable })}
          </p>
        )}
        {report && <ReportTable report={report} />}
        <div className="flex items-center justify-end gap-2 text-muted-foreground">
          {report && (
            <span>
              {t('usageSince.updated', { time: new Date(report.readAt).toLocaleTimeString() })}
            </span>
          )}
          <Button
            size="sm"
            variant="outline"
            disabled={state === 'loading'}
            onClick={() => {
              setState('loading')
              retry((n) => n + 1)
            }}
          >
            {t('usageSince.refresh')}
          </Button>
        </div>
      </DialogContent>
    </Dialog>
  )
}
