// Adapted from https://github.com/KettuAI/Kettu/blob/v0.1.109/src/renderer/src/features/session/entries/generated-images.tsx
import { memo, useEffect, useRef, useState } from 'react'
import { useTranslation } from 'react-i18next'
import { Skeleton } from '@renderer/components/ui/skeleton'
import { revealMessage } from '@renderer/stores/reveal'
import { CarriedImage } from '../media/carried-image'
import { MEDIA_MAX_WIDTH } from '../media/frame'
import { EntryIdContext, SessionIdContext } from '../media/grants'
import { LocalMedia } from '../media/local-media'
import type { GeneratedPicture } from './row-pictures'

const SINGLE_HEIGHT = 270
const SINGLE_WIDTH = 480
const TILE_HEIGHT = 112

function failure(reason = '') {
  if (/timeout|time[ds]? out|超时/i.test(reason)) return 'drawing.timedOut'
  if (/network|unreachable|connection|网络|连接失败/i.test(reason)) return 'drawing.network'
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
  const wrap = useRef<HTMLDivElement>(null)
  const [expanded, setExpanded] = useState(false)
  const [wide, setWide] = useState(false)
  const mayFold = pictures.length > 4
  useEffect(() => {
    if (!mayFold || !wrap.current) return
    const observer = new ResizeObserver(([box]) => {
      if (box) setWide(box.contentRect.width >= 416)
    })
    observer.observe(wrap.current)
    return () => observer.disconnect()
  }, [mayFold])
  if (!pictures.length) return null
  const single = pictures.length === 1
  const failedRun =
    !single && pictures.every((p) => p.kind === 'placeholder' && p.drawing.state === 'failed')
  const waiting =
    !single && pictures.every((p) => p.kind === 'placeholder' && p.drawing.state === 'drawing')
  const limit = wide ? 8 : 4
  const fold = !failedRun && pictures.length > limit
  const tiles = failedRun
    ? pictures.slice(0, 1)
    : fold && !expanded
      ? pictures.slice(0, limit - 1)
      : pictures
  return (
    <div
      className="ks-gen-gallery-wrap mt-2 min-w-0 w-full"
      ref={wrap}
      style={{ maxWidth: single || failedRun ? SINGLE_WIDTH : MEDIA_MAX_WIDTH }}
    >
      <div
        className="ks-gen-gallery"
        data-count={Math.min(pictures.length, 4)}
        data-single={single || failedRun || undefined}
        data-waiting={waiting || undefined}
      >
        {tiles.map((picture, index) => {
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
                  className="ks-gen-failure focus-ring flex min-w-0 flex-col items-center justify-center rounded-code bg-muted p-2 text-center text-xs text-muted-foreground hover:text-foreground"
                  onClick={() => revealMessage({ sessionId, entryId: picture.entryId, pos: null })}
                >
                  <span>{label}</span>
                  <span className="text-hint underline underline-offset-2">
                    {t('drawing.details')}
                  </span>
                </button>
              )
            }
            const ratio = drawing.ratio ?? 1
            return (
              <div
                key={picture.key}
                className="relative min-w-0 overflow-hidden rounded-code"
                role="status"
                aria-label={t('drawing.making')}
                title={drawing.prompt}
                style={
                  single
                    ? { aspectRatio: ratio, maxWidth: SINGLE_HEIGHT * ratio }
                    : waiting
                      ? { aspectRatio: ratio }
                      : undefined
                }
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
                buttonClassName={single ? undefined : 'size-full bg-muted'}
                className={
                  single ? 'max-h-[270px] max-w-full object-contain' : 'size-full object-contain'
                }
                badge={badge}
                ariaLabel={t('media.openImage', { name }).trim()}
              />
            )
          }
          return (
            <div key={picture.key} className="ks-gen-local relative min-w-0">
              <SessionIdContext value={sessionId}>
                <EntryIdContext value={picture.entryId}>
                  <LocalMedia
                    path={picture.path}
                    origin="tool"
                    alt={name}
                    imageHeight={single ? SINGLE_HEIGHT : TILE_HEIGHT}
                  />
                </EntryIdContext>
              </SessionIdContext>
              {badge}
            </div>
          )
        })}
        {fold && !expanded && (
          <button
            type="button"
            className="focus-ring rounded-code bg-muted text-sm text-muted-foreground tabular hover:text-foreground"
            aria-label={t('drawing.showAll', { count: pictures.length })}
            onClick={() => setExpanded(true)}
          >
            +{pictures.length - tiles.length}
          </button>
        )}
      </div>
      {fold && expanded && (
        <button
          type="button"
          className="focus-ring mt-1 text-xs text-muted-foreground hover:text-foreground"
          onClick={() => setExpanded(false)}
        >
          {t('clamp.less')}
        </button>
      )}
    </div>
  )
})
