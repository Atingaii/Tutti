import { useState } from 'react'
import { useTranslation } from 'react-i18next'
import type { LayerChange, LayerEvent, LayerGrant, LayerQuery } from '@shared/layerfs'
import { Button } from '@renderer/components/ui/button'
import { Input } from '@renderer/components/ui/input'
import { Skeleton } from '@renderer/components/ui/skeleton'
import { fullTime } from '@renderer/lib/format'
import { errorMessage, hostAt, sessionHost } from '@renderer/lib/host'
import { useSessionsStore } from '@renderer/stores/sessions'
import { Diff } from './markdown'
import { useLayerRead } from './use-layer-read'
import { shortOid } from './worktree/worktree-icon'

type Fork = (checkpoint: string, grant: LayerGrant) => void

export function LayerReadState({
  error,
  away,
  refresh,
}: {
  error?: string
  away: boolean
  refresh: () => void
}) {
  const { t } = useTranslation('session')
  if (!error && !away) return <Skeleton className="h-12 w-full" />
  return (
    <div className="flex flex-wrap items-center gap-1 text-meta text-warning" role="status">
      <span className="min-w-0 flex-1 wrap-anywhere">{error ?? t('layerfs.offline')}</span>
      {!away && (
        <Button type="button" variant="quiet" size="sm" onClick={refresh}>
          {t('layerfs.refresh')}
        </Button>
      )}
    </div>
  )
}

export function LayerName({ id }: { id: string }) {
  const name = useSessionsStore((s) => s.byId[id]?.title)
  return <span className="min-w-0 wrap-anywhere">{name || shortOid(id)}</span>
}

export function LayerFeed({
  sessionId,
  grants,
  grantId,
  unread,
  fork,
  disabled,
}: {
  sessionId: string
  grants: LayerGrant[]
  grantId?: string
  unread?: boolean
  fork?: Fork
  disabled?: boolean
}) {
  const { t } = useTranslation('session')
  const [text, setText] = useState('')
  const [path, setPath] = useState('')
  const [pages, setPages] = useState<string[]>([])
  const cursor = pages.at(-1)
  const params: LayerQuery = {
    sessionId,
    ...(grantId ? { grantId } : {}),
    ...(unread ? { unread: true } : {}),
    ...(path ? { paths: [path] } : {}),
    ...(cursor ? { cursor } : {}),
  }
  const read = useLayerRead(sessionId, JSON.stringify(params), () =>
    hostAt(sessionHost(sessionId), 'layerfs.query', params),
  )
  const page = read.data
  const [marking, mark] = useState(false)
  const [issue, fail] = useState<{ cause: unknown }>()
  const error = issue ? errorMessage(issue.cause) : undefined
  function restart() {
    setPages([])
    fail(undefined)
    read.refresh()
  }
  async function acknowledge(watermark: string) {
    if (marking) return
    mark(true)
    fail(undefined)
    try {
      await hostAt(sessionHost(sessionId), 'layerfs.ack', { sessionId, watermark })
      setPages([])
      read.refresh()
    } catch (cause) {
      fail({ cause })
    } finally {
      mark(false)
    }
  }
  return (
    <div className="flex min-w-0 flex-col gap-2" data-slot="layerfs-events">
      {!unread && (
        <div className="flex items-center gap-1">
          <Input
            value={text}
            aria-label={t('layerfs.find')}
            placeholder={t('layerfs.example')}
            onChange={(e) => setText(e.target.value)}
          />
          <Button
            type="button"
            size="sm"
            variant="quiet"
            onClick={() => {
              setPages([])
              setPath(text)
              read.refresh()
            }}
          >
            {t('layerfs.find')}
          </Button>
        </div>
      )}
      {!page ? (
        <LayerReadState {...read} refresh={restart} />
      ) : (
        <>
          {!page.events.length && page.complete && (
            <p className="text-meta text-secondary">
              {t(unread ? 'layerfs.caughtUp' : 'layerfs.noChanges')}
            </p>
          )}
          {page.events.map((event) => {
            const grant = grants.find((g) => g.id === event.grantId)
            return grant ? (
              <EventRow
                key={event.eventId + page.watermark}
                sessionId={sessionId}
                event={event}
                grant={grant}
                fork={fork}
                disabled={disabled}
              />
            ) : null
          })}
          {!page.complete && !page.next && (
            <div className="flex flex-wrap items-center gap-1 text-meta text-warning" role="status">
              <span>{t('layerfs.reason.history')}</span>
              <Button type="button" variant="quiet" size="sm" onClick={restart}>
                {t('layerfs.refresh')}
              </Button>
            </div>
          )}
        </>
      )}
      {error && (
        <p role="alert" className="text-meta text-warning">
          {error}
        </p>
      )}
      <div className="flex flex-wrap items-center gap-1">
        {!!pages.length && (
          <Button
            type="button"
            size="sm"
            variant="quiet"
            onClick={() => setPages((prev) => prev.slice(0, -1))}
          >
            {t('layerfs.previous')}
          </Button>
        )}
        {page?.next && (
          <Button
            type="button"
            size="sm"
            variant="quiet"
            onClick={() => setPages([...pages, page.next!])}
          >
            {t('layerfs.more')}
          </Button>
        )}
        {unread && page?.complete && !!page.events.length && (
          <Button
            type="button"
            size="sm"
            variant="quiet"
            disabled={marking}
            onClick={() => void acknowledge(page.watermark)}
          >
            {t('layerfs.ack')}
          </Button>
        )}
      </div>
    </div>
  )
}

type Entry = { sessionId: string; event: LayerEvent }
function EventRow({
  sessionId,
  event,
  grant,
  fork,
  disabled,
}: Entry & { grant: LayerGrant; fork?: Fork; disabled?: boolean }) {
  const { t } = useTranslation('session')
  const [selected, select] = useState<string>()
  const [compare, toggle] = useState(false)
  return (
    <div className="space-y-1 rounded-lg bg-card p-2 text-meta shadow-card">
      <div className="flex flex-wrap items-center justify-between gap-1">
        <LayerName id={event.sessionId} />
        <span className="text-secondary">{fullTime(event.savedAt)}</span>
      </div>
      <div className="flex flex-wrap items-center gap-1 text-secondary">
        <code title={event.parent}>{shortOid(event.parent)}</code>→
        <code title={event.commit}>{shortOid(event.commit)}</code>·{' '}
        {t(`layerfs.credit.${event.attribution}`)}
      </div>
      <PathList
        paths={event.paths}
        open={grant.details ? (path) => select(path === selected ? undefined : path) : undefined}
        selected={selected}
      />
      {!event.complete && <span className="text-secondary">{t('layerfs.partial')}</span>}
      {selected && grant.details && (
        <FileChange sessionId={sessionId} event={event} path={selected} />
      )}
      {!grant.requestId && (
        <div className="flex flex-wrap items-center gap-1">
          <Button
            type="button"
            variant="quiet"
            size="sm"
            aria-expanded={compare}
            onClick={() => toggle(!compare)}
          >
            {t('layerfs.compare')}
          </Button>
          {grant.fork && fork && (
            <Button
              type="button"
              variant="quiet"
              size="sm"
              onClick={() => fork(event.commit, grant)}
              disabled={disabled}
            >
              {t('layerfs.fork')}
            </Button>
          )}
        </div>
      )}
      {compare && <SavedComparison event={event} sessionId={sessionId} />}
    </div>
  )
}

function PathList({
  paths,
  open,
  selected,
}: {
  paths: LayerChange[]
  open?: (path: string) => void
  selected?: string
}) {
  const { t } = useTranslation('session')
  return (
    <ul className="max-h-48 overflow-y-auto">
      {paths.map(({ path, change }) => (
        <li key={path} className="flex gap-1 py-0.5">
          <span className="shrink-0 text-secondary">{t(`layerfs.change.${change}`)}</span>
          {open ? (
            <button
              type="button"
              onClick={() => open(path)}
              aria-expanded={selected === path}
              className="min-w-0 text-left font-mono wrap-anywhere hover:underline focus-visible:underline"
            >
              {path}
            </button>
          ) : (
            <code className="min-w-0 wrap-anywhere">{path}</code>
          )}
        </li>
      ))}
    </ul>
  )
}

function SavedComparison({ event, sessionId }: Entry) {
  const { t } = useTranslation('session')
  const { eventId, grantId } = event
  const read = useLayerRead(sessionId, eventId, () =>
    hostAt(sessionHost(sessionId), 'layerfs.compare', { sessionId, eventId, grantId }),
  )
  const data = read.data
  if (!data) return <LayerReadState {...read} />
  return (
    <div>
      <p className="text-secondary">
        {t('layerfs.savedOnly', { target: shortOid(data.target), source: shortOid(data.source) })}
      </p>
      {data.paths.length ? <PathList paths={data.paths} /> : <p>{t('layerfs.noChanges')}</p>}
      {!data.complete && <p>{t('layerfs.partial')}</p>}
    </div>
  )
}

function FileChange({ event, sessionId, path }: Entry & { path: string }) {
  const { t } = useTranslation('session')
  const { eventId, grantId } = event
  const read = useLayerRead(sessionId, JSON.stringify([eventId, path]), () =>
    hostAt(sessionHost(sessionId), 'layerfs.file', { sessionId, eventId, grantId, path }),
  )
  const file = read.data
  if (!file) return <LayerReadState {...read} />
  if (file.summaryOnly) return <p>{t('layerfs.summaryOnly')}</p>
  return (
    <div className="max-h-72 max-w-full overflow-auto">
      <p className="font-mono wrap-anywhere">{file.path}</p>
      <Diff path={path} oldText={file.before} newText={file.after ?? ''} layout="unified" />
      {!!file.revisions?.length && (
        <details className="text-secondary">
          <summary className="cursor-pointer">{t('layerfs.fileHistory')}</summary>
          <ol>
            {file.revisions.map((commit) => (
              <li key={commit}>
                <code title={commit}>{shortOid(commit)}</code>
              </li>
            ))}
          </ol>
        </details>
      )}
      {!!file.origins?.length && (
        <details className="text-secondary">
          <summary className="cursor-pointer">{t('layerfs.lines')}</summary>
          <ol>
            {file.origins.map((o) => (
              <li key={o.start}>
                {o.start}–{o.end} · <code title={o.commit}>{shortOid(o.commit)}</code>
              </li>
            ))}
          </ol>
        </details>
      )}
    </div>
  )
}
