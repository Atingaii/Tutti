import type { ReactNode } from 'react'
import {
  ArrowLeft01Icon,
  Search01Icon,
  Cancel01Icon,
  DashboardSquare01Icon,
  UserGroupIcon,
  ComputerIcon,
  Store01Icon,
  Settings02Icon,
  PackageIcon,
  TimeScheduleIcon,
  Compass01Icon,
  UserIcon,
} from '@hugeicons/core-free-icons'
import { HugeiconsIcon, type IconSvgElement } from '@hugeicons/react'
import { Button } from '@renderer/components/ui/button'
import { Input } from '@renderer/components/ui/input'
import { productIcon } from '@renderer/lib/product'
import { copy as c } from './management'

const navIcons = {
  overview: DashboardSquare01Icon,
  users: UserGroupIcon,
  devices: ComputerIcon,
  relays: Compass01Icon,
  review: Store01Icon,
  policy: Settings02Icon,
  version: PackageIcon,
  audit: TimeScheduleIcon,
  discover: Compass01Icon,
  mine: UserIcon,
}
type Area = keyof typeof navIcons

export function Glyph({
  icon,
  size = 17,
  className,
}: {
  icon: IconSvgElement
  size?: number
  className?: string
}) {
  return (
    <HugeiconsIcon
      icon={icon}
      size={size}
      strokeWidth={1.9}
      aria-hidden="true"
      className={className}
    />
  )
}

export function SearchBox({
  value,
  change,
  label,
}: {
  value: string
  change: (value: string) => void
  label: string
}) {
  return (
    <label className="relative flex w-full min-w-0 items-center text-secondary sm:max-w-72">
      <span className="pointer-events-none absolute left-3">
        <Glyph icon={Search01Icon} size={16} />
      </span>
      <Input
        type="search"
        className="w-full pr-8 pl-9 [&::-webkit-search-cancel-button]:appearance-none"
        value={value}
        placeholder={label}
        aria-label={label}
        onChange={(e) => change(e.target.value)}
      />
      {value && (
        <Button
          type="button"
          className="absolute right-1"
          size="icon-xs"
          variant="ghost"
          aria-label={c.clear}
          onClick={() => change('')}
        >
          <Glyph icon={Cancel01Icon} />
        </Button>
      )}
    </label>
  )
}

export function ConsolePage<T extends Area>({
  market = false,
  onBack,
  items,
  page,
  select,
  counts,
  alerts,
  email,
  displayName,
  avatar,
  subtitle,
  wide = false,
  tools,
  children,
}: {
  market?: boolean
  onBack?: () => void
  items: readonly T[]
  page: T
  select: (tab: T) => void
  counts?: Partial<Record<T, number>>
  alerts?: Partial<Record<T, number>>
  email: string
  displayName?: string
  avatar?: ReactNode
  subtitle?: string
  wide?: boolean
  tools?: ReactNode
  children: ReactNode
}) {
  const back = onBack
    ? (event: React.MouseEvent<HTMLAnchorElement>) => {
        if (
          event.defaultPrevented ||
          event.ctrlKey ||
          event.metaKey ||
          event.shiftKey ||
          event.altKey ||
          event.button !== 0
        )
          return
        event.preventDefault()
        onBack()
      }
    : undefined
  const title = market ? c.marketTitle : c.admin
  const primaryName = displayName?.trim() || email
  return (
    <div className="workspace-console flex h-dvh flex-col bg-background text-ui text-primary md:flex-row">
      <aside className="flex shrink-0 flex-col border-b border-(--border-subtle) bg-sidebar md:w-60 md:border-r md:border-b-0 lg:w-64">
        <div className="flex items-center justify-between gap-2 px-4 pt-4 md:px-5 md:pt-7">
          <div className="flex items-center gap-2.5 text-base font-semibold">
            <img src={productIcon} className="size-6" alt="" />
            <span>Tutti</span>
          </div>
          <a href="/?manage" onClick={back} className="console-link flex md:hidden">
            <Glyph icon={ArrowLeft01Icon} size={15} />
            {c.back}
          </a>
        </div>
        <div className="mt-7 mb-2 hidden px-5 text-small font-medium text-secondary md:block">
          {title}
        </div>
        <nav
          aria-label={title}
          className="flex flex-nowrap items-center gap-1 overflow-x-auto px-3 py-2.5 md:flex-col md:items-stretch md:overflow-y-auto md:px-3 md:py-0"
        >
          {items.map((key) => {
            const alertCount = alerts?.[key] ?? 0
            const count = counts?.[key]
            return (
              <button
                key={key}
                type="button"
                aria-current={page === key ? 'page' : undefined}
                onClick={() => select(key)}
                className="console-nav shrink-0"
              >
                <Glyph icon={navIcons[key]} />
                <span>{c[key]}</span>
                {alertCount > 0 ? (
                  <span className="console-nav__alert ml-auto tabular-nums">{alertCount}</span>
                ) : (
                  count !== undefined && (
                    <span className="ml-auto hidden text-small text-secondary tabular-nums md:block">
                      {count}
                    </span>
                  )
                )}
              </button>
            )
          })}
        </nav>
        <div className="mt-auto hidden space-y-3 p-3 md:block">
          <a className="console-nav" href="/?manage" onClick={back}>
            <Glyph icon={ArrowLeft01Icon} />
            {c.back}
          </a>
          <div className="flex items-center gap-2.5 border-t border-(--border-subtle) px-2 pt-4 pb-2">
            {avatar ?? (
              <span className="console-avatar">
                <Glyph icon={UserIcon} />
              </span>
            )}
            <span className="min-w-0 flex-1">
              <strong className="block truncate font-medium" title={email}>
                {primaryName}
              </strong>
              <span className="block truncate text-small text-secondary" title={email}>
                {primaryName !== email ? email : c.role}
              </span>
            </span>
          </div>
        </div>
      </aside>
      <main
        key={page}
        className="min-h-0 min-w-0 flex-1 overflow-y-auto overscroll-contain [container:ui-as-main/inline-size]"
      >
        <div
          className={`mx-auto px-4 pt-6 pb-14 sm:px-8 md:pt-10 lg:px-10 ${
            wide ? 'max-w-6xl' : 'max-w-5xl'
          }`}
        >
          <header className="mb-6 flex flex-wrap items-start justify-between gap-3">
            <div className="min-w-0">
              <h1 className="font-heading text-2xl font-semibold tracking-tight text-primary">
                {market ? title : c[page]}
              </h1>
              {subtitle && <p className="mt-1 text-small text-secondary">{subtitle}</p>}
            </div>
            <div className="flex shrink-0 flex-wrap items-center gap-2.5">
              <a className="console-link" href={market ? '/admin' : '/market'}>
                {market ? c.admin : c.marketTitle}
              </a>
              {tools}
            </div>
          </header>
          {children}
        </div>
      </main>
    </div>
  )
}
