import { useRef, useState, useSyncExternalStore } from 'react'
import { useTranslation } from 'react-i18next'
import { ArrowDown01Icon, ArrowUp01Icon } from '@hugeicons/core-free-icons'
import { HugeiconsIcon } from '@hugeicons/react'
import { Button } from '@renderer/components/ui/button'
import {
  Dialog,
  DialogContent,
  DialogDescription,
  DialogHeader,
  DialogTitle,
} from '@renderer/components/ui/dialog'
import {
  DropdownMenu,
  DropdownMenuContent,
  DropdownMenuGroup,
  DropdownMenuRadioGroup,
  DropdownMenuRadioItem,
  DropdownMenuSeparator,
  DropdownMenuTrigger,
} from '@renderer/components/ui/dropdown-menu'
import { Spinner } from '@renderer/components/ui/spinner'
import type { WorkspaceSnapshot } from './api'
import type { WorkspaceSession } from './session'

function RouteMenu({
  perComputer,
  selected,
  options,
  onChange,
}: {
  perComputer: boolean
  selected: string
  options: readonly { id: string; name: string; online: boolean }[]
  onChange: (value: string) => void
}) {
  const { t } = useTranslation('web')
  const trigger = useRef<HTMLButtonElement>(null)
  const label = t(perComputer ? 'workspace.routing.override' : 'workspace.routing.label')
  const offline = t('workspace.routing.offline')
  const defaults: { value: string; label: string; offline?: boolean }[] = [
    ...(perComputer ? [{ value: '', label: t('workspace.routing.inherit') }] : []),
    { value: perComputer ? 'auto' : '', label: t('workspace.routing.auto') },
    { value: 'order', label: t('workspace.routing.order') },
  ]
  const groups = (['prefer', 'fixed'] as const).map((policy) => {
    const mode = t(policy === 'prefer' ? 'workspace.routing.prefer' : 'workspace.routing.fixed')
    const choices = options.map((option) => {
      const text = option.name
      return {
        value: policy === 'fixed' ? 'fixed:' + option.id : option.id,
        label: mode + ' · ' + text,
        text,
        offline: !option.online,
      }
    })
    return { policy, mode, choices }
  })
  const current = [...defaults, ...groups.flatMap((group) => group.choices)].find(
    (option) => option.value === selected,
  )
  const caption = current?.label ?? t('workspace.routing.unavailable')
  return (
    <div className="flex min-w-0 flex-wrap items-center justify-between gap-x-2 gap-y-1">
      <span className="shrink-0 text-row font-medium">{label}</span>
      <DropdownMenu
        onItemHighlighted={(item, { reason }) => {
          // The next arrow can arrive before Base UI's scheduled first focus.
          if (
            item &&
            reason !== 'pointer' &&
            item.ownerDocument.activeElement === trigger.current
          ) {
            item.focus({ preventScroll: true })
          }
        }}
      >
        <DropdownMenuTrigger
          render={
            <Button
              ref={trigger}
              size="sm"
              variant="quiet"
              className="-mx-2 min-w-0 max-w-full shrink font-normal"
              aria-label={label + ' · ' + caption + (current?.offline ? ' · ' + offline : '')}
            />
          }
        >
          <span className="truncate">{caption}</span>
          {current?.offline && <span className="shrink-0">· {offline}</span>}
          <HugeiconsIcon
            icon={ArrowDown01Icon}
            strokeWidth={1.9}
            data-icon="inline-end"
            aria-hidden
          />
        </DropdownMenuTrigger>
        <DropdownMenuContent
          align="end"
          className="max-h-[min(50dvh,var(--available-height))] w-56 max-w-(--available-width) overscroll-contain"
        >
          <DropdownMenuRadioGroup
            value={selected}
            onValueChange={(value: string) => {
              if (value !== selected) onChange(value)
            }}
          >
            {defaults.map((option) => (
              <DropdownMenuRadioItem closeOnClick key={option.value} value={option.value}>
                {option.label}
              </DropdownMenuRadioItem>
            ))}
            {!current && (
              <DropdownMenuRadioItem value={selected} disabled>
                {caption}
              </DropdownMenuRadioItem>
            )}
            {groups.map(({ policy, mode, choices }) => (
              <DropdownMenuGroup key={policy} aria-label={mode}>
                <DropdownMenuSeparator />
                {choices.map((option) => (
                  <DropdownMenuRadioItem
                    key={option.value}
                    value={option.value}
                    label={option.text}
                    closeOnClick
                  >
                    <span className="min-w-0 wrap-anywhere">
                      <span className="text-secondary">{mode} · </span>
                      {option.text}
                      {option.offline && (
                        <span className="whitespace-nowrap text-secondary"> · {offline}</span>
                      )}
                    </span>
                  </DropdownMenuRadioItem>
                ))}
              </DropdownMenuGroup>
            ))}
          </DropdownMenuRadioGroup>
        </DropdownMenuContent>
      </DropdownMenu>
    </div>
  )
}

export function RoutePicker({
  session,
  snapshot,
  host,
}: {
  session: WorkspaceSession
  snapshot: WorkspaceSnapshot
  host?: string
}) {
  const { t } = useTranslation('web')
  const router = session.router
  useSyncExternalStore(router.subscribe, router.version)
  const [checking, setChecking] = useState(false)
  const chosen = host ? router.override(host) : router.preferred
  const options = [
    { id: 'main', name: t('workspace.routing.primary'), url: router.primary, online: true },
    ...(snapshot.relays ?? []),
  ]
  const ids = options.map((o) => o.id)
  const ordered = chosen.startsWith('order:')
  const stored = ordered ? chosen.slice(6).split(',') : []
  const order = Array.from(new Set([...stored.filter((id) => ids.includes(id)), ...ids]))
  const plan = host ? router.plan(host) : []
  const move = (idx: number) => {
    if (!idx) return
    const next = order.slice()
    next.splice(idx - 1, 0, ...next.splice(idx, 1))
    router.select('order:' + next.join(','), host)
  }
  const tKey = chosen.startsWith('fixed:')
    ? 'fixedHint'
    : ordered
      ? 'orderHint'
      : chosen === 'auto' || !chosen
        ? 'hint'
        : 'preferHint'
  return (
    <div
      className={host ? 'mt-2 space-y-2' : 'space-y-2 rounded-xl bg-card px-4 py-3.5 shadow-card'}
    >
      <RouteMenu
        perComputer={!!host}
        selected={ordered ? 'order' : !host && chosen === 'auto' ? '' : chosen}
        options={options}
        onChange={(value) =>
          router.select(value === 'order' ? 'order:' + order.join(',') : value, host)
        }
      />
      {(!host || chosen) && (
        <p className="text-small text-secondary">{t(`workspace.routing.${tKey}`)}</p>
      )}
      {(ordered || host) && (
        <div className="space-y-1">
          {order.map((id, i) => {
            const item = options.find((o) => o.id === id)!
            const latency = router.latency(item.url)
            const leg = plan.find((n) => n.id === id)
            return (
              <div key={id} className="flex flex-wrap items-center gap-2 text-small">
                <span className="min-w-0 flex-1 truncate">
                  {ordered ? String(i + 1) + ' · ' : ''}
                  {item.name}
                </span>
                <span className="text-secondary tabular-nums">
                  {latency ?? '—'}
                  {host ? ' + ' + (leg?.rtt ?? '—') : ''} ms
                </span>
                {ordered && (
                  <Button
                    variant="outline"
                    size="sm"
                    disabled={i === 0}
                    aria-label={t('workspace.routing.up') + ' ' + item.name}
                    onClick={() => move(i)}
                  >
                    <HugeiconsIcon icon={ArrowUp01Icon} strokeWidth={1.9} aria-hidden />
                  </Button>
                )}
              </div>
            )
          })}
        </div>
      )}
      <div className="flex flex-wrap items-center justify-end gap-x-3 gap-y-2">
        {!ordered && !host && (
          <div className="flex min-w-0 flex-1 basis-32 flex-wrap gap-x-3 gap-y-1 text-small text-secondary tabular-nums">
            {options.map((o) => (
              <span className="flex min-w-0" key={o.id}>
                <span className="truncate">{o.name}</span>
                <span className="shrink-0 whitespace-pre">
                  {' · '}
                  {router.latency(o.url) ?? '—'} ms
                </span>
              </span>
            ))}
          </div>
        )}
        {host && (
          <p className="min-w-0 flex-1 text-small text-secondary">{t('workspace.routing.legs')}</p>
        )}
        <Button
          variant="outline"
          size="sm"
          className="relative shrink-0"
          disabled={checking}
          aria-label={t('workspace.routing.check')}
          aria-busy={checking}
          onClick={() => {
            setChecking(true)
            void router.measure(true).finally(() => setChecking(false))
          }}
        >
          <span className={checking ? 'opacity-0' : undefined}>{t('workspace.routing.check')}</span>
          {checking && <Spinner className="absolute" />}
        </Button>
      </div>
    </div>
  )
}

export function ConnectedRoute({
  session,
  snapshot,
  host,
}: {
  session: WorkspaceSession
  snapshot: WorkspaceSnapshot
  host: string
}) {
  const { t } = useTranslation('web')
  const { router } = session
  useSyncExternalStore(router.subscribe, router.version)
  const route = router.selected(host)
  const policy = router.policy(host)
  const current =
    route?.url === router.primary ? 'main' : snapshot.relays?.find((n) => n.url === route?.url)?.id
  const first = policy.startsWith('order:') ? policy.slice(6).split(',')[0] : policy
  const backup = !!route && !!first && !policy.startsWith('fixed:') && current !== first
  const show = (url: string) =>
    url === router.primary
      ? t('workspace.routing.primary')
      : (snapshot.relays?.find((n) => n.url === url)?.name ?? t('workspace.routing.unavailable'))
  const [open, setOpen] = useState(false)
  return (
    <>
      <button
        type="button"
        className="block max-w-full truncate text-left text-small text-secondary hover:underline"
        onClick={() => setOpen(true)}
      >
        {route
          ? show(route.url) + ' · ' + (route.rtt ?? '—') + ' ms'
          : t('workspace.routing.label')}
        {backup ? ' · ' + t('workspace.routing.backup') : ''} ›
      </button>
      {open && (
        <Dialog open onOpenChange={setOpen}>
          <DialogContent className="max-h-[85dvh] overflow-y-auto">
            <DialogHeader>
              <DialogTitle>
                {snapshot.machines.find((m) => m.relayId === host)?.name} ·{' '}
                {t('workspace.routing.label')}
              </DialogTitle>
              <DialogDescription>
                {route
                  ? show(route.url) +
                    ' · ' +
                    t('workspace.routing.roundTrip') +
                    ' ' +
                    (route.rtt ?? '—') +
                    ' ms · ' +
                    t('workspace.routing.joined') +
                    ' ' +
                    route.ms +
                    ' ms'
                  : t('workspace.routing.inactive')}
              </DialogDescription>
            </DialogHeader>
            <RoutePicker session={session} snapshot={snapshot} host={host} />
            <div className="space-y-1 border-t border-border pt-3">
              <p className="text-ui font-medium">{t('workspace.routing.history')}</p>
              {router.events(host).map((event, i) => (
                <div className="flex gap-2 text-small text-secondary" key={i}>
                  <span className="tabular-nums">{new Date(event.at).toLocaleTimeString()}</span>
                  <span className="min-w-0 flex-1 truncate">{show(event.url)}</span>
                  <span>{t(`workspace.routing.events.${event.reason}`)}</span>
                </div>
              ))}
              {!router.events(host).length && (
                <p className="text-small text-secondary">{t('workspace.routing.empty')}</p>
              )}
            </div>
          </DialogContent>
        </Dialog>
      )}
    </>
  )
}
