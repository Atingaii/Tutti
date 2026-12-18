// Adapted from https://github.com/KettuAI/Kettu/blob/v0.1.83/src/renderer/src/features/session/entries/generated-images.tsx
import { memo } from 'react'
import { useTranslation } from 'react-i18next'
import { CarriedImage } from '../media/carried-image'
import { MEDIA_MAX_WIDTH } from '../media/frame'
import { EntryIdContext, SessionIdContext } from '../media/grants'
import { LocalMedia } from '../media/local-media'
import type { RowPicture } from './row-pictures'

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
  pictures: readonly RowPicture[]
}) {
  const { t } = useTranslation('session')
  if (!pictures.length) return null
  const single = pictures.length === 1
  return (
    <div className="ks-gen-gallery-wrap mt-2 w-full" style={{ maxWidth: MEDIA_MAX_WIDTH }}>
      <div className="ks-gen-gallery" data-count={Math.min(pictures.length, 4)}>
        {pictures.map((picture, index) => {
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
