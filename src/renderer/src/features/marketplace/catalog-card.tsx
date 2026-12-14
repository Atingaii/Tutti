import type { KeyboardEvent, ReactNode } from 'react'

/** Shared 3-column card shell. */
export function CatalogCard({
  tile,
  name,
  verified,
  publisher,
  kindLabel,
  communityInstalls,
  description,
  action,
  onOpen,
}: {
  tile: ReactNode
  name: string
  verified: ReactNode
  publisher: string | null
  /** Omitted inside a kind-filtered list per design. */
  kindLabel: string | null
  /** Only passed for unverified community items (D2: never alongside verified badge). */
  communityInstalls?: string | null
  description: string | null
  action: ReactNode
  onOpen: () => void
}) {
  const onKeyDown = (event: KeyboardEvent<HTMLElement>) => {
    if (event.target !== event.currentTarget) return
    if (event.key === 'Enter' || event.key === ' ') {
      event.preventDefault()
      onOpen()
    }
  }

  return (
    <article className="mx-card" tabIndex={0} role="link" onClick={onOpen} onKeyDown={onKeyDown}>
      <div className="mx-card__top">
        {tile}
        <div className="mx-id">
          <span className="mx-id__name">
            <span title={name}>{name}</span>
            {verified}
          </span>
          <span className="mx-id__by">
            {publisher && <span title={publisher}>{publisher}</span>}
            {kindLabel && <span>{kindLabel}</span>}
            {!verified && communityInstalls && <span>{communityInstalls}</span>}
          </span>
        </div>
        <div
          className="mx-card__act"
          onClick={(event) => event.stopPropagation()}
          onKeyDown={(event) => event.stopPropagation()}
        >
          {action}
        </div>
      </div>
      {description && <p className="mx-card__desc">{description}</p>}
    </article>
  )
}
