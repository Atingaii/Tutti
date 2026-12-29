// Adapted from https://github.com/KettuAI/Kettu/blob/v0.2.0/src/renderer/src/features/marketplace/market-ui.tsx
import { useEffect, useRef, useState, type ReactNode } from 'react'
import { Cancel01Icon } from '@hugeicons/core-free-icons'
import { useTranslation } from 'react-i18next'
import { Icon } from '@renderer/components/affect/app-shell'
import { rowGlide } from '@renderer/lib/row-glide'
import { cn } from '@renderer/lib/utils'

const glideChips = rowGlide('.mkt-chips > button', '[aria-pressed="true"]')
export function PageHeading({
  title,
  line,
  end,
}: {
  title: ReactNode
  line?: ReactNode
  end?: ReactNode
}) {
  return (
    <header className="mkt-head">
      <div>
        <h1>{title}</h1>
        {line && <p>{line}</p>}
      </div>
      {end}
    </header>
  )
}
export interface MarketFilter {
  id: string
  label: string
  /** How many it leaves; left out where the number says nothing. */
  count?: number | string
  /** A dot that says something under it waits for the user or has an update. */
  dot?: 'warn' | 'new' | null
}

/**
 * The row under a page's title that stays on top while the list goes under it. Nothing lit shows
 * everything: a filter lights on a click and goes out on the next.
 */
export function FilterBar({
  filters,
  value,
  onChange,
  label,
  end,
  className,
  children,
}: {
  filters?: readonly MarketFilter[]
  value?: string | null
  onChange?: (next: string | null) => void
  label?: string
  end?: ReactNode
  className?: string
  children?: ReactNode
}) {
  const { t } = useTranslation('marketplace')
  const bar = useRef<HTMLDivElement>(null)
  const [stuck, setStuck] = useState(false)
  useEffect(() => {
    const node = bar.current
    const scroller = node?.closest('.k-mkt-scroll')
    if (!node || !scroller) return
    const read = () => {
      const top = node.getBoundingClientRect().top - scroller.getBoundingClientRect().top
      setStuck(scroller.scrollTop > 4 && top < 1)
    }
    read()
    scroller.addEventListener('scroll', read, { passive: true })
    return () => scroller.removeEventListener('scroll', read)
  }, [])
  return (
    <div ref={bar} className={cn('mkt-filters', className)} data-stuck={stuck || undefined}>
      {filters && (
        <div ref={glideChips} className="mkt-chips" role="group" aria-label={label}>
          {filters.map((filter) => {
            const on = value === filter.id
            return (
              <button
                key={filter.id}
                type="button"
                aria-pressed={on}
                title={on ? t('market.filter.off') : undefined}
                onClick={() => onChange?.(on ? null : filter.id)}
              >
                <span>
                  <SteadyWord>{filter.label}</SteadyWord>
                  {filter.count !== undefined && <small>{filter.count}</small>}
                  {filter.dot && <i className="mkt-dot" data-tone={filter.dot} />}
                </span>
                <Icon icon={Cancel01Icon} size={11} />
              </button>
            )
          })}
        </div>
      )}
      {children}
      {end}
    </div>
  )
}

/** A word that takes the width of its bold self, so lighting it moves nothing beside it. */
export function SteadyWord({ children }: { children: string }) {
  return (
    <span className="mkt-w" data-w={children}>
      {children}
    </span>
  )
}
export function Shelf({
  title,
  note,
  end,
  children,
  id,
}: {
  title: ReactNode
  note?: ReactNode
  end?: ReactNode
  children: ReactNode
  id?: string
}) {
  return (
    <section className="mkt-shelf" id={id}>
      <h2 className="mkt-h">
        {title}
        {note !== undefined && note !== null && <small>{note}</small>}
        {end && (
          <>
            <span />
            {end}
          </>
        )}
      </h2>
      {children}
    </section>
  )
}
export function MarketStatus({
  tone,
  children,
}: {
  tone: 'ok' | 'off' | 'warn' | 'new' | 'seen'
  children: ReactNode
}) {
  return (
    <span className="mkt-status" data-tone={tone}>
      {children}
    </span>
  )
}
