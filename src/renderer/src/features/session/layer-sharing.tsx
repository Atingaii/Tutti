import { useState } from 'react'
import { useShallow } from 'zustand/react/shallow'
import { useTranslation } from 'react-i18next'
import type { SessionSummary } from '@shared/agent-host'
import type { LayerAccess, LayerGrant, LayerSubscription, ShareInput } from '@shared/layerfs'
import { botChatOfSession } from '@shared/bots'
import { Button } from '@renderer/components/ui/button'
import { Switch } from '@renderer/components/ui/switch'
import { Textarea } from '@renderer/components/ui/textarea'
import { SettingSelect } from '@renderer/features/settings/controls'
import { fullTime } from '@renderer/lib/format'
import { errorMessage, hostAt, sessionHost } from '@renderer/lib/host'
import { onHost } from '@renderer/lib/host-paths'
import { useBotsStore } from '@renderer/stores/bots'
import { useSessionsStore } from '@renderer/stores/sessions'
import { LayerFeed, LayerName, LayerReadState } from './layer-feed'
import { useLayerRead, useLayerExpiry } from './use-layer-read'
import { shortOid } from './worktree/worktree-icon'

type Page = 'unread' | 'sources' | 'sharing'
type Change = (input: ShareInput | LayerSubscription) => void
type Fork = (checkpoint: string, grant: LayerGrant) => void

export default function LayerSharing({
  summary,
  busy,
  enabled,
  fork,
}: {
  summary: SessionSummary
  busy: boolean
  enabled: boolean
  fork: Fork
}) {
  const { t } = useTranslation('session')
  const sessionId = summary.id
  const hostId = sessionHost(sessionId)
  const [page, setPage] = useState<Page>('unread')
  const [issue, setError] = useState<{ cause: unknown }>()
  const error = issue ? errorMessage(issue.cause) : undefined
  const [pending, wait] = useState(false)
  const read = useLayerRead(sessionId, 'access', () =>
    hostAt(hostId, 'layerfs.access', { sessionId }),
  )
  const access = read.data
  useLayerExpiry(
    read,
    access
      ? Math.min(
          ...access.issued.map((g) => g.expiresAt),
          ...access.received.map((g) => g.expiresAt),
        )
      : undefined,
  )
  const disabled = pending || busy
  const change: Change = (input) => {
    if (disabled) return
    wait(true)
    setError(undefined)
    const job =
      'sessionId' in input
        ? hostAt(hostId, 'layerfs.share', input)
        : hostAt(hostId, 'layerfs.subscribe', { sessionId, ...input })
    void job
      .then(
        () => read.refresh(),
        (cause) => setError({ cause }),
      )
      .finally(() => wait(false))
  }
  if (!access) return <LayerReadState {...read} />
  return (
    <>
      <div className="flex flex-wrap gap-1">
        {(['unread', 'sources', 'sharing'] as const).map((value) => (
          <Button
            key={value}
            type="button"
            size="sm"
            variant={value === page ? 'secondary' : 'quiet'}
            aria-pressed={page === value}
            disabled={disabled}
            onClick={() => {
              setPage(value)
              setError(undefined)
            }}
          >
            {t(`layerfs.${value}`)}
          </Button>
        ))}
      </div>
      {error && (
        <p className="text-meta text-warning" role="alert">
          {error}
        </p>
      )}
      {page === 'unread' &&
        (access.subscriptions.length ? (
          <LayerFeed
            sessionId={sessionId}
            grants={access.received}
            unread
            fork={enabled ? fork : undefined}
            disabled={disabled}
          />
        ) : (
          <p className="text-meta text-secondary">{t('layerfs.noneFollowed')}</p>
        ))}
      {page === 'sources' && (
        <>
          {!access.received.length && (
            <p className="text-meta text-secondary">{t('layerfs.noneShared')}</p>
          )}
          {access.received.map((grant) => (
            <SharedSource
              key={grant.id}
              disabled={disabled}
              grant={grant}
              subscription={access.subscriptions.find((s) => s.grantId === grant.id)}
              change={change}
              fork={enabled ? fork : undefined}
            />
          ))}
        </>
      )}
      {page === 'sharing' && (
        <>
          {access.issued.map((grant) => (
            <div key={grant.id} className="space-y-1 rounded-lg bg-card p-2 text-meta shadow-card">
              <div className="flex items-center justify-between gap-1">
                <LayerName id={grant.target} />
                <Button
                  type="button"
                  size="sm"
                  variant="quiet"
                  disabled={disabled}
                  onClick={() => change({ sessionId, revoke: grant.id })}
                >
                  {t('layerfs.revoke')}
                </Button>
              </div>
              <GrantSummary grant={grant} />
            </div>
          ))}
          {enabled && (
            <GrantEditor
              summary={summary}
              issued={access.issued}
              change={change}
              disabled={disabled}
            />
          )}
        </>
      )}
    </>
  )
}

function GrantSummary({ grant }: { grant: LayerGrant }) {
  const { t } = useTranslation('session')
  const request = useBotsStore((s) =>
    grant.requestId ? s.requestsById[grant.requestId]?.title : undefined,
  )
  return (
    <div className="text-meta wrap-anywhere text-secondary">
      {request && <p>{request}</p>}
      <p className="font-mono">{grant.paths.join(' · ')}</p>
      <p>
        {[
          grant.history ? t('layerfs.includingPast') : t('layerfs.futureOnly'),
          grant.details ? t('layerfs.readDiff') : t('layerfs.pathsOnly'),
          grant.fork && t('layerfs.allowFork'),
        ]
          .filter(Boolean)
          .join(' · ')}
      </p>
      <p>{t('layerfs.until', { date: fullTime(grant.expiresAt) })}</p>
    </div>
  )
}

function SharedSource({
  grant,
  subscription,
  change,
  disabled,
  fork,
}: {
  grant: LayerGrant
  subscription?: LayerSubscription
  change: Change
  disabled: boolean
  fork?: Fork
}) {
  const { t } = useTranslation('session')
  const [show, setShow] = useState(false)
  const [text, edit] = useState((subscription?.paths ?? grant.paths).join('\n'))
  const paths = splitPaths(text)
  return (
    <div className="space-y-2 rounded-lg bg-card p-2 shadow-card">
      <LayerName id={grant.source} />
      <GrantSummary grant={grant} />
      <Paths label={t('layerfs.followPaths')} value={text} edit={edit} />
      <div className="flex flex-wrap gap-1">
        <Button
          type="button"
          size="sm"
          variant="quiet"
          disabled={disabled || !paths.length}
          onClick={() => change({ grantId: grant.id, paths })}
        >
          {t(subscription ? 'layerfs.updateFollow' : 'layerfs.follow')}
        </Button>
        {subscription && (
          <Button
            type="button"
            size="sm"
            variant="quiet"
            disabled={disabled}
            onClick={() => change({ grantId: grant.id, paths: [] })}
          >
            {t('layerfs.stopFollow')}
          </Button>
        )}
        <Button
          type="button"
          size="sm"
          variant="quiet"
          aria-expanded={show}
          onClick={() => setShow(!show)}
        >
          {t('layerfs.inspect')}
        </Button>
      </div>
      {show && (
        <LayerFeed
          sessionId={grant.target}
          grantId={grant.id}
          grants={[grant]}
          disabled={disabled}
          fork={fork}
        />
      )}
    </div>
  )
}

function splitPaths(text: string) {
  return [...new Set(text.split('\n').filter(Boolean))]
}

function Paths({
  label,
  value,
  edit,
}: {
  label: string
  value: string
  edit: (value: string) => void
}) {
  const { t } = useTranslation('session')
  return (
    <label className="block space-y-1">
      <span className="text-meta text-secondary">{label}</span>
      <Textarea
        rows={2}
        className="max-h-32 min-h-12 font-mono text-meta"
        value={value}
        placeholder={t('layerfs.example')}
        onChange={(e) => edit(e.target.value)}
      />
    </label>
  )
}

function GrantEditor({
  summary,
  issued,
  change,
  disabled,
}: {
  summary: SessionSummary
  issued: LayerAccess['issued']
  change: Change
  disabled: boolean
}) {
  const { t } = useTranslation('session')
  const [key, choose] = useState('')
  const [duration, setDuration] = useState('1')
  const [text, edit] = useState('')
  const [details, allowDetails] = useState(false)
  const [fork, allowFork] = useState(false)
  const [history, allowPast] = useState(false)
  const paths = splitPaths(text)
  const hostId = sessionHost(summary.id)
  const sessions = useSessionsStore(
    useShallow((s) =>
      Object.values(s.byId).filter(
        (candidate) =>
          candidate.layerfs &&
          candidate.origin === 'user' &&
          candidate.id !== summary.id &&
          !candidate.archivedAt &&
          candidate.projectPath === summary.projectPath &&
          sessionHost(candidate.id) === hostId &&
          summary.layerfs?.gitBaseOid === candidate.layerfs.gitBaseOid,
      ),
    ),
  )
  const work = useBotsStore(
    useShallow((s) =>
      Object.values(s.requestsById).filter((r) => {
        const bot = s.byId[r.botId]
        if (
          !bot?.coordinationSupported ||
          !bot.coordination?.enabled ||
          r.source.kind !== 'main' ||
          !r.source.sessionId ||
          s.homes[bot.id] !== hostId ||
          r.source.hostId != null ||
          r.targetHostId !== hostId ||
          r.workspace ||
          r.extraFolder ||
          onHost(hostId, r.projectPath) !== summary.projectPath ||
          r.handedOff ||
          r.parentRequestId ||
          r.archivedAt !== null ||
          r.supersededBy ||
          r.status === 'cancelled' ||
          r.taskControl
        )
          return false
        const chat = botChatOfSession(bot, r.source.sessionId)
        return !!chat && chat.kind !== 'channel' && !chat.room && !chat.archived
      }),
    ),
  )
  const targets: Array<{ value: string; label: string; target: string; requestId?: string }> = [
    ...sessions.map((s) => ({
      value: s.id,
      target: s.id,
      label: `${s.title || t('layerfs.home')} · ${shortOid(s.id)}`,
    })),
    ...work.map((r) => ({
      value: 'work-' + r.id,
      requestId: r.id,
      target: r.source.sessionId!,
      label: `Bot · ${r.title} · ${shortOid(r.id)}`,
    })),
  ]
  const recipient = targets.find((r) => r.value === key)
  const replacing =
    recipient &&
    issued.some((g) => g.target === recipient.target && g.requestId === recipient.requestId)
  if (!targets.length) return <p className="text-meta text-secondary">{t('layerfs.noTarget')}</p>
  return (
    <div className="flex min-w-0 flex-col gap-2">
      <SettingSelect
        label={t('layerfs.recipient')}
        fullWidth
        value={key}
        options={targets}
        placeholder={t('layerfs.recipient')}
        onChange={(v) => {
          choose(v)
          allowDetails(false)
          allowFork(false)
          allowPast(false)
        }}
      />
      {recipient && (
        <>
          <Paths label={t('layerfs.sharePaths')} value={text} edit={edit} />
          <SettingSelect
            label={t('layerfs.limitTime')}
            value={duration}
            fullWidth
            options={['1', '24', '168'].map((value) => ({
              value,
              label: t('layerfs.hours', { count: Number(value) }),
            }))}
            onChange={setDuration}
          />
          <p className="text-meta text-secondary">
            {t(recipient.requestId ? 'layerfs.botHint' : 'layerfs.shareHint')}
          </p>
          <label className="flex items-center justify-between gap-2">
            {t('layerfs.includingPast')}
            <Switch checked={history} onCheckedChange={allowPast} />
          </label>
          {!recipient.requestId && (
            <>
              <label className="flex items-center justify-between gap-2">
                {t('layerfs.readDiff')}
                <Switch checked={details} onCheckedChange={allowDetails} />
              </label>
              <label className="flex items-center justify-between gap-2">
                {t('layerfs.allowFork')}
                <Switch checked={fork} onCheckedChange={allowFork} />
              </label>
              {fork && (
                <p role="status" className="text-meta text-warning">
                  {t('layerfs.wholeTree')}
                </p>
              )}
            </>
          )}
          {replacing && <p className="text-meta text-warning">{t('layerfs.replaceHint')}</p>}
          <Button
            type="button"
            size="sm"
            disabled={!paths.length || paths.length > 24 || disabled}
            onClick={() =>
              change({
                sessionId: summary.id,
                target: recipient.target,
                paths,
                durationMs: Number(duration) * 3_600_000,
                details,
                fork,
                history,
                ...(recipient.requestId ? { requestId: recipient.requestId } : {}),
              })
            }
          >
            {t(replacing ? 'layerfs.replace' : 'layerfs.share')}
          </Button>
        </>
      )}
    </div>
  )
}
