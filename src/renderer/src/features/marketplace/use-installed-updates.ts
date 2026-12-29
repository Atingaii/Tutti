// Adapted from https://github.com/KettuAI/Kettu/blob/v0.2.0/src/renderer/src/features/marketplace/installed-work.tsx
import { useMemo } from 'react'
import { listingIdOf } from '@shared/market-community'
import type { WireWorkflowEntry } from '@shared/workflow'
import { useCloudOffHere } from '@renderer/features/settings/use-cloud-off-here'
import { currentLocale } from '@renderer/lib/i18n'
import { useHostScope } from '@renderer/stores/host-scope'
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
import { addCommunityWorkflow } from './workflow-actions'
import { listingOrigin, workflowName } from './workflow-model'

export interface Update {
  key: string
  name: string
  subject: TileSubject
  version?: string
  run: () => Promise<void>
}

// The menu always covers this computer's installed items, independent of search and filters.
export function useUpdates(workflows: readonly WireWorkflowEntry[]) {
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
        name: skill.name,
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
