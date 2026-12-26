// The hooks of Tutti plugins in the Marketplace: reading the installed ones, starting an install,
// and the names an item shows for where it came from.

import { useTranslation } from 'react-i18next'
import type { InstalledTuttiPlugin, PluginSource } from '@shared/plugins'
import { pluginItem } from '@shared/plugins'
import { toast } from '@renderer/components/ui/toast'
import { errorMessage } from '@renderer/lib/host'
import { currentLocale, i18n } from '@renderer/lib/i18n'
import { useHostScope } from '@renderer/stores/host-scope'
import { setBusy as markBusy } from '@renderer/stores/marketplace'
import { openMarketplace, type MarketplaceTab } from '@renderer/stores/view'
import { useBusy } from './hooks'
import { itemKey } from './model'
import { pluginBusy, pluginReviewNotice, sourceKey, viewingMarketplace } from './plugin-actions'
import { githubShort, pluginTitle } from './plugin-model'
import type { PluginInstall } from './plugin-install'

// Bound to the namespace only: each call reads the language shown at the time.
const tm = i18n.getFixedT(null, 'marketplace')

/** Start one read per source, even when another page takes over before the host replies. */
export function usePluginInstall(): PluginInstall {
  const scope = useHostScope()
  const market = scope.useMarketplaceStore
  const start: PluginInstall['start'] = async (source, options = {}) => {
    const key = sourceKey(source)
    const busy = pluginBusy(key)
    const { busy: active, pluginReviews } = market.getState()
    if (active.includes(busy) || pluginReviews.some((r) => sourceKey(r.plan.source) === key)) {
      return false
    }
    markBusy(market, busy, true)
    try {
      const plan = await scope.request('plugins.inspect', { source })
      const dismissNotice = viewingMarketplace(scope) ? undefined : pluginReviewNotice(scope, plan)
      market.setState((s) => ({
        pluginReviews: [
          ...s.pluginReviews,
          {
            plan,
            meta: options.meta ?? {},
            onInstalled: options.onInstalled,
            dismissNotice,
            busy: false,
            error: null,
          },
        ],
      }))
      return true
    } catch (error) {
      toast(tm('plugin.toast.inspectFailed', { error: errorMessage(error) }), undefined, {
        tone: 'warning',
      })
      return false
    } finally {
      markBusy(market, busy, false)
    }
  }
  return { start }
}

/** Whether a source's package is being read, for the control that asked. */
export function useSourceReading(source: PluginSource): boolean {
  return useBusy(pluginBusy(sourceKey(source)))
}

/** The plugins installed on this host; null until it has answered. */
export function useInstalledPlugins(): InstalledTuttiPlugin[] | null {
  const { useMarketplaceStore } = useHostScope()
  return useMarketplaceStore((s) => s.plugins)
}

/** The plugin installed from a listing of the Tutti Marketplace, if there is one. */
export function usePluginOfListing(listingId: string | null): InstalledTuttiPlugin | null {
  const plugins = useInstalledPlugins()
  if (!listingId) return null
  return (
    plugins?.find((plugin) => plugin.source.kind === 'kettu' && plugin.source.id === listingId) ??
    null
  )
}

/** Who a plugin comes from: its listing's publisher, a repository's owner, or its author. */
export function usePluginPublisher(): (plugin: InstalledTuttiPlugin) => string {
  const { t } = useTranslation('marketplace')
  return (plugin) => {
    const { source } = plugin
    if (source.kind === 'kettu') {
      return /^@([^/]+)\//.exec(plugin.origin ?? '')?.[1] ?? t('community.source')
    }
    if (source.kind === 'github') {
      return URL.parse(source.url)?.pathname.split('/')[1] || githubShort(source.url)
    }
    return plugin.contents.author ?? t('plugin.install.fromFolder')
  }
}

/** Opens a plugin's page, from the tab it was opened on. */
export function openPlugin(id: string, tab: MarketplaceTab): void {
  openMarketplace({ item: itemKey({ kind: 'plugin', id }), tab })
}

/** The plugin an item of the skills or servers Tutti keeps came with, by the item's kept id. */
export function usePluginOfItem(id: string): { plugin: InstalledTuttiPlugin | null } | null {
  const plugins = useInstalledPlugins()
  const item = pluginItem(id)
  if (!item) return null
  return { plugin: plugins?.find((plugin) => plugin.id === item.pluginId) ?? null }
}

/** Whether an item came with a plugin that is off, which keeps the item off until it is on. */
export function usePluginItemOff(id: string): boolean {
  return usePluginOfItem(id)?.plugin?.enabled === false
}

/** A plugin's name as shown, by its id: its title when it is installed here, else `fallback`. */
export function usePluginName(pluginId: string, fallback: string): string {
  const plugins = useInstalledPlugins()
  const plugin = plugins?.find((item) => item.id === pluginId)
  return plugin ? pluginTitle(plugin.contents, currentLocale()) : fallback
}
