// Adapted from https://github.com/KettuAI/Kettu/blob/v0.2.0/src/renderer/src/features/marketplace/needs-inbox.tsx
import { useRef, useState, type ReactNode } from 'react'
import { ArrowDown01Icon, RefreshIcon } from '@hugeicons/core-free-icons'
import { useTranslation } from 'react-i18next'
import { Icon } from '@renderer/components/affect/app-shell'
import { Button } from '@renderer/components/affect/button'
import { Popover, PopoverContent, PopoverTrigger } from '@renderer/components/ui/popover'
import { toast } from '@renderer/components/ui/toast'
import { TurnDots } from '@renderer/features/session/turn-dots'
import { longAgo, mediumAgo } from '@renderer/lib/format'
import { errorMessage } from '@renderer/lib/host'
import { useNow } from '@renderer/lib/use-now'
import { useHostScope } from '@renderer/stores/host-scope'
import { setBusy } from '@renderer/stores/marketplace'
import { ItemTile } from './tiles'
import type { useUpdates, Update } from './use-installed-updates'

const BUSY = 'installed-update:'

export interface AttentionEntry {
  key: string
  tile: ReactNode
  title: string
  marker: string
  note: string
  action: ReactNode
  onOpen: () => void
}

export function InstalledUpdates({
  data,
  waiting,
  asking,
}: {
  data: ReturnType<typeof useUpdates>
  waiting: AttentionEntry[]
  asking: boolean
}) {
  const { t } = useTranslation('marketplace')
  const { useMarketplaceStore: market } = useHostScope()
  const { items, community, partial, ids } = data
  const [open, setOpen] = useState(false)
  const panel = useRef<HTMLDivElement>(null)
  const running = market((s) => s.busy.find((key) => key.startsWith(BUSY)))
  const checking = market(
    (s) => (ids.length > 0 && s.skillUpdatesLoading) || (community && s.communityInstalledLoading),
  )
  const failed = market(
    (s) => (ids.length > 0 && s.skillUpdatesError) || (community && s.communityInstalledError),
  )
  const at = market((s) =>
    community && ids.length
      ? Math.min(s.communityInstalledAt, s.skillUpdatesAt)
      : community
        ? s.communityInstalledAt
        : s.skillUpdatesAt,
  )
  const canCheck = community || ids.length > 0

  function check(refresh: boolean) {
    const store = market.getState()
    if (checking || store.busy.some((key) => key.startsWith(BUSY))) return
    if (ids.length) void store.checkSkillUpdates(ids, refresh)
    if (community && !store.communityInstalledLoading) void store.loadCommunityInstalled(refresh)
  }

  async function update(key: string, selection: Update[]) {
    if (checking || market.getState().busy.some((id) => id.startsWith(BUSY))) return
    setBusy(market, BUSY + key, true)
    try {
      // The individual installers report their own success, retry and review states.
      for (const item of selection) {
        try {
          await item.run()
        } catch (e) {
          toast(t('toast.updateFailed', { name: item.name, error: errorMessage(e) }), undefined, {
            tone: 'warning',
          })
        }
      }
    } finally {
      setBusy(market, BUSY + key, false)
    }
  }

  const busy = checking || !!running
  const count = items.length + waiting.length
  const short = count > 99 ? '99+' : String(count)
  const title =
    count === 0
      ? t('market.installed.allDone')
      : waiting.length > 0
        ? t('market.installed.nWaiting', { count, value: short })
        : t('market.installed.nUpdates', { count, value: short })
  if (count === 0 && !open) {
    return (
      <>
        <CheckTime at={at} checking={checking} failed={!!failed || partial} canCheck={canCheck} />
        <Button
          size="sm"
          variant="ghost"
          disabled={busy || !canCheck}
          aria-label={t('market.installed.check')}
          title={t(canCheck ? 'market.installed.check' : 'redesign.installed.noSources')}
          icon={busy ? <TurnDots phase="working" /> : <Icon icon={RefreshIcon} size={15} />}
          onClick={() => check(true)}
        />
      </>
    )
  }
  return (
    <Popover
      open={open}
      onOpenChange={(next) => {
        if (!next && asking) return
        setOpen(next)
        if (next) check(false)
      }}
    >
      <PopoverTrigger
        render={<button type="button" className="mkt-todo" aria-haspopup="dialog" />}
        aria-label={title}
      >
        {busy ? (
          <TurnDots phase="working" />
        ) : (
          count > 0 && <i className="mkt-dot" data-tone={waiting.length ? 'warn' : 'new'} />
        )}
        <span>{title}</span>
        <em>{short}</em>
        <Icon icon={ArrowDown01Icon} size={13} />
      </PopoverTrigger>
      <PopoverContent
        ref={panel}
        initialFocus={panel}
        align="end"
        sideOffset={11}
        collisionPadding={12}
        className="mkt w-[min(26rem,var(--available-width))] max-h-[min(70dvh,var(--available-height))] gap-0 overflow-hidden p-0"
        aria-label={t('market.installed.waiting')}
      >
        <div className="min-h-0 overflow-y-auto overscroll-contain">
          {waiting.length > 0 && (
            <section>
              <h3 className="px-4 py-2 text-sm font-medium">{t('market.installed.needsYou')}</h3>
              {waiting.map((row) => (
                <div key={row.key} className="flex items-center gap-3 py-2 pr-2 pl-4">
                  {row.tile}
                  <button
                    type="button"
                    className="min-w-0 flex-1 text-left"
                    onClick={() => {
                      setOpen(false)
                      row.onOpen()
                    }}
                  >
                    <span className="block truncate text-sm font-medium">{row.title}</span>
                    <span className="block text-xs text-muted-foreground">
                      <span className="text-attention">{row.marker}</span> · {row.note}
                    </span>
                  </button>
                  {row.action}
                </div>
              ))}
            </section>
          )}
          {items.length > 0 && (
            <>
              <div className="flex items-center justify-between gap-2 py-2 pr-2 pl-4">
                <span className="text-sm font-medium">{t('market.installed.updates')}</span>
                <Button
                  size="sm"
                  variant="secondary"
                  loading={running === BUSY + 'all'}
                  disabled={busy}
                  onClick={() => void update('all', items)}
                >
                  {t('market.installed.updateAll')}
                </Button>
              </div>
              <div className="pb-1">
                {items.map((item) => (
                  <div key={item.key} className="flex items-center gap-2 py-2 pr-2 pl-4">
                    <ItemTile subject={item.subject} size="compact" />
                    <div className="min-w-0 flex-1">
                      <div className="truncate text-sm font-medium" title={item.name}>
                        {item.name}
                      </div>
                      <div className="truncate text-xs text-muted-foreground">
                        {item.version || t('skills.updateAvailable')}
                      </div>
                    </div>
                    <Button
                      size="sm"
                      variant="secondary"
                      aria-label={t('redesign.installed.updateNamed', { name: item.name })}
                      loading={running === BUSY + item.key}
                      disabled={busy}
                      onClick={() => void update(item.key, [item])}
                    >
                      {t('market.do.update')}
                    </Button>
                  </div>
                ))}
              </div>
            </>
          )}
        </div>
        <div className="flex shrink-0 items-center justify-between gap-2 border-t border-border py-2 pr-2 pl-4 first:border-0">
          <div className="text-xs text-muted-foreground" role="status">
            {!canCheck ? (
              t('redesign.installed.noSources')
            ) : checking ? (
              t('redesign.installed.checking')
            ) : failed || partial ? (
              t('redesign.installed.unavailable')
            ) : (
              <>
                {!count && (
                  <div className="text-sm text-foreground">{t('redesign.installed.current')}</div>
                )}
                {!!at && <LastCheck at={at} />}
              </>
            )}
          </div>
          {canCheck && (
            <Button
              size="sm"
              variant="ghost"
              disabled={busy}
              aria-label={t('skills.checkUpdates')}
              title={t('skills.checkUpdates')}
              icon={<Icon icon={RefreshIcon} size={15} />}
              onClick={() => check(true)}
            />
          )}
        </div>
      </PopoverContent>
    </Popover>
  )
}

function CheckTime({
  at,
  checking,
  failed,
  canCheck,
}: {
  at: number
  checking: boolean
  failed: boolean
  canCheck: boolean
}) {
  const { t } = useTranslation('marketplace')
  const now = useNow()
  if (!canCheck) return null
  const said = checking
    ? t('market.installed.checking')
    : failed
      ? t('redesign.installed.unavailable')
      : !at
        ? t('market.installed.neverChecked')
        : now - at < 60_000
          ? t('market.installed.checkedNow')
          : t('market.installed.checkedAgo', { ago: mediumAgo(at, now) })
  return (
    <span className="mkt-chk" role="status">
      {said}
    </span>
  )
}

function LastCheck({ at }: { at: number }) {
  const { t } = useTranslation('marketplace')
  const now = useNow()
  return (
    <time dateTime={new Date(at).toISOString()}>
      {t('redesign.installed.checkedAt', { when: longAgo(at, now) })}
    </time>
  )
}
