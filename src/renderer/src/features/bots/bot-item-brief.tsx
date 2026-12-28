import { useEffect, useRef, useState } from 'react'
import { useTranslation } from 'react-i18next'
import { itemActivity, itemBriefFacts } from '@shared/bot-item-brief'
import {
  BOT_BRIEF_SECTIONS,
  type BotBriefSection,
  type BotItem,
  type BotItemResult,
} from '@shared/bot-items'
import { botReviewProgress } from '@shared/bot-review'
import type { BotRequest } from '@shared/bots'
import { Button } from '@renderer/components/ui/button'
import {
  DropdownMenu,
  DropdownMenuContent,
  DropdownMenuItem,
  DropdownMenuTrigger,
} from '@renderer/components/ui/dropdown-menu'
import { Textarea } from '@renderer/components/ui/textarea'
import { monthDayTime } from '@renderer/lib/format'
import { hostAt } from '@renderer/lib/host'
import { isPageHidden, subscribePageVisibility } from '@renderer/lib/page-visibility'
import { useNow } from '@renderer/lib/use-now'

function useTaskLabel() {
  const { t } = useTranslation('bots')
  return ({ title, status, acceptance }: BotRequest) => {
    const labels = [title, t(`requestStatus.${status}`)]
    if (acceptance) {
      labels.push(t(`review.states.${acceptance.state}`))
      const progress = botReviewProgress(acceptance)
      if (progress.required) labels.push(progress.passed + '/' + progress.required)
    }
    return labels.join(' · ')
  }
}

function SinceLastVisit({
  home,
  botId,
  item,
  changes,
  byId,
}: {
  home: string | null
  botId: string
  item: BotItem
  changes: NonNullable<BotItemResult['briefChanges']>
  byId: Map<string, BotRequest>
}) {
  const { t } = useTranslation('bots')
  const taskLabel = useTaskLabel()
  const ref = useRef<HTMLElement>(null)
  const { id: itemId, revision: through } = item
  const requests = changes.requestIds.flatMap((id) => byId.get(id) ?? [])
  const decisions = item.decisions.filter((d) => changes.decisionIds.includes(d.id))
  const ready =
    requests.length === changes.requestIds.length && decisions.length === changes.decisionIds.length

  useEffect(() => {
    const element = ref.current
    if (!ready || !element) return
    // A response can arrive after navigation, or while this window is in the background.
    let active = true
    let frame = 0
    const observer = new IntersectionObserver(
      ([entry]) => {
        cancelAnimationFrame(frame)
        if (!active || !entry?.isIntersecting || !entry.intersectionRatio || isPageHidden()) return
        frame = requestAnimationFrame(() => {
          if (!active || isPageHidden() || !element.isConnected) return
          cleanup()
          void hostAt(home, 'bots.items', {
            botId,
            action: { kind: 'read_brief', itemId, through },
          }).catch(() => {
            // A failed receipt leaves the brief available on the next visit.
          })
        })
      },
      { threshold: [0, 0.01] },
    )
    const observe = (hidden: boolean) => {
      cancelAnimationFrame(frame)
      observer.disconnect()
      if (!hidden) observer.observe(element)
    }
    const unsubscribe = subscribePageVisibility(observe)
    const cleanup = () => {
      active = false
      unsubscribe()
      observe(true)
    }
    observe(isPageHidden())
    return cleanup
  }, [home, botId, itemId, through, ready])

  if (!ready) return null
  return (
    <section ref={ref} className="grid min-w-0 gap-1 border-s-2 border-primary ps-3 select-text">
      <h4 className="font-medium">{t('items.sinceLastVisit')}</h4>
      <ul className="grid gap-1 text-secondary">
        {requests.map((request) => (
          <li key={request.id}>{taskLabel(request)}</li>
        ))}
        {decisions.map(({ id, state, text, requestId }) => (
          <li key={id}>
            {t(`items.states.${state}`)} ·{' '}
            {requestId && byId.get(requestId)?.title ? byId.get(requestId)?.title + ' · ' : ''}
            {text}
          </li>
        ))}
      </ul>
    </section>
  )
}

type SaveNote = (change: {
  kind: 'edit'
  section: BotBriefSection
  text: string
}) => Promise<boolean>

function progressLog(item: BotItem) {
  if (item.activity) return item.activity
  // Earlier hosts only sent "<request> r<round> <stage>". Ignore unknown rows.
  return item.automatic.progress
    .split('\n')
    .slice(-20)
    .flatMap((line) => {
      const match = /^(\S+) r\d+ (.+)$/.exec(line)
      if (!match || !item.requestIds.includes(match[1]!)) return []
      return itemActivity({ requestId: match[1]!, status: match[2]! })
    })
}

function useSections(
  item: BotItem,
  byId: Map<string, BotRequest>,
  changes: BotItemResult['briefChanges'],
): Record<BotBriefSection, string> {
  const { t } = useTranslation('bots')
  const taskLabel = useTaskLabel()
  const now = useNow()
  const linked = item.requestIds.flatMap((id) => byId.get(id) ?? [])
  // A new decision is already shown in the return brief. Keep the rest of the record visible.
  const remaining = changes
    ? item.decisions.filter((d) => !changes.decisionIds.includes(d.id))
    : item.decisions
  const facts = itemBriefFacts(remaining, linked, now)
  const describe = ({ requestId, text }: { requestId?: string; text: string }) => {
    const title = requestId && byId.get(requestId)?.title
    return title ? title + ' · ' + text : text
  }
  const { latest, advice } = facts
  return {
    latest:
      latest && !changes?.requestIds.includes(latest.id)
        ? [taskLabel(latest), latest.targetHostName, latest.acceptance?.proof?.version]
            .filter(Boolean)
            .join(' · ')
        : '',
    advice: advice ? t(`items.advice.${advice}`) : '',
    agreements: facts.agreements.map(describe).join('\n'),
    decisions: facts.decisions.map(describe).join('\n'),
    questions: facts.questions.map(describe).join('\n'),
    next: facts.next.map(taskLabel).join('\n'),
    progress: progressLog(item)
      .flatMap((event) => {
        const request = byId.get(event.requestId)
        if (!request) return []
        return [
          [
            event.at !== undefined && monthDayTime(event.at),
            request.title,
            t(`requestStatus.${event.status}`),
            event.review && t(`review.states.${event.review}`),
            event.progress,
          ]
            .filter(Boolean)
            .join(' · '),
        ]
      })
      .reverse()
      .join('\n'),
  }
}

export function ItemNotes({
  home,
  botId,
  changes,
  item,
  byId,
  save,
}: {
  home: string | null
  botId: string
  changes?: BotItemResult['briefChanges']
  item: BotItem
  byId: Map<string, BotRequest>
  save?: SaveNote
}) {
  const { t } = useTranslation('bots')
  const sections = useSections(item, byId, changes)
  const [draft, setDraft] = useState<{ section: BotBriefSection; text: string } | null>(null)
  const visible = BOT_BRIEF_SECTIONS.filter((key) => sections[key] || item.manual[key])
  return (
    <section className="grid min-w-0 gap-2">
      <div className="flex items-center justify-between gap-2">
        <h4 className="font-medium">{t('items.brief')}</h4>
        {save && !draft && (
          <DropdownMenu>
            <DropdownMenuTrigger render={<Button size="xs" variant="ghost" />}>
              {t('items.editNote')}
            </DropdownMenuTrigger>
            <DropdownMenuContent align="end">
              {BOT_BRIEF_SECTIONS.map((section) => (
                <DropdownMenuItem
                  key={section}
                  onClick={() => setDraft({ section, text: item.manual[section] ?? '' })}
                >
                  {t(`items.sections.${section}`)}
                </DropdownMenuItem>
              ))}
            </DropdownMenuContent>
          </DropdownMenu>
        )}
      </div>
      {save && draft && (
        <div className="grid gap-2">
          <label className="grid gap-1">
            {t(`items.sections.${draft.section}`)}
            <Textarea
              value={draft.text}
              maxLength={4000}
              onChange={(event) => setDraft({ ...draft, text: event.target.value })}
            />
          </label>
          <div className="flex justify-end gap-1">
            <Button size="xs" variant="ghost" onClick={() => setDraft(null)}>
              {t('work.cancel')}
            </Button>
            <Button
              size="xs"
              onClick={async () => {
                if (await save({ kind: 'edit', section: draft.section, text: draft.text.trim() }))
                  setDraft(null)
              }}
            >
              {t('items.save')}
            </Button>
          </div>
        </div>
      )}
      {changes && (
        <SinceLastVisit home={home} botId={botId} item={item} changes={changes} byId={byId} />
      )}
      {!changes && !visible.length && !draft && (
        <p className="text-secondary">{t('items.blank')}</p>
      )}
      {visible.map((section) => {
        const title = t(`items.sections.${section}`)
        const note = item.manual[section]
        const text = sections[section]
        const content = (
          <div className="grid gap-1 whitespace-pre-wrap select-text">
            {text && <p className="text-secondary">{text}</p>}
            {note && <p>{text ? t('items.note', { note }) : note}</p>}
          </div>
        )
        return section === 'progress' ? (
          <details key={section}>
            <summary className="cursor-pointer text-small text-secondary focus-ring">
              {title}
            </summary>
            <div className="pt-1">{content}</div>
          </details>
        ) : (
          <div key={section} className="grid gap-1">
            <h5 className="text-small font-medium text-secondary">{title}</h5>
            {content}
          </div>
        )
      })}
    </section>
  )
}
