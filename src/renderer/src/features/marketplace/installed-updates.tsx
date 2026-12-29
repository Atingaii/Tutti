import { useMemo, useRef, useState } from 'react'
import { ArrowDown01Icon, ArrowUp01Icon, RefreshIcon } from '@hugeicons/core-free-icons'
import { useTranslation } from 'react-i18next'
import { listingIdOf } from '@shared/market-community'
import { displayTitle } from '@shared/marketplace'
import type { WireWorkflowEntry } from '@shared/workflow'
import { Icon } from '@renderer/components/affect/app-shell'
import { Button } from '@renderer/components/affect/button'
import { Popover, PopoverContent, PopoverTrigger } from '@renderer/components/ui/popover'
import { toast } from '@renderer/components/ui/toast'
import { TurnDots } from '@renderer/features/session/turn-dots'
import { useCloudOffHere } from '@renderer/features/settings/use-cloud-off-here'
import { longAgo } from '@renderer/lib/format'
import { errorMessage } from '@renderer/lib/host'
import { currentLocale } from '@renderer/lib/i18n'
import { useNow } from '@renderer/lib/use-now'
import { useHostScope } from '@renderer/stores/host-scope'
import { setBusy } from '@renderer/stores/marketplace'
import { receiveThemes, useThemesStore } from '@renderer/stores/themes'
import { openMarketplace } from '@renderer/stores/view'
import { updateCommunityServer, updateManagedSkill } from './actions'
import { asksFirst, keptItemKey, updateFor } from './model'
import {
  serverSubject,
  skillSubject,
  themeSubject,
  workflowSubject,
  type TileSubject,
} from './tile-art'
import { ItemTile } from './tiles'
import { addCommunityWorkflow } from './workflow-actions'
import { listingOrigin, workflowName } from './workflow-model'

interface Update {
  key: string
  name: string
  subject: TileSubject
  version?: string
  run: () => Promise<void>
}

// The menu always covers this computer's installed items, independent of search and filters.
function useUpdates(workflows: readonly WireWorkflowEntry[]) {
  const scope = useHostScope()
  const { useMarketplaceStore: market, useSettingsStore: settings } = scope
  const skills = settings((s) => s.settings.marketplace.skills)
  const servers = settings((s) => s.settings.marketplace.mcp)
  const checks = market((s) => s.skillUpdates)
  const standings = market((s) => s.communityInstalled?.standings)
  const themes = useThemesStore((s) => s.state.installed)
  const cloudOff = useCloudOffHere()
  const locale = currentLocale()

  return useMemo(() => {
    const items: Update[] = []
    const ids: string[] = []
    const community =
      !cloudOff &&
      (skills.some((s) => s.source === 'kettu') ||
        servers.some((s) => s.source === 'kettu') ||
        workflows.some((w) => listingOrigin(w)) ||
        (scope.hostId === null && themes.some((theme) => theme.marketplace)))
    let partial = false
    const latest = (listing: string | null, version: string | null) => {
      if (!listing || cloudOff) return null
      return updateFor(standings?.[listing], version)
    }
    for (const skill of skills) {
      const check = checks[skill.id]
      let version: string | null
      if (skill.source === 'kettu') {
        version = latest(listingIdOf(skill.id), skill.version)
        if (!version) continue
      } else {
        if (skill.source !== 'catalog' && skill.source !== 'github') continue
        ids.push(skill.id)
        if (check?.error) partial = true
        if (!check?.hasUpdate || check.current !== skill.version) continue
        version = null
      }
      items.push({
        key: 'skill:' + skill.id,
        name: displayTitle(skill.name),
        subject: skillSubject(skill.name),
        version: version ?? undefined,
        run: () => updateManagedSkill(scope, skill),
      })
    }
    for (const server of servers) {
      if (server.source !== 'kettu') continue
      const listing = listingIdOf(server.id)
      const version = latest(listing, server.version)
      if (!listing || !version) continue
      items.push({
        key: 'mcp:' + server.id,
        name: server.title,
        subject: serverSubject({ ...server, brand: null }),
        version,
        run: async () => {
          const page = await scope.request('market.communityListing', { id: listing })
          if (page.state === 'listed' && page.server && !asksFirst(page.server.spec)) {
            await updateCommunityServer(scope, server, page.server)
          } else {
            openMarketplace({ item: keptItemKey('mcp', server.id), tab: 'installed' })
          }
        },
      })
    }
    for (const entry of workflows) {
      const origin = listingOrigin(entry)
      if (!origin) continue
      const version = latest(origin.listingId, origin.version)
      if (!version) continue
      const name = workflowName(entry, locale)
      items.push({
        key: 'wf:' + entry.id,
        name,
        subject: workflowSubject(entry),
        version,
        run: () =>
          addCommunityWorkflow(
            scope,
            { id: origin.listingId, name },
            { update: true, tab: 'installed' },
          ),
      })
    }
    if (scope.hostId === null) {
      for (const theme of themes) {
        if (!theme.marketplace) continue
        const { listingId, version: current } = theme.marketplace
        const version = latest(listingId, current)
        if (!version) continue
        items.push({
          key: 'theme:' + theme.id,
          name: theme.theme.name,
          subject: themeSubject(theme.theme.name),
          version,
          run: async () => {
            await window.tutti.themes.installMarketplace(listingId, { update: true })
            receiveThemes(await window.tutti.themes.get())
            void market.getState().loadCommunityInstalled(true)
          },
        })
      }
    }
    return { items, community, partial, ids }
  }, [scope, skills, servers, workflows, themes, checks, standings, cloudOff, locale, market])
}

const BUSY = 'installed-update:'

export function InstalledUpdates({ workflows }: { workflows: readonly WireWorkflowEntry[] }) {
  const { t } = useTranslation('marketplace')
  const { useMarketplaceStore: market } = useHostScope()
  const { items, community, partial, ids } = useUpdates(workflows)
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
    if (store.busy.some((key) => key.startsWith(BUSY))) return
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

  const title = items.length
    ? t('redesign.installed.updatesCount', { count: items.length })
    : t('skills.checkUpdates')
  const busy = checking || !!running
  return (
    <Popover
      open={open}
      onOpenChange={(next) => {
        setOpen(next)
        if (next) check(false)
      }}
    >
      <PopoverTrigger render={<button type="button" className="mx-chip ms-auto" />}>
        {busy ? (
          <TurnDots phase="working" />
        ) : items.length ? (
          <span className="size-1.5 rounded-full bg-primary" />
        ) : (
          <Icon icon={RefreshIcon} size={14} />
        )}
        {title}
        <Icon icon={open ? ArrowUp01Icon : ArrowDown01Icon} size={13} />
      </PopoverTrigger>
      <PopoverContent
        ref={panel}
        initialFocus={panel}
        align="end"
        className="w-[min(26rem,var(--available-width))] max-h-[min(70dvh,var(--available-height))] gap-0 overflow-hidden p-0"
        aria-label={title}
      >
        {items.length > 0 && (
          <>
            <div className="flex items-center justify-between gap-2 py-2 pr-2 pl-4">
              <span className="text-sm font-medium">{title}</span>
              <Button
                size="sm"
                variant="secondary"
                loading={running === BUSY + 'all'}
                disabled={busy}
                onClick={() => void update('all', items)}
              >
                {t('redesign.installed.updateAll')}
              </Button>
            </div>
            <div className="min-h-0 overflow-y-auto overscroll-contain pb-1">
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
                    {t('skills.updateNow')}
                  </Button>
                </div>
              ))}
            </div>
          </>
        )}
        <div className="flex items-center justify-between gap-2 border-t border-border py-2 pr-2 pl-4 first:border-0">
          <div className="text-xs text-muted-foreground" role="status">
            {!canCheck ? (
              t('redesign.installed.noSources')
            ) : checking ? (
              t('redesign.installed.checking')
            ) : failed || partial ? (
              t('redesign.installed.unavailable')
            ) : (
              <>
                {!items.length && (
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

function LastCheck({ at }: { at: number }) {
  const { t } = useTranslation('marketplace')
  const now = useNow()
  return (
    <time dateTime={new Date(at).toISOString()}>
      {t('redesign.installed.checkedAt', { when: longAgo(at, now) })}
    </time>
  )
}
