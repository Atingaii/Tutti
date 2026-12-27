import { useEffect, useMemo, useRef, useState } from 'react'
import { useTranslation } from 'react-i18next'
import { useShallow } from 'zustand/react/shallow'
import { ArrowDown01Icon } from '@hugeicons/core-free-icons'
import type { BotRequest, BotView } from '@shared/bots'
import {
  Collapsible,
  CollapsibleContent,
  CollapsibleTrigger,
} from '@renderer/components/ui/collapsible'
import { Button } from '@renderer/components/ui/button'
import { Glyph } from '@renderer/features/shell/glyph'
import { hostAt } from '@renderer/lib/host'
import { hostOfSession, useSessionsStore } from '@renderer/stores/sessions'
import { useWorkspaceStore } from '@renderer/stores/workspace'
import { readTaskUsage, taskUsagePlan, type TaskUsagePlan } from './bot-task-usage-model'

export function BotTaskUsage({
  bot,
  request,
  requests,
  home,
}: {
  bot: BotView
  request: BotRequest
  requests: readonly BotRequest[]
  home: string | null
}) {
  const scope = useWorkspaceStore((s) => s.historyScope)
  const plan = useMemo(
    () => taskUsagePlan(bot, request, requests, home),
    [bot, request, requests, home],
  )
  const detached = useSessionsStore(
    useShallow(
      (state) =>
        plan?.sessions.filter(({ id, host }) => {
          const summary = state.byId[id]
          return (
            summary &&
            hostOfSession(summary) === host &&
            (summary.origin !== 'bot_work' || (summary.bot && summary.bot.botId !== bot.id))
          )
        }) ?? [],
    ),
  )
  if (!plan) return null
  const readable = {
    ...plan,
    sessions: plan.sessions.filter((target) => !detached.includes(target)),
    omitted: [...plan.omitted, ...detached.map(() => 'unattributed' as const)],
  }
  return (
    <TaskUsageDisclosure key={JSON.stringify([scope, home, bot.id, readable])} plan={readable} />
  )
}

type Report = Awaited<ReturnType<typeof readTaskUsage>>
const coverageNotes = ['missing', 'unattributed', 'offline', 'hidden', 'unavailable'] as const

function TaskUsageDisclosure({ plan }: { plan: TaskUsagePlan }) {
  const { t, i18n } = useTranslation('bots')
  const [report, setReport] = useState<Report | null>(null)
  const pending = useRef<AbortController | null>(null)
  useEffect(() => () => pending.current?.abort(), [])

  function read() {
    pending.current?.abort()
    const controller = new AbortController()
    pending.current = controller
    setReport(null)
    void readTaskUsage(
      plan,
      (host, params) => hostAt(host, 'sessions.usages', params),
      controller.signal,
    ).then(
      (result) => {
        if (!controller.signal.aborted) setReport(result)
      },
      () => {},
    )
  }

  return (
    <Collapsible
      className="kbp-facts-card"
      onOpenChange={(open) => {
        if (open) read()
        else {
          pending.current?.abort()
          setReport(null)
        }
      }}
    >
      <CollapsibleTrigger className="focus-ring group flex w-full items-center justify-between gap-2 px-2.5 py-2 text-small font-medium hover:bg-hover focus-visible:-outline-offset-2">
        {t('taskUsage.title')}
        <Glyph
          icon={ArrowDown01Icon}
          size={14}
          className="shrink-0 text-tertiary group-data-panel-open:rotate-180"
        />
      </CollapsibleTrigger>
      <CollapsibleContent className="space-y-2 border-t border-border px-2.5 py-2 text-caption">
        <div aria-live="polite" className="space-y-1">
          {report ? (
            <>
              <p className="font-medium text-primary">
                {report.tokens === null
                  ? t('taskUsage.noTotal')
                  : t('taskUsage.recordedTokens', {
                      tokens: new Intl.NumberFormat(i18n.language).format(report.tokens),
                    })}
              </p>
              {report.coverage.included > 0 && (
                <p className="text-secondary">
                  {t('taskUsage.included', { count: report.coverage.included })}
                </p>
              )}
              {report.tokens !== null &&
                (report.incompleteHistory ||
                  coverageNotes.some((kind) => report.coverage[kind] > 0)) && (
                  <p className="text-secondary">{t('taskUsage.partial')}</p>
                )}
              {coverageNotes.map((kind) =>
                report.coverage[kind] > 0 ? (
                  <p key={kind} className="text-secondary">
                    {t(`taskUsage.${kind}`, { count: report.coverage[kind] })}
                  </p>
                ) : null,
              )}
              {report.incompleteHistory && (
                <p className="text-secondary">{t('taskUsage.incompleteHistory')}</p>
              )}
            </>
          ) : (
            <p className="text-secondary">{t('taskUsage.loading')}</p>
          )}
        </div>
        {report && (
          <>
            <p className="text-secondary">{t('taskUsage.scope')}</p>
            <Button variant="outline" size="xs" onClick={read}>
              {t('taskUsage.refresh')}
            </Button>
          </>
        )}
      </CollapsibleContent>
    </Collapsible>
  )
}
