import { useState } from 'react'
import { useTranslation } from 'react-i18next'
import { botMaterialKey, type BotMaterial, type BotResultBatch } from '@shared/bot-delivery'
import type { BotRequest } from '@shared/bots'
import { fullTime, monthDayTime } from '@renderer/lib/format'
import {
  artifactHost,
  botHost,
  errorMessage,
  hintArtifactHost,
  hostAt,
  sessionHost,
} from '@renderer/lib/host'
import { onHost } from '@renderer/lib/host-paths'
import { setViewerState } from '@renderer/stores/artifact-viewer'
import { setBotPanelOverlay } from '@renderer/stores/bot-panel'
import { useBotsStore } from '@renderer/stores/bots'
import { openFile } from '@renderer/stores/files'
import { useResolvedHostLabel } from '@renderer/stores/hosts'
import { openArtifact, openSession } from '@renderer/stores/view'

export function BotResultMetadata({ request }: { request: BotRequest }) {
  const { t } = useTranslation('bots')
  const result = request.delivery?.results?.[0]
  const at = result?.reportedAt ?? request.endedAt ?? request.updatedAt
  const review = request.acceptance
  const version = review?.proof?.version
  const home = useBotsStore((s) => s.homes[request.botId] ?? null)
  const host = useResolvedHostLabel(request.targetHostId, request.targetHostName, home)
  return (
    <span className="flex min-w-0 flex-wrap items-baseline gap-x-2 text-caption text-secondary">
      <span className="max-w-full truncate">
        {request.workspace ? t('workbench.space') : request.projectName}
      </span>
      <time dateTime={new Date(at).toISOString()} title={fullTime(at)}>
        {monthDayTime(at)}
      </time>
      {review && <span>{t('review.revision', { revision: review.revision })}</span>}
      {result && (
        <span>
          {host} · {t('results.version', { revision: result.revision })}
        </span>
      )}
      {version && (
        <span className="max-w-full truncate font-mono" title={version}>
          {version}
        </span>
      )}
    </span>
  )
}

function Material({
  request,
  batch,
  material,
}: {
  request: BotRequest
  batch: BotResultBatch
  material: BotMaterial
}) {
  const { t } = useTranslation('bots')
  const [pending, setPending] = useState(false)
  const [state, setState] = useState(material.state)
  const [error, setError] = useState('')
  const name =
    material.kind === 'file'
      ? material.path
      : t('results.artifactVersion', {
          title: material.title ?? material.id,
          version: material.version,
        })
  async function open() {
    if (pending) return
    setPending(true)
    setError('')
    try {
      const home = useBotsStore.getState().homes[request.botId] ?? botHost(request.botId)
      const checked = await hostAt(home, 'bots.reviewWork', {
        botId: request.botId,
        action: { kind: 'result', requestId: request.id, revision: batch.revision },
      })
      const result = checked.delivery?.results?.find((entry) => entry.revision === batch.revision)
      const current = result?.materials.find(
        (entry) => botMaterialKey(entry) === botMaterialKey(material),
      )
      if (
        !result ||
        !current ||
        checked.id !== request.id ||
        checked.botId !== request.botId ||
        checked.targetHostId !== request.targetHostId ||
        checked.sessionId !== batch.sessionId ||
        result.requestId !== request.id ||
        result.reportedAt !== batch.reportedAt ||
        current.fingerprint !== material.fingerprint
      ) {
        setState('unverified')
        return
      }
      setState(current.state)
      if (current.state !== 'available') return
      const host = checked.targetHostId ?? home
      if (current.kind === 'artifact') {
        hintArtifactHost(current.id, host)
        if (artifactHost(current.id) !== host) throw new Error(t('review.unavailable'))
        setBotPanelOverlay(request.botId, false)
        setViewerState(current.id, { version: current.version })
        openArtifact(current.id)
      } else {
        const knownHost = sessionHost(result.sessionId)
        if (knownHost && knownHost !== host) throw new Error(t('review.unavailable'))
        const project = onHost(host, result.project)
        setBotPanelOverlay(request.botId, false)
        openSession(result.sessionId, project)
        openFile(project, current.path, null, {
          preview: true,
          root: onHost(host, result.root),
          expectedVersion: current.fingerprint,
        })
      }
    } catch (cause) {
      setError(errorMessage(cause))
    } finally {
      setPending(false)
    }
  }
  return (
    <div className="min-w-0">
      {material.fingerprint ? (
        <button
          type="button"
          title={name}
          disabled={pending}
          onClick={() => void open()}
          className="max-w-full truncate rounded-sm text-left text-small underline decoration-border underline-offset-2 focus-ring disabled:opacity-60"
        >
          {name}
        </button>
      ) : (
        <span className="block truncate text-small" title={name}>
          {name}
        </span>
      )}
      {state !== 'available' && (
        <p className="text-caption text-warning">{t(`results.availability.${state}`)}</p>
      )}
      {error && (
        <p role="alert" className="text-caption text-danger wrap-anywhere">
          {error}
        </p>
      )}
    </div>
  )
}

function ReportedChecks({ batch }: { batch: BotResultBatch }) {
  const { t } = useTranslation('bots')
  if (!batch.checks.length) return null
  return (
    <details className="text-caption text-secondary">
      <summary className="cursor-pointer focus-ring">{t('results.reportedChecks')}</summary>
      <ul className="mt-1 grid gap-0.5">
        {batch.checks.map((check, index) => (
          <li key={`${check.name}:${index}`}>
            {check.name} · {t(`review.outcomes.${check.ok ? 'passed' : 'failed'}`)}
          </li>
        ))}
      </ul>
    </details>
  )
}

export function BotResultMaterials({
  request,
  compact = false,
}: {
  request: BotRequest
  compact?: boolean
}) {
  const { t } = useTranslation('bots')
  const batches = request.delivery?.results ?? []
  const latest = batches[0]
  if (!latest) return null
  const render = (batch: BotResultBatch, role: BotMaterial['role']) => {
    const materials = batch.materials.filter((material) => material.role === role)
    if (!materials.length) return null
    return (
      <div key={role} className="grid min-w-0 gap-0.5">
        {!compact && <p className="text-caption text-secondary">{t(`results.roles.${role}`)}</p>}
        {(compact ? materials.slice(0, 2) : materials).map((material) => (
          <Material
            key={`${batch.revision}:${botMaterialKey(material)}`}
            request={request}
            batch={batch}
            material={material}
          />
        ))}
      </div>
    )
  }
  const location = latest.worktree ? t('results.worktree', { branch: latest.worktree }) : null
  return (
    <div className="grid min-w-0 gap-1">
      {!compact && <BotResultMetadata request={request} />}
      {render(latest, 'final')}
      {location && (
        <p className="text-caption text-secondary wrap-anywhere" title={latest.root}>
          {location}
        </p>
      )}
      {!compact && (
        <>
          {render(latest, 'evidence')}
          {render(latest, 'process')}
          <ReportedChecks batch={latest} />
          {batches.slice(1).map((batch) => (
            <details key={batch.revision}>
              <summary className="cursor-pointer rounded-sm text-secondary focus-ring">
                {t('results.version', { revision: batch.revision })} ·{' '}
                {monthDayTime(batch.reportedAt)}
              </summary>
              {(['final', 'evidence', 'process'] as const).map((role) => render(batch, role))}
              <ReportedChecks batch={batch} />
            </details>
          ))}
        </>
      )}
    </div>
  )
}
