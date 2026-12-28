import { useEffect, useRef, useState } from 'react'
import { useTranslation } from 'react-i18next'
import {
  DEFAULT_BOT_COORDINATION,
  botReviewProgress,
  supportsReadOnlyReview,
  type BotAcceptance,
  type BotEvidence,
  type BotGate,
  type BotRound,
} from '@shared/bot-review'
import { botChatOfSession, type BotRequest, type BotView } from '@shared/bots'
import { Button } from '@renderer/components/ui/button'
import { Skeleton } from '@renderer/components/ui/skeleton'
import { Spinner } from '@renderer/components/ui/spinner'
import { fullTime } from '@renderer/lib/format'
import { errorMessage } from '@renderer/lib/host'
import { onHost } from '@renderer/lib/host-paths'
import {
  openBotCoordinationSettings,
  openBotTask,
  setBotPanelOverlay,
} from '@renderer/stores/bot-panel'
import { useBotsStore } from '@renderer/stores/bots'
import { useResolvedHostLabel } from '@renderer/stores/hosts'
import { revealMessage } from '@renderer/stores/reveal'
import { openSession } from '@renderer/stores/view'
import { BotItemDisclosure } from './bot-item-disclosure'
import { usePersonalBotChat } from './bot-page-model'
import { RequirementsEditor } from './bot-requirements-editor'
import { isOwnerTask } from './bot-tasks'
import { openBotChat } from './open-bot-chat'

function Dependency({ bot, gate }: { bot: BotView; gate: BotGate }) {
  const { t } = useTranslation('bots')
  const upstream = useBotsStore((s) => s.requestsById[gate.basis?.requestId ?? gate.after])
  return (
    <div className="grid gap-1">
      <strong className="font-medium">{t(`review.gates.${gate.phase}`)}</strong>
      {upstream && isOwnerTask(bot, upstream) ? (
        <button
          className="w-fit max-w-full text-left underline decoration-border underline-offset-2 focus-ring"
          type="button"
          onClick={() => openBotTask(bot.id, 'request', upstream.id)}
        >
          {upstream.title}
          {upstream.acceptance &&
            ' · ' + t('review.progress', botReviewProgress(upstream.acceptance))}
        </button>
      ) : (
        <p className="text-secondary">{t('review.missingPredecessor')}</p>
      )}
      {gate.basis && (
        <p className="text-secondary">
          {t('review.revision', gate.basis)} · {gate.basis.version}
        </p>
      )}
      {gate.phase === 'unknown' && <p className="text-warning">{t('review.uncertain')}</p>}
    </div>
  )
}

function versionLabel(version: string) {
  return version
    .split(':')
    .map((part) => (/^[0-9a-f]{40,64}$/i.test(part) ? part.slice(0, 12) : part))
    .join(':')
}

function Round({
  round,
  request,
  onEvidence,
}: {
  round: BotRound
  request: BotRequest
  onEvidence?: (evidence: BotEvidence) => void
}) {
  const { t } = useTranslation('bots')
  const { proof } = round
  const home = useBotsStore((s) => s.homes[request.botId] ?? null)
  const host = useResolvedHostLabel(proof?.hostId, request.targetHostName, home)
  const secondary = round.verification
  const verifierName = useBotsStore((s) =>
    secondary ? s.requestsById[secondary.requestId]?.targetHostName : undefined,
  )
  const verifier = useResolvedHostLabel(secondary?.hostId, verifierName ?? '', home)
  const verified = secondary?.proof?.evidence ?? []
  const review = round.reviewerProof?.evidence ?? []
  const entries = [...(proof?.evidence ?? []), ...verified, ...review]
  const evidence = new Map(entries.map((entry) => [entry.id, entry]))
  const origin = (entry: BotEvidence) =>
    verified.includes(entry)
      ? verifier
      : review.includes(entry)
        ? t('requirements.reviewer')
        : secondary
          ? host
          : undefined
  const constraints = [...round.constraints, ...(round.itemConstraints ?? [])]
  const assigned = new Set(round.criteria.flatMap((criterion) => criterion.evidenceRefs))
  const candidates = entries.filter((entry) => !assigned.has(entry.id))
  const [showCandidates, setShowCandidates] = useState(false)
  return (
    <div className="grid min-w-0 gap-2">
      <div className="flex flex-wrap items-center gap-1.5">
        <b className="font-medium tabular-nums">{t('review.progress', botReviewProgress(round))}</b>
        <span className="kbp-pill" data-tone={round.state === 'passed' ? 'ok' : 'warn'}>
          {t(`review.states.${round.state}`)}
        </span>
        <span className="text-tertiary">{t('review.revision', { revision: round.revision })}</span>
      </div>
      {constraints.length > 0 && (
        <p>{t('review.constraints', { constraints: constraints.join(' · ') })}</p>
      )}
      {round.conflict && <p className="text-danger">{round.conflict}</p>}
      <p className="text-secondary" title={proof?.version}>
        {proof
          ? t('review.target', {
              host,
              project: proof.project,
              version: versionLabel(proof.version),
            })
          : t('review.noProof')}
      </p>
      {proof?.result && (
        <p className="text-secondary">{t(`results.checks.${proof.result.state}`)}</p>
      )}
      {proof?.coverage && <p className="text-warning">{t('results.truncated')}</p>}
      {secondary && (
        <p
          title={secondary.proof?.version}
          className={secondary.proof ? 'text-secondary' : 'text-warning'}
        >
          {secondary.proof
            ? t('review.verifiedElsewhere', {
                host: verifier,
                version: versionLabel(secondary.proof.version),
              })
            : secondary.unavailable === 'version_mismatch'
              ? t('results.versionMismatch')
              : secondary.unavailable === 'truncated'
                ? t('results.truncated')
                : t('review.awaitingVerification', { host: verifier })}
        </p>
      )}
      <ol className="grid gap-2">
        {round.criteria.map((criterion) => (
          <li key={criterion.id} className="grid min-w-0 gap-1 border-t border-subtle pt-2">
            <div className="flex flex-wrap items-baseline gap-1">
              <span
                className={
                  criterion.outcome === 'passed'
                    ? 'text-success'
                    : criterion.outcome === 'failed'
                      ? 'text-danger'
                      : 'text-secondary'
                }
              >
                {t(`review.outcomes.${criterion.outcome}`)}
              </span>
              {!criterion.required && <span className="text-tertiary">{t('review.optional')}</span>}
              <b className="font-medium">{criterion.text}</b>
            </div>
            <p className="text-secondary">
              {t('review.expected', { evidence: criterion.evidence })}
            </p>
            {criterion.reason && <p>{criterion.reason}</p>}
            {criterion.evidenceRefs.map((ref) => {
              const entry = evidence.get(ref)
              return entry ? (
                <Evidence key={ref} entry={entry} host={origin(entry)} onEvidence={onEvidence} />
              ) : (
                <p key={ref} className="text-warning">
                  {t('review.unavailable')}
                </p>
              )
            })}
          </li>
        ))}
      </ol>
      {candidates.length > 0 && (
        <details onToggle={(event) => setShowCandidates(event.currentTarget.open)}>
          <summary className="cursor-pointer text-secondary focus-ring">
            {t('review.unassigned', { total: candidates.length })}
          </summary>
          {showCandidates && (
            <div className="mt-2 grid gap-2">
              {candidates.map((entry) => (
                <Evidence
                  key={entry.id}
                  entry={entry}
                  host={origin(entry)}
                  onEvidence={onEvidence}
                />
              ))}
            </div>
          )}
        </details>
      )}
    </div>
  )
}

function Evidence({
  entry,
  host,
  onEvidence,
}: {
  entry: BotEvidence
  host?: string
  onEvidence?: (entry: BotEvidence) => void
}) {
  const { t } = useTranslation('bots')
  return (
    <button
      type="button"
      className="grid gap-0.5 rounded-md bg-subtle p-2 text-left focus-ring enabled:hover:bg-accent"
      disabled={!onEvidence}
      onClick={() => onEvidence?.(entry)}
    >
      <span className="font-mono">{entry.label}</span>
      <span className="text-caption text-secondary">
        {t(`review.methods.${entry.method}`)} · {t(`review.outcomes.${entry.outcome}`)} ·{' '}
        {host && host + ' · '}
        <span title={entry.version}>{versionLabel(entry.version)}</span> · {fullTime(entry.at)}
      </span>
      {onEvidence && <span className="text-caption underline">{t('review.evidence')}</span>}
    </button>
  )
}

const FOLLOW_UPS = ['supplement', 'rework', 'review', 'recheck'] as const
type FollowUp = (typeof FOLLOW_UPS)[number]

function Acceptance({
  bot,
  request,
  acceptance,
}: {
  bot: BotView
  request: BotRequest
  acceptance: BotAcceptance
}) {
  const { t } = useTranslation('bots')
  const reviewWork = useBotsStore((s) => s.reviewWork)
  const panel = useRef<HTMLDivElement>(null)
  const [pending, setPending] = useState<FollowUp | 'inspect' | null>(null)
  const [error, setError] = useState('')
  const [notice, setNotice] = useState('')
  const [historyOpen, setHistoryOpen] = useState(false)
  const reviewerId = acceptance.reviewerId
  const { revision, supplements, reworks } = acceptance
  const maxSupplements = bot.coordination?.maxSupplements ?? DEFAULT_BOT_COORDINATION.maxSupplements
  const maxRework = bot.coordination?.maxRework ?? DEFAULT_BOT_COORDINATION.maxRework
  const canRevise = bot.coordination?.enabled && !bot.paused && !request.supersededBy
  const canReview = canRevise && request.status === 'delivered'
  const canSend = request.archivedAt === null && !!request.sessionId
  const reviewer = bot.coordination?.reviewer
  const canStartReview = reviewer
    ? supportsReadOnlyReview(reviewer.agentId)
    : bot.coordinationVersion === 2 && supportsReadOnlyReview(bot.agentId)
  const reviewHere = canStartReview && !request.workspace && acceptance.proof?.hostId === null
  const failed =
    acceptance.proof?.result?.state === 'failed' ||
    acceptance.criteria.some((c) => c.required && c.outcome === 'failed')
  const missing =
    acceptance.proof?.result?.state === 'unverified' ||
    !!acceptance.proof?.coverage ||
    acceptance.criteria.some((c) => c.required && c.outcome === 'unverified')
  const enabled = {
    supplement: canSend && missing && supplements < maxSupplements,
    rework: canSend && failed && reworks < maxRework,
    review: reviewHere && !acceptance.reviewerId,
    recheck: true,
  }
  async function run(kind: FollowUp | 'inspect', evidence?: BotEvidence) {
    if (pending) return
    setPending(kind)
    setError('')
    setNotice('')
    try {
      const result = await reviewWork(bot.id, { kind, requestId: request.id, revision })
      if (!panel.current) return
      if (kind !== 'inspect') {
        if (!result.acceptance?.conflict) setNotice(t(`review.sent.${kind}`))
        return
      }
      const latest = result.acceptance
      if (result.id !== request.id || latest?.revision !== revision || !isOwnerTask(bot, result)) {
        throw new Error(t('review.unavailable'))
      }
      if (evidence) {
        const proof = [latest.proof, latest.verification?.proof, latest.reviewerProof].find((p) =>
          p?.evidence.some((e) => e.id === evidence.id && e.version === evidence.version),
        )
        const entry = proof?.evidence.find(
          (e) => e.id === evidence.id && e.version === evidence.version,
        )
        const owner =
          proof?.requestId === request.id
            ? request
            : proof
              ? useBotsStore.getState().requestsById[proof.requestId]
              : null
        if (
          !entry ||
          !proof ||
          !owner ||
          !isOwnerTask(bot, owner) ||
          owner.source.sessionId !== request.source.sessionId ||
          proof.sessionId !== owner.sessionId ||
          proof.hostId !== owner.targetHostId ||
          latest.proof?.version !== proof.version
        ) {
          throw new Error(t('review.unavailable'))
        }
        revealMessage({ sessionId: proof.sessionId, entryId: entry.entryId, pos: null })
        openSession(proof.sessionId, onHost(owner.targetHostId, owner.projectPath))
      } else {
        const chat = botChatOfSession(bot, result.source.sessionId ?? bot.mainSessionId)
        if (!chat?.sessionId || chat.archived || !latest.messageId)
          throw new Error(t('review.unavailable'))
        setBotPanelOverlay(bot.id, false)
        openBotChat(bot.id, chat.sessionId, latest.messageId)
      }
    } catch (cause) {
      setError(errorMessage(cause))
    } finally {
      setPending(null)
    }
  }

  return (
    <div ref={panel} className="grid min-w-0 gap-2" aria-busy={!!pending}>
      {acceptance.summary && <p>{t('review.summary', { summary: acceptance.summary })}</p>}
      {acceptance.itemId && <BotItemDisclosure bot={bot} itemId={acceptance.itemId} />}
      <Round
        request={request}
        round={acceptance}
        onEvidence={(entry) => void run('inspect', entry)}
      />
      {acceptance.messageId && (
        <Button
          className="w-fit"
          variant="link"
          size="xs"
          disabled={!!pending}
          onClick={() => void run('inspect')}
        >
          {t('review.original')}
        </Button>
      )}
      {acceptance.history.length > 0 && (
        <details onToggle={(event) => setHistoryOpen(event.currentTarget.open)}>
          <summary className="cursor-pointer text-secondary focus-ring">
            {t('review.history')}
          </summary>
          {historyOpen &&
            acceptance.history.map((round) => (
              <div key={round.revision} className="mt-2 border-l border-default pl-2">
                <Round request={request} round={round} />
              </div>
            ))}
        </details>
      )}
      {acceptance.pendingSend && <p className="text-warning">{t('review.uncertain')}</p>}
      {reviewerId && (
        <Button
          size="xs"
          variant="link"
          className="w-fit"
          onClick={() => openBotTask(bot.id, 'request', reviewerId)}
        >
          {t('requirements.reviewer')}
        </Button>
      )}
      {canRevise && !acceptance.pendingSend && (
        <RequirementsEditor botId={bot.id} requestId={request.id} acceptance={acceptance} />
      )}
      {canReview && (
        <>
          <p className="text-caption text-secondary">
            {t('review.budgets', { supplements, maxSupplements, reworks, maxRework })}
          </p>
          <div className="flex flex-wrap gap-1.5">
            {FOLLOW_UPS.map((kind) => (
              <Button
                key={kind}
                data-bot-review-action={kind}
                size="xs"
                variant="outline"
                disabled={
                  !!pending || !enabled[kind] || (kind !== 'recheck' && !!acceptance.pendingSend)
                }
                onClick={() => void run(kind)}
              >
                {pending === kind && <Spinner />}
                {t(`review.actions.${kind}`)}
              </Button>
            ))}
          </div>
          {!reviewHere && !acceptance.reviewerId && (
            <p className="text-caption text-secondary">
              {canStartReview ? t('requirements.local') : t('requirements.choose')}
            </p>
          )}
          <p className="text-caption text-secondary">{t('review.cost')}</p>
        </>
      )}
      {error && (
        <p role="alert" className="text-danger">
          {error}
        </p>
      )}
      {notice && <p role="status">{notice}</p>}
    </div>
  )
}

function InspectedReview({ bot, request }: { bot: BotView; request: BotRequest }) {
  const { t } = useTranslation('bots')
  const reviewWork = useBotsStore((s) => s.reviewWork)
  const [result, setResult] = useState<BotAcceptance | string | null>(null)
  const [retry, setRetry] = useState(0)
  const revision = request.acceptance!.revision
  const requestId = request.id
  useEffect(() => {
    let active = true
    void reviewWork(bot.id, { kind: 'inspect', requestId, revision })
      .then((res) => {
        if (active) setResult(res.acceptance ?? t('review.unavailable'))
      })
      .catch((cause: unknown) => {
        if (active) setResult(errorMessage(cause))
      })
    return () => {
      active = false
    }
  }, [bot.id, requestId, revision, reviewWork, retry, t])
  if (result === null) return <Skeleton className="h-16" />
  if (typeof result === 'string') {
    return (
      <div className="grid gap-1">
        <p className="text-danger" role="alert">
          {result}
        </p>
        <Button
          size="xs"
          variant="outline"
          onClick={() => {
            setResult(null)
            setRetry(retry + 1)
          }}
        >
          {t('tasks.retry')}
        </Button>
      </div>
    )
  }
  return <Acceptance bot={bot} request={request} acceptance={result} />
}

export default function BotTaskReview({
  bot,
  request,
  offline,
}: {
  bot: BotView
  request: BotRequest
  offline: string | null
}) {
  const { t } = useTranslation('bots')
  const personal = usePersonalBotChat(bot.id)
  if (!personal) return null
  return (
    <section
      data-bot-review=""
      className="kbp-facts-card grid gap-2 p-3 text-small wrap-anywhere select-text"
    >
      {request.gate && <Dependency bot={bot} gate={request.gate} />}
      {!bot.coordinationSupported ? (
        <p>{t('coordination.unsupported')}</p>
      ) : offline ? (
        <p>{t('state.offlineTitle', { host: offline })}</p>
      ) : (
        <>
          {!bot.coordination?.enabled && (
            <div>
              <p>{t('review.disabled')}</p>
              <Button size="xs" variant="link" onClick={() => openBotCoordinationSettings(bot.id)}>
                {t('coordination.title')}
              </Button>
            </div>
          )}
          {request.acceptance && (
            <InspectedReview
              key={JSON.stringify([
                request.id,
                request.acceptance.revision,
                request.updatedAt,
                bot.grants,
              ])}
              bot={bot}
              request={request}
            />
          )}
          {!request.acceptance?.itemId && request.itemId && (
            <BotItemDisclosure bot={bot} itemId={request.itemId} />
          )}
        </>
      )}
    </section>
  )
}
