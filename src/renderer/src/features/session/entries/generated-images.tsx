// Adapted from https://github.com/KettuAI/Kettu/blob/v0.1.109/src/renderer/src/features/session/entries/generated-images.tsx
import { memo } from 'react'
import { useTranslation } from 'react-i18next'
import { Skeleton } from '@renderer/components/ui/skeleton'
import { shortDuration } from '@renderer/lib/format'
import { useSeconds } from '@renderer/lib/use-now'
import { toolTime } from '../tool-times'
import { CarriedImage } from '../media/carried-image'
import { MEDIA_MAX_WIDTH } from '../media/frame'
import { EntryIdContext, SessionIdContext } from '../media/grants'
import { LocalMedia } from '../media/local-media'
import type { GeneratedPicture } from './row-pictures'

function DrawingTime({ sessionId, entryId }: { sessionId: string; entryId: string }) {
  const now = useSeconds()
  const { startedAt } = toolTime(sessionId, entryId)
  if (startedAt === undefined) return null
  return <span className="text-hint text-tertiary tabular">{shortDuration(now - startedAt)}</span>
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
  if (!pictures.length) return null
  const single = pictures.length === 1
  return (
    <div className="ks-gen-gallery-wrap mt-2 w-full" style={{ maxWidth: MEDIA_MAX_WIDTH }}>
      <div className="ks-gen-gallery" data-count={Math.min(pictures.length, 4)}>
        {pictures.map((picture, index) => {
          if (picture.kind === 'placeholder') {
            const { drawing } = picture
            const failed = drawing.state === 'failed'
            return (
              <div
                key={picture.key}
                className="relative flex max-h-[min(65svh,32rem)] min-w-0 flex-col items-center justify-center gap-1 overflow-hidden rounded-code bg-muted p-3 text-center text-xs text-muted-foreground"
                title={failed ? drawing.reason : drawing.prompt}
                style={{ aspectRatio: drawing.ratio ?? 1 }}
                role="status"
              >
                {failed ? (
                  <>
                    <span>{t('drawing.failed')}</span>
                    {drawing.reason && (
                      <span className="line-clamp-2 break-words">{drawing.reason}</span>
                    )}
                  </>
                ) : (
                  <>
                    <Skeleton className="absolute inset-0 size-full rounded-none" />
                    <span className="relative line-clamp-2 break-words">
                      {drawing.prompt ?? t('drawing.making')}
                    </span>
                    <DrawingTime sessionId={sessionId} entryId={picture.entryId} />
                  </>
                )}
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
                buttonClassName={single ? undefined : 'aspect-square w-full bg-muted'}
                className={
                  single
                    ? 'max-h-[min(65svh,32rem)] max-w-full object-contain'
                    : 'size-full object-contain'
                }
                badge={badge}
                ariaLabel={t('media.openImage', { name }).trim()}
              />
            )
          }
          return (
            <div key={picture.key} className="relative min-w-0">
              <SessionIdContext value={sessionId}>
                <EntryIdContext value={picture.entryId}>
                  <LocalMedia path={picture.path} origin="tool" alt={name} />
                </EntryIdContext>
              </SessionIdContext>
              {badge}
            </div>
          )
        })}
      </div>
    </div>
  )
})
