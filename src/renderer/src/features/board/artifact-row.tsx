import { memo } from 'react'
import { ShapesIcon } from '@hugeicons/core-free-icons'
import { useTranslation } from 'react-i18next'
import { KIND_ICON } from '@renderer/features/artifacts/kinds'
import { artifactKind } from '@renderer/features/artifacts/model'
import { PaneIcon } from '@renderer/features/shell/panel-button'
import { useArtifactsStore } from '@renderer/stores/artifacts'
import { openArtifactTab } from '@renderer/stores/view'
import type { BoardArtifact } from './board-model'
import { Ago } from './row-parts'

/** An artifact the session wrote. A click shows it beside the thread, as its card there does. */
export const ArtifactRow = memo(function ArtifactRow({
  sessionId,
  artifact,
}: {
  sessionId: string
  artifact: BoardArtifact
}) {
  const { t } = useTranslation('board')
  const { artifactId } = artifact
  const summary = useArtifactsStore((s) => s.list?.find((a) => a.id === artifactId) ?? null)
  const kind = summary ? artifactKind(summary) : null
  const title = summary?.title ?? artifact.title
  const version = summary?.version ?? artifact.version

  return (
    <button
      type="button"
      className="kb-art"
      aria-label={t('actions.openTitle', { title })}
      onClick={() => openArtifactTab(sessionId, artifactId, { preview: true, fromPanel: true })}
      onDoubleClick={() => openArtifactTab(sessionId, artifactId, { fromPanel: true })}
    >
      <span className="kb-mark" data-kind={kind ?? undefined}>
        <PaneIcon icon={kind ? KIND_ICON[kind] : ShapesIcon} size={14} />
      </span>
      <span className="kb-art__name">{title}</span>
      <span className="kb-art__meta">
        {version !== null && t('artifact.version', { version })}
        {version !== null && summary && ' · '}
        {summary && <Ago at={summary.updatedAt} />}
      </span>
    </button>
  )
})
