import { useCallback, useEffect, useEffectEvent, useRef, useState, type ReactNode } from 'react'
import { useTranslation } from 'react-i18next'
import type { SessionSummary } from '@shared/agent-host'
import {
  type LayerCheckpoint,
  type LayerGrant,
  type LayerDelivery,
  type LayerSummary,
} from '@shared/layerfs'
import { randomId } from '@shared/random-id'
import { Button } from '@renderer/components/ui/button'
import { Switch } from '@renderer/components/ui/switch'
import { CopyButton } from '@renderer/features/git/copy-button'
import { useHostLabel } from '@renderer/features/sidebar/host-label'
import { fullTime } from '@renderer/lib/format'
import { errorMessage, hostAt, sessionHost } from '@renderer/lib/host'
import {
  layerLabel,
  launchLayer,
  newIntent,
  prepareLayer,
  layerRoute,
} from '@renderer/lib/layer-launch'
import { isSavingOrPausing } from '@renderer/lib/session-folder'
import { refreshGitProject, setGitPaneTab } from '@renderer/stores/git'
import { useSessionsStore } from '@renderer/stores/sessions'
import { openNewSession, openSession, toggleSidePane } from '@renderer/stores/view'
import { chooseBase, setManualWhere } from '@renderer/stores/worktree-choice'
import { LayerView } from './layer-view'
import { useLayerSupport } from './new-session/use-layer-launch'
import { shortOid } from './worktree/worktree-icon'

const loadSharing = () => import('./layer-sharing')

type Page = 'home' | 'history' | 'delivery' | 'changes' | 'tools'

export default function Workspace({
  summary,
  state,
  onClose,
  initialPage,
  children,
}: {
  summary: SessionSummary
  state: LayerSummary
  onClose?: () => void
  initialPage?: 'changes'
  children?: ReactNode
}) {
  const { t } = useTranslation(['session', 'git'])
  const sessionId = summary.id
  const hostId = sessionHost(sessionId)
  const label = useHostLabel(hostId)
  const enabled = useLayerSupport(hostId)
  const [page, setPage] = useState<Page>(initialPage ?? 'home')
  const [issue, setError] = useState<{ cause: unknown }>()
  const error = issue ? errorMessage(issue.cause) : undefined
  const [pending, setPending] = useState(false)
  const [snapshot, setSnapshot] = useState<{ source: LayerSummary; value: LayerSummary }>()
  const layer = snapshot?.source === state ? snapshot.value : state
  const changing = isSavingOrPausing(layer)
  const busy = pending || changing
  const [history, setHistory] = useState<LayerCheckpoint[]>([])
  const [next, setNext] = useState<string>()
  const [preview, setPreview] = useState<
    LayerDelivery & { operationId: string; generation: number }
  >()
  const running = useRef(false)
  const revision = useRef(0)
  const select = useCallback(async <T,>(task: () => Promise<T>, success: (result: T) => void) => {
    if (running.current) return
    revision.current++
    running.current = true
    setPending(true)
    setError(undefined)
    try {
      success(await task())
    } catch (cause) {
      setError({ cause })
    } finally {
      running.current = false
      setPending(false)
    }
  }, [])
  const apply = (value: LayerSummary) => {
    setSnapshot({ source: state, value })
    if (value.phase === 'ready') refreshGitProject(value.cwd)
  }
  const refresh = () => void select(() => hostAt(hostId, 'layerfs.status', { sessionId }), apply)
  const opened = useEffectEvent((value: LayerSummary) => {
    if (value.generation === state.generation && !running.current)
      setSnapshot({ source: state, value })
  })
  useEffect(() => {
    let live = true
    // An explicit refresh or mutation can finish before the initial read comes back.
    const openedAt = revision.current
    void hostAt(hostId, 'layerfs.status', { sessionId }).then(
      (value) => {
        if (live && openedAt === revision.current) opened(value)
      },
      (cause) => {
        if (live && openedAt === revision.current && !running.current) setError({ cause })
      },
    )
    return () => {
      live = false
    }
  }, [hostId, sessionId, state.generation])
  const ready = layer.phase === 'ready'
  const generation = layer.generation
  const mutation = () => ({ generation, sessionId, operationId: randomId() })
  const title = t(`layerfs.${page}`)
  function back() {
    setPage('home')
    setError(undefined)
    setPreview(undefined)
  }
  function showDelivery() {
    void select(
      () => hostAt(hostId, 'layerfs.previewDelivery', { sessionId, generation }),
      (result) => {
        setPreview({ ...result, operationId: randomId(), generation })
        setPage('delivery')
      },
    )
  }
  function showHistory(before?: string) {
    void select(
      () => hostAt(hostId, 'layerfs.history', { sessionId, ...(before ? { before } : {}) }),
      (result) => {
        setHistory((prev) => (before ? [...prev, ...result.items] : result.items))
        setNext(result.next)
        setPage('history')
      },
    )
  }
  function fork(checkpoint: string, grant?: LayerGrant) {
    const route = layerRoute()
    const input = {
      ...newIntent(layer.gitBaseOid),
      sessionId: grant?.source ?? sessionId,
      ...(grant ? { grantId: grant.id } : {}),
      checkpoint,
      agentId: summary.agentId,
      projectPath: summary.projectPath,
    }
    void select(
      async () => {
        const cap = await hostAt(hostId, 'layerfs.capabilities', { protocol: 1, verify: true })
        route.check()
        if (!cap.verified || cap.reason)
          throw new Error(t(`layerfs.reason.${cap.reason ?? 'unverified'}`))
        return launchLayer(hostId, prepareLayer(hostId, input))
      },
      (created) => {
        if (!route.current()) return
        useSessionsStore.getState().upsert(created)
        onClose?.()
        openSession(created.id, created.projectPath, { created: true })
      },
    )
  }
  function changes() {
    if (layer.phase !== 'ready') return
    onClose?.()
    refreshGitProject(layer.cwd)
    setGitPaneTab(sessionId, 'changes')
    toggleSidePane(sessionId, 'git', true)
  }
  function review(branch: string) {
    onClose?.()
    const path = summary.projectPath
    refreshGitProject(path)
    chooseBase(path, branch)
    setManualWhere(path, 'worktree')
    openNewSession(path, summary.agentId, false, hostId)
  }
  const git = t(
    layer.gitDirty === true
      ? 'layerfs.gitDirty'
      : layer.gitDirty === false
        ? 'layerfs.gitClean'
        : 'layerfs.gitUnknown',
  )
  const badge = layerLabel(layer)
  const hint = error ?? (layer.reason ? t(`layerfs.reason.${layer.reason}`) : null)
  const notice = hint && (
    <p role="status" className="text-meta wrap-anywhere text-warning">
      {hint}
    </p>
  )
  const showActions = ready || changing
  return (
    <div
      className="flex max-h-[min(70dvh,var(--available-height,70dvh))] min-h-0 min-w-0 flex-col gap-2 text-small text-primary"
      data-slot="layerfs-panel"
      aria-busy={busy}
    >
      <div
        data-slot="layerfs-toolbar"
        className="flex min-h-(--control-height) shrink-0 items-center gap-1.5 px-3 pt-3"
      >
        {page !== 'home' && (
          <Button type="button" size="sm" variant="quiet" onClick={back} disabled={busy}>
            {t('layerfs.back')}
          </Button>
        )}
        <strong className="min-w-0 flex-1 truncate font-medium">{title}</strong>
        {(page === 'home' || page === 'delivery') && (
          <Button
            type="button"
            size="sm"
            variant="quiet"
            onClick={page === 'delivery' ? showDelivery : refresh}
            disabled={busy}
          >
            {t(busy ? 'layerfs.working' : 'layerfs.refresh')}
          </Button>
        )}
      </div>
      <div className="min-h-0 overflow-y-auto px-3 pb-3">
        <div className="flex flex-col gap-2">
          {(page !== 'home' || !showActions) && notice}
          {page === 'home' && (
            <>
              {layer.dispatchPending && (
                <div className="space-y-2 text-small">
                  <p>{t('layerfs.checkFirst')}</p>
                  <Button
                    type="button"
                    size="sm"
                    disabled={busy}
                    onClick={() =>
                      void select(() => hostAt(hostId, 'layerfs.reviewDispatch', mutation()), apply)
                    }
                  >
                    {t('layerfs.checkedFirst')}
                  </Button>
                </div>
              )}
              <p className="text-meta wrap-anywhere text-secondary">
                {label} · {t('layerfs.baseline')} <code>{shortOid(layer.gitBaseOid)}</code>
              </p>
              <div className="space-y-1 rounded-lg bg-card p-2.5 shadow-card">
                <p className="font-medium">{badge}</p>
                <p className="text-meta text-secondary">
                  {layer.savedAt ? fullTime(layer.savedAt) : t('layerfs.noSave')}
                </p>
                {showActions && (
                  <>
                    <div className="flex flex-wrap gap-1">
                      <Button
                        type="button"
                        size="sm"
                        disabled={busy || !layer.checkpoint}
                        focusableWhenDisabled={busy}
                        className="aria-disabled:opacity-40"
                        onClick={() =>
                          void select(
                            () =>
                              hostAt(hostId, 'layerfs.save', {
                                ...mutation(),
                                expectedCommit: layer.checkpoint!,
                              }),
                            apply,
                          )
                        }
                      >
                        {t('layerfs.save')}
                      </Button>
                      <Button
                        type="button"
                        size="sm"
                        variant="quiet"
                        disabled={busy}
                        focusableWhenDisabled={busy}
                        className="aria-disabled:opacity-40"
                        onClick={() =>
                          void select(() => hostAt(hostId, 'layerfs.suspend', mutation()), apply)
                        }
                      >
                        {t('layerfs.pause')}
                      </Button>
                    </div>
                    <label className="flex items-center justify-between gap-2 py-1">
                      {t('layerfs.auto')}
                      <Switch
                        checked={!!layer.autoSave}
                        disabled={busy || (!enabled && !layer.autoSave)}
                        onCheckedChange={(checked) =>
                          void select(
                            () =>
                              hostAt(hostId, 'layerfs.autoSave', {
                                ...mutation(),
                                enabled: checked,
                              }),
                            apply,
                          )
                        }
                      />
                    </label>
                  </>
                )}
                {layer.phase === 'suspended' && (
                  <Button
                    type="button"
                    size="sm"
                    disabled={busy}
                    onClick={() =>
                      void select(() => hostAt(hostId, 'layerfs.resume', mutation()), apply)
                    }
                  >
                    {t('layerfs.resume')}
                  </Button>
                )}
                {showActions && notice}
                <p className="text-meta text-secondary">{t('layerfs.saveHint')}</p>
              </div>
              <div className="space-y-1 rounded-lg bg-card p-2.5 shadow-card">
                <p className="font-medium">{git}</p>
                <div className="flex min-w-0 items-center gap-1 text-meta text-secondary">
                  <code className="min-w-0 truncate" title={layer.gitBranch}>
                    {layer.gitBranch}
                  </code>
                  <CopyButton text={layer.gitBranch} label={t('git:pane.copyBranch')} />
                  {layer.gitHead && (
                    <code className="ml-auto shrink-0">{shortOid(layer.gitHead)}</code>
                  )}
                </div>
                {showActions && (
                  <div className="flex flex-wrap gap-1">
                    <Button
                      type="button"
                      size="sm"
                      variant="quiet"
                      disabled={busy}
                      onClick={changes}
                    >
                      {t('layerfs.current')}
                    </Button>
                    <Button
                      type="button"
                      size="sm"
                      variant="quiet"
                      disabled={busy}
                      onClick={showDelivery}
                    >
                      {t('layerfs.delivery')}
                    </Button>
                  </div>
                )}
                {layer.gitDirty === true && (
                  <p className="text-meta text-secondary">{t('layerfs.commitFirst')}</p>
                )}
                {layer.deliveredBranch && (
                  <>
                    <p className="text-meta wrap-anywhere text-secondary">
                      {t('layerfs.brought', { branch: layer.deliveredBranch })}
                    </p>
                    <Button
                      type="button"
                      variant="quiet"
                      size="sm"
                      disabled={busy}
                      onClick={() => review(layer.deliveredBranch!)}
                    >
                      {t('layerfs.useBranch')}
                    </Button>
                  </>
                )}
              </div>
              <div className="flex flex-wrap gap-1">
                <Button
                  type="button"
                  size="sm"
                  variant="quiet"
                  disabled={busy}
                  onClick={() => showHistory()}
                >
                  {t('layerfs.history')}
                </Button>
                <Button
                  type="button"
                  size="sm"
                  variant="quiet"
                  disabled={busy}
                  onClick={() => setPage('changes')}
                >
                  {t('layerfs.changes')}
                </Button>
                {(children || changing) && (
                  <Button
                    type="button"
                    size="sm"
                    variant="quiet"
                    disabled={busy}
                    onClick={() => setPage('tools')}
                  >
                    {t('layerfs.tools')}
                  </Button>
                )}
              </div>
            </>
          )}
          {page === 'changes' && (
            <LayerView load={loadSharing}>
              {(Sharing) => <Sharing summary={summary} enabled={enabled} busy={busy} fork={fork} />}
            </LayerView>
          )}
          {page === 'tools' && children}
          {page === 'history' && (
            <>
              <p className="text-meta text-secondary">{t('layerfs.forkHint')}</p>
              {!history.length && <p>{t('layerfs.noSave')}</p>}
              {history.map((row) => (
                <div
                  key={row.commit}
                  className="flex flex-wrap items-center justify-between gap-1 rounded-lg bg-card p-2 shadow-card"
                >
                  <div>
                    <p>{fullTime(row.savedAt)}</p>
                    <code className="text-meta text-secondary">
                      Git {shortOid(row.gitHead)} · {shortOid(row.commit)}
                    </code>
                  </div>
                  {enabled && (
                    <Button
                      type="button"
                      variant="quiet"
                      size="sm"
                      disabled={busy}
                      onClick={() => fork(row.commit)}
                    >
                      {t('layerfs.fork')}
                    </Button>
                  )}
                </div>
              ))}
              {next && (
                <Button
                  type="button"
                  variant="quiet"
                  size="sm"
                  onClick={() => showHistory(next)}
                  disabled={busy}
                >
                  {t('layerfs.older')}
                </Button>
              )}
            </>
          )}
          {page === 'delivery' && preview && (
            <>
              <code className="wrap-anywhere">
                {preview.sourceBranch && <>{preview.sourceBranch} · </>}
                <span title={preview.base}>{shortOid(preview.base)}</span> →{' '}
                <span title={preview.tip}>{shortOid(preview.tip)}</span>
              </code>
              <p className="text-meta wrap-anywhere text-secondary">
                {t('layerfs.review', { branch: preview.branch })}
              </p>
              {preview.diverged && (
                <p className="text-meta text-warning">
                  {t('layerfs.diverged', { oid: shortOid(preview.sourceHead) })}
                </p>
              )}
              <p className="font-medium">
                {t('layerfs.committed', { count: preview.files.length })}
              </p>
              <ul className="max-h-56 shrink-0 overflow-y-auto">
                {preview.files.map((file) => (
                  <li key={file.path} className="flex gap-1.5 py-0.5 text-meta">
                    <span className="shrink-0 text-secondary">
                      {t(`layerfs.change.${file.change}`)}
                    </span>
                    <code className="min-w-0 wrap-anywhere">{file.path}</code>
                  </li>
                ))}
              </ul>
              <Button
                type="button"
                size="sm"
                disabled={busy || !ready || preview.generation !== generation}
                onClick={() =>
                  void select(
                    () =>
                      hostAt(hostId, 'layerfs.deliver', {
                        sessionId,
                        generation: preview.generation,
                        operationId: preview.operationId,
                        token: preview.token,
                      }),
                    (result) => {
                      apply(result)
                      refreshGitProject(summary.projectPath)
                      back()
                    },
                  )
                }
              >
                {t('layerfs.confirm')}
              </Button>
            </>
          )}
        </div>
      </div>
    </div>
  )
}
