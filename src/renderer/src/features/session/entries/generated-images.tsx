// Adapted from https://github.com/KettuAI/Kettu/blob/v0.1.110/src/renderer/src/features/session/entries/generated-images.tsx
import { memo, useMemo, useState } from 'react'
import { useTranslation } from 'react-i18next'
import { Skeleton } from '@renderer/components/ui/skeleton'
import { revealMessage } from '@renderer/stores/reveal'
import { CarriedImage } from '../media/carried-image'
import { allFailed, drawnLayout, DRAWN_WIDTH } from './drawn-rows'
import { EntryIdContext, SessionIdContext } from '../media/grants'
import { LocalMedia } from '../media/local-media'
import type { GeneratedPicture } from './row-pictures'

const MAX_OPENED = 500
// The runs whose pictures all show, which stay so when the thread scrolls back to them.
const openedRuns = new Set<string>()

function rememberOpened(key: string, all: boolean): void {
  openedRuns.delete(key)
  if (all) openedRuns.add(key)
  if (openedRuns.size > MAX_OPENED) openedRuns.delete(openedRuns.values().next().value!)
}

function failure(reason = '') {
  if (/safety system|content[ _-]?(?:policy|filter)|moderation/i.test(reason))
    return 'drawing.refused'
  if (/timeout|time[ds]? out|ETIMEDOUT|deadline exceeded|超时/i.test(reason))
    return 'drawing.timedOut'
  if (
    /network|unreachable|connection|EOF|broken pipe|ECONN[A-Z]+|ENOTFOUND|EAI_AGAIN|socket hang up|fetch failed|网络|连接失败/i.test(
      reason,
    )
  )
    return 'drawing.network'
  if (/out of credits|insufficient credits|余额不足/i.test(reason)) return 'drawing.credits'
  return 'drawing.failed'
}

function OrderBadge({ order }: { order: number }) {
  return (
    <span
      aria-hidden
      className="pointer-events-none absolute top-1.5 left-1.5 flex h-5 items-center rounded-md bg-(--media-badge) px-1.5 text-count text-(color:--media-foreground) tabular select-none"
    >
      #{order}
    </span>
  )
}

/** Keep the result outside the tool disclosure so even a collapsed turn shows the whole picture. */
export const GeneratedImageGallery = memo(function GeneratedImageGallery({
  sessionId,
  pictures,
}: {
  sessionId: string
  pictures: readonly GeneratedPicture[]
}) {
  const { t } = useTranslation('session')
  const runKey = `${sessionId}\0${pictures[0]?.entryId ?? ''}`
  const [expanded, setExpanded] = useState(() => openedRuns.has(runKey))
  const [sizes, setSizes] = useState<ReadonlyMap<string, number>>(() => new Map())
  const { rows, folds, more } = useMemo(
    () => drawnLayout(pictures, expanded, (p) => sizes.get(p.key)),
    [pictures, expanded, sizes],
  )
  if (!pictures.length) return null
  const single = pictures.length === 1
  const failedRun = !single && allFailed(pictures)
  const showAll = (next: boolean) => {
    rememberOpened(runKey, next)
    setExpanded(next)
  }
  const last = more > 0 ? rows.at(-1)?.tiles.at(-1)?.tile.key : null
  const place = (picture: GeneratedPicture, index: number, height: number) => {
    if (picture.kind === 'placeholder') {
      const { drawing } = picture
      if (drawing.state === 'failed') {
        const label = failedRun
          ? t('drawing.none', { count: pictures.length })
          : t(failure(drawing.reason))
        return (
          <button
            key={picture.key}
            type="button"
            title={label}
            className="ks-gen-failure focus-ring flex size-full min-w-0 overflow-hidden flex-col items-center justify-center rounded-code bg-muted p-2 text-center text-xs text-muted-foreground hover:text-foreground"
            onClick={() => revealMessage({ sessionId, entryId: picture.entryId, pos: null })}
          >
            <span>{label}</span>
            <span className="text-hint underline underline-offset-2">{t('drawing.details')}</span>
          </button>
        )
      }
      return (
        <div
          key={picture.key}
          className="relative size-full min-w-0 overflow-hidden rounded-code"
          role="status"
          aria-label={t('drawing.making')}
          title={drawing.prompt}
        >
          <Skeleton className="absolute inset-0 size-full rounded-none" />
        </div>
      )
    }
    const badge = single ? undefined : <OrderBadge order={index + 1} />
    const name = single ? '' : `#${index + 1}`
    if (picture.kind === 'ref') {
      return (
        <CarriedImage
          key={picture.key}
          sessionId={sessionId}
          entryId={picture.entryId}
          index={picture.index}
          image={picture.image}
          buttonClassName="size-full bg-muted"
          className="size-full object-contain"
          badge={badge}
          ariaLabel={t('media.openImage', { name }).trim()}
        />
      )
    }
    return (
      <div key={picture.key} className="ks-gen-local relative size-full min-w-0">
        <SessionIdContext value={sessionId}>
          <EntryIdContext value={picture.entryId}>
            <LocalMedia
              path={picture.path}
              origin="tool"
              alt={name}
              imageHeight={Math.ceil(height)}
            />
          </EntryIdContext>
        </SessionIdContext>
        {badge}
      </div>
    )
  }
  return (
    <div className="ks-gen-gallery mt-2 min-w-0 w-full" style={{ maxWidth: DRAWN_WIDTH }}>
      {rows.map((row) => (
        <div
          key={row.tiles[0]!.tile.key}
          className="ks-gen-row"
          style={{ width: `${row.width * 100}%` }}
        >
          {row.tiles.map(({ tile, ratio, index }) => (
            <div
              key={tile.key}
              className="ks-gen-tile"
              style={{ flexGrow: ratio, aspectRatio: ratio }}
              onLoadCapture={(event) => {
                const image = event.target
                if (
                  !(image instanceof HTMLImageElement) ||
                  !image.naturalWidth ||
                  !image.naturalHeight
                )
                  return
                const value = image.naturalWidth / image.naturalHeight
                setSizes((prev) =>
                  prev.get(tile.key) === value ? prev : new Map(prev).set(tile.key, value),
                )
              }}
            >
              <div className="size-full" inert={tile.key === last}>
                {place(tile, index, row.height)}
              </div>
              {tile.key === last && (
                <button
                  type="button"
                  className="ks-gen-more focus-ring tabular"
                  aria-label={t('drawing.showAll', { count: pictures.length })}
                  onClick={() => showAll(true)}
                >
                  +{more}
                </button>
              )}
            </div>
          ))}
        </div>
      ))}
      {folds && expanded && (
        <button
          type="button"
          className="focus-ring text-xs text-muted-foreground hover:text-foreground justify-self-start"
          onClick={() => showAll(false)}
        >
          {t('clamp.less')}
        </button>
      )}
    </div>
  )
})
