import type { ReactNode } from 'react'
import {
  ArrowLeft01Icon,
  Search01Icon,
  Cancel01Icon,
  UserGroupIcon,
  ComputerIcon,
  Store01Icon,
  Settings02Icon,
  PackageIcon,
  TimeScheduleIcon,
  Compass01Icon,
  UserIcon,
  Shield01Icon,
} from '@hugeicons/core-free-icons'
import { HugeiconsIcon, type IconSvgElement } from '@hugeicons/react'
import { Button } from '@renderer/components/ui/button'
import { Input } from '@renderer/components/ui/input'
import { productIcon } from '@renderer/lib/product'
import { copy as c } from './management'

const navIcons = {
  users: UserGroupIcon,
  devices: ComputerIcon,
  review: Store01Icon,
  policy: Settings02Icon,
  version: PackageIcon,
  audit: TimeScheduleIcon,
  discover: Compass01Icon,
  mine: UserIcon,
}
type Area = keyof typeof navIcons

export function Glyph({ icon, size = 17 }: { icon: IconSvgElement; size?: number }) {
  return <HugeiconsIcon icon={icon} size={size} strokeWidth={1.9} aria-hidden="true" />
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
  items,
  page,
  select,
  counts,
  email,
  tools,
  children,
}: {
  market?: boolean
  items: readonly T[]
  page: T
  select: (tab: T) => void
  counts?: Partial<Record<T, number>>
  email: string
  tools?: ReactNode
  children: ReactNode
}) {
  const title = market ? c.marketTitle : c.admin
  return (
    <div className="workspace-console flex h-dvh flex-col bg-background text-ui text-primary md:flex-row">
      <aside className="flex shrink-0 flex-col border-b border-(--border-subtle) bg-sidebar md:w-60 md:border-r md:border-b-0 lg:w-64">
        <div className="flex items-center justify-between gap-2 px-4 pt-4 md:px-5 md:pt-7">
          <div className="flex items-center gap-2.5 text-base font-semibold">
            <img src={productIcon} className="size-6" alt="" />
            Tutti
          </div>
          <a href="/?manage" className="console-link flex md:hidden">
            <Glyph icon={ArrowLeft01Icon} size={15} />
            {c.back}
          </a>
        </div>
        <div className="mt-8 mb-2 hidden px-5 text-small font-medium text-secondary md:block">
          {title}
        </div>
        <nav
          aria-label={title}
          className="grid grid-cols-3 gap-1 overflow-auto p-2 max-md:max-h-[30dvh] md:flex md:flex-col md:px-3 md:py-0"
        >
          {items.map((key) => (
            <button
              key={key}
              type="button"
              aria-current={page === key ? 'page' : undefined}
              onClick={() => select(key)}
              className="console-nav"
            >
              <Glyph icon={navIcons[key]} />
              {c[key]}
              {counts?.[key] !== undefined && (
                <span className="ml-auto hidden text-small text-secondary tabular-nums md:block">
                  {counts[key]}
                </span>
              )}
            </button>
          ))}
        </nav>
        <div className="mt-auto hidden space-y-3 p-3 md:block">
          <a className="console-nav" href={market ? '/admin' : '/market'}>
            <Glyph icon={market ? Shield01Icon : Store01Icon} />
            {market ? c.admin : c.marketTitle}
          </a>
          <a className="console-nav" href="/?manage">
            <Glyph icon={ArrowLeft01Icon} />
            {c.back}
          </a>
          <div className="flex items-center gap-2.5 border-t border-(--border-subtle) px-2 pt-4 pb-2">
            <span className="console-avatar">
              <Glyph icon={UserIcon} />
            </span>
            <span className="min-w-0">
              <strong className="block truncate font-medium" title={email}>
                {email}
              </strong>
              <span className="text-small text-secondary">{c.role}</span>
            </span>
          </div>
        </div>
      </aside>
      <main
        key={page}
        className="min-h-0 min-w-0 flex-1 overflow-y-auto overscroll-contain [container:ui-as-main/inline-size]"
      >
        <div className="mx-auto max-w-5xl px-4 pt-6 pb-12 sm:px-8 md:pt-12 lg:px-12">
          <header className="mb-6 flex items-center justify-between gap-3">
            <h1 className="font-heading text-2xl font-semibold tracking-tight">
              {market ? title : c[page]}
            </h1>
            <div className="flex items-center gap-3">
              <a className="console-link flex md:hidden" href={market ? '/admin' : '/market'}>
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
