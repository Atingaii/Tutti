// Hook matching installed items across all kinds for the Search results page's Installed section.

import { useMemo, type ReactNode } from 'react'
import { Alert02Icon } from '@hugeicons/core-free-icons'
import { useTranslation } from 'react-i18next'
import { nativePluginLocaleText } from '@shared/native-plugins'
import { pluginState, pluginUpdatePending } from '@shared/plugins'
import { BUILTIN_THEME_ID } from '@shared/themes'
import { Icon } from '@renderer/components/affect/app-shell'
import { toast } from '@renderer/components/ui/toast'
import { SettingSwitch } from '@renderer/features/settings/controls'
import { ThemePreview } from '@renderer/features/settings/theme-preview'
import { errorMessage } from '@renderer/lib/host'
import { currentLocale } from '@renderer/lib/i18n'
import { isWeb } from '@renderer/lib/platform'
import { useHostScope } from '@renderer/stores/host-scope'
import { useSettingsStore } from '@renderer/stores/settings'
import { useThemesStore } from '@renderer/stores/themes'
import { openMarketplace } from '@renderer/stores/view'
import { setServerOn, setSkillOn } from './actions'
import type { DiscoverKind } from './discover-model'
import { GetPill } from './discover-views'
import { useKeptServers } from './hooks'
import { itemKey, keptItemKey, matchesText } from './model'
import { mcpState } from './mcp-state'
import { nativePluginItemKey, useNativePlugins } from './native-plugin-hooks'
import { NativePluginIcon } from './native-plugin-icon'
import { setPluginOn } from './plugin-actions'
import { useInstalledPlugins, usePluginPublisher } from './plugin-hooks'
import { openPluginPage } from './plugin-landing'
import { pluginDescription, pluginTitle } from './plugin-model'
import { kettuPluginSubject, serverSubject, skillSubject, workflowSubject } from './tile-art'
import { ItemTile } from './tiles'
import { setWorkflowEnabled, useWorkflows } from './workflow-actions'
import { workflowMatches, workflowName, workflowState } from './workflow-model'

const EMPTY_THEMES: readonly import('@shared/themes').InstalledTheme[] = []
export interface InstalledSearchItem {
  key: string
  discoverKey: string
  kind: Exclude<DiscoverKind, 'all'>
  name: string
  tile: ReactNode
  status: ReactNode
  off: boolean
  end: ReactNode
  onOpen: () => void
}

export interface InstalledSearchMatches {
  items: InstalledSearchItem[]
  counts: Record<DiscoverKind, number>
  total: number
}

export function useInstalledSearchMatches(query: string): InstalledSearchMatches {
  const { t } = useTranslation('marketplace')
  const scope = useHostScope()
  const { useMarketplaceStore, useMcpStore, useSettingsStore: useScopedSettings } = scope
  const locale = currentLocale()
  const pluginPublisher = usePluginPublisher()
  const q = query.trim()

  const keptServers = useKeptServers(q)
  const mcpChecks = useMarketplaceStore((s) => s.mcpChecks)
  const connections = useMarketplaceStore((s) => s.connections)
  const mcpStatus = useMcpStore((s) => s.status)
  const keptSkills = useScopedSettings((s) => s.settings.marketplace.skills)
  const installedPlugins = useInstalledPlugins()
  const localDesktop = scope.hostId === null && !isWeb
  const nativeAll = useNativePlugins()
  const { entries: allWorkflows } = useWorkflows()
  const localThemesState = useThemesStore((s) => s.state)

  const installedThemes = scope.hostId === null ? localThemesState.installed : EMPTY_THEMES
  const chosenThemeId = scope.hostId === null ? localThemesState.chosen : null

  return useMemo(() => {
    const emptyCounts: Record<DiscoverKind, number> = {
      all: 0,
      plugins: 0,
      skills: 0,
      mcp: 0,
      workflow: 0,
      themes: 0,
    }
    if (!q) return { items: [], counts: emptyCounts, total: 0 }

    const items: InstalledSearchItem[] = []

    // Installed Tutti plugins
    for (const plugin of installedPlugins ?? []) {
      const title = pluginTitle(plugin.contents, locale)
      const desc = pluginDescription(plugin.contents, locale)
      if (!matchesText([title, desc, plugin.contents.name, pluginPublisher(plugin)], q)) continue
      const state = pluginState(plugin)
      const warnText =
        state === 'needsSetup'
          ? t('redesign.installed.needsSetup')
          : state === 'error'
            ? t('redesign.installed.stopped')
            : pluginUpdatePending(plugin)
              ? t('redesign.installed.updateNeedsReview')
              : null
      items.push({
        key: `plugin:${plugin.id}`,
        discoverKey:
          plugin.source.kind === 'kettu'
            ? itemKey({ kind: 'community', id: plugin.source.id })
            : itemKey({ kind: 'plugin', id: plugin.id }),
        kind: 'plugins',
        name: title,
        tile: (
          <ItemTile
            subject={kettuPluginSubject({
              name: plugin.contents.name,
              icon: plugin.contents.icon,
            })}
          />
        ),
        off: !plugin.enabled,
        status: warnText ? (
          <>
            <span className="mk4-r__warn">
              <Icon icon={Alert02Icon} size={13} />
              <span>{warnText}</span>
            </span>
            <span>· {t('kind.plugin')}</span>
          </>
        ) : plugin.enabled ? (
          <>
            <span className="mk4-r__ok" aria-hidden="true" />
            <span>
              {t('kind.plugin')} · {t('mcp.page.on')}
            </span>
          </>
        ) : (
          <span>
            {t('kind.plugin')} · {t('mcp.page.off')}
          </span>
        ),
        end: (
          <SettingSwitch
            label={title}
            checked={plugin.enabled}
            onChange={(on) => void setPluginOn(scope, plugin, on)}
          />
        ),
        onOpen: () => openPluginPage(plugin.id),
      })
    }

    // Installed native plugins (local desktop only)
    if (localDesktop) {
      for (const native of nativeAll.plugins) {
        if (native.installState === 'not-installed') continue
        const texts = nativePluginLocaleText(native.manifest, locale)
        if (
          !matchesText(
            [
              native.manifest.name,
              texts.title,
              texts.description,
              native.platformLabel,
              native.manifest.publisher,
            ],
            q,
          )
        ) {
          continue
        }
        const failed = native.runState.state === 'failed'
        items.push({
          key: `native:${native.id}`,
          discoverKey: nativePluginItemKey(native.id),
          kind: 'plugins',
          name: texts.title,
          tile: <NativePluginIcon id={native.id} size="row" />,
          off: !native.enabled,
          status: failed ? (
            <>
              <span className="mk4-r__warn">
                <Icon icon={Alert02Icon} size={13} />
                <span>{t('nativePlugins.state.failed')}</span>
              </span>
              <span>· {t('kind.plugin')}</span>
            </>
          ) : native.enabled ? (
            <>
              <span className="mk4-r__ok" aria-hidden="true" />
              <span>
                {t('kind.plugin')} · {t('mcp.page.on')}
              </span>
            </>
          ) : (
            <span>
              {t('kind.plugin')} · {t('mcp.page.off')}
            </span>
          ),
          end: (
            <SettingSwitch
              label={texts.title}
              checked={native.enabled}
              onChange={(on) => {
                void window.tutti.nativePlugins
                  .setEnabled(native.id, on)
                  .catch((err) =>
                    toast(
                      t('nativePlugins.toast.failed', { error: errorMessage(err) }),
                      undefined,
                      { tone: 'warning' },
                    ),
                  )
              }}
            />
          ),
          onOpen: () =>
            openMarketplace({
              item: nativePluginItemKey(native.id),
              tab: 'installed',
              hostId: null,
            }),
        })
      }
    }

    // Installed MCP servers
    const runtimeByName = new Map(
      (mcpStatus?.servers ?? []).map((entry) => [entry.name, entry] as const),
    )
    for (const { server, listing } of keptServers) {
      const conn = connections?.[server.id]
      const check = mcpState(server, mcpChecks[server.id], conn)
      const live = runtimeByName.get(server.name)
      const toolCount = live?.tools.length ?? 0
      const needsSignIn = server.on && check?.state === 'needs-sign-in'
      const hasError = server.on && check?.state === 'error'
      const warnText = hasError
        ? t('redesign.installed.connError')
        : needsSignIn
          ? t(
              conn?.state === 'needs-reconnect'
                ? 'redesign.installed.signInExpired'
                : 'redesign.installed.needsSignIn',
            )
          : null

      const okDetails =
        toolCount > 0
          ? `${t('kind.mcp')} · ${t('installedView.connectedTools', { count: toolCount })}`
          : `${t('kind.mcp')} · ${live?.running ? t('mcp.state.connected') : t('mcp.page.on')}`

      items.push({
        key: `mcp:${server.id}`,
        discoverKey: keptItemKey('mcp', server.id),
        kind: 'mcp',
        name: server.title,
        tile: <ItemTile subject={serverSubject({ ...listing, spec: server.spec })} />,
        off: !server.on,
        status: warnText ? (
          <>
            <span className="mk4-r__warn">
              <Icon icon={Alert02Icon} size={13} />
              <span>{warnText}</span>
            </span>
            <span>· {t('kind.mcp')}</span>
          </>
        ) : server.on && check?.state === 'disconnected' ? (
          <span>{t('market.is.notConnected')}</span>
        ) : server.on ? (
          <>
            <span className="mk4-r__ok" aria-hidden="true" />
            <span>{okDetails}</span>
          </>
        ) : (
          <span>
            {t('kind.mcp')} · {t('mcp.page.off')}
          </span>
        ),
        end: (
          <SettingSwitch
            label={server.title}
            checked={server.on}
            onChange={(on) => void setServerOn(scope, server.id, on)}
          />
        ),
        onOpen: () => openMarketplace({ item: keptItemKey('mcp', server.id), tab: 'installed' }),
      })
    }

    // Installed skills
    for (const skill of keptSkills) {
      const title = skill.name
      if (
        !matchesText(
          [skill.name, skill.name.replace(/[-_]+/g, ' '), skill.description, skill.origin],
          q,
        )
      )
        continue
      items.push({
        key: `skill:${skill.id}`,
        discoverKey: keptItemKey('skill', skill.id),
        kind: 'skills',
        name: title,
        tile: <ItemTile subject={skillSubject(skill.name)} />,
        off: !skill.on,
        status: skill.on ? (
          <>
            <span className="mk4-r__ok" aria-hidden="true" />
            <span>
              {t('kind.skill')} · {t('mcp.page.on')}
            </span>
          </>
        ) : (
          <span>
            {t('kind.skill')} · {t('mcp.page.off')}
          </span>
        ),
        end: (
          <SettingSwitch
            label={title}
            checked={skill.on}
            onChange={(on) => void setSkillOn(scope, skill.id, on)}
          />
        ),
        onOpen: () => openMarketplace({ item: keptItemKey('skill', skill.id), tab: 'installed' }),
      })
    }

    // Installed workflows
    for (const entry of allWorkflows) {
      if (!workflowMatches(entry, q, locale)) continue
      const name = workflowName(entry, locale)
      const wfState = workflowState(entry)
      const warnText = wfState !== 'ready' ? t(`workflow.state.${wfState}`) : null
      const workflowOn = entry.enabled !== false
      items.push({
        key: `wf:${entry.id}`,
        discoverKey:
          entry.origin?.kind === 'community'
            ? itemKey({ kind: 'community', id: entry.origin.listingId })
            : itemKey({ kind: 'workflow', id: entry.id }),
        kind: 'workflow',
        name,
        tile: <ItemTile subject={workflowSubject(entry)} />,
        off: !workflowOn,
        status: warnText ? (
          <>
            <span className="mk4-r__warn">
              <Icon icon={Alert02Icon} size={13} />
              <span>{warnText}</span>
            </span>
            <span>· {t('kind.workflow')}</span>
          </>
        ) : workflowOn ? (
          <>
            <span className="mk4-r__ok" aria-hidden="true" />
            <span>
              {t('kind.workflow')} · {t('mcp.page.on')}
            </span>
          </>
        ) : (
          <span>
            {t('kind.workflow')} · {t('mcp.page.off')}
          </span>
        ),
        end: (
          <SettingSwitch
            label={name}
            checked={workflowOn}
            onChange={(on) => void setWorkflowEnabled(scope, entry.id, on)}
          />
        ),
        onOpen: () =>
          openMarketplace({ item: itemKey({ kind: 'workflow', id: entry.id }), tab: 'installed' }),
      })
    }

    // Installed themes (never a switch — In use / Use)
    const applyTheme = (id: string) => {
      void useSettingsStore
        .getState()
        .update({ appearance: { colorTheme: id } })
        .catch((err) => toast(errorMessage(err), undefined, { tone: 'warning' }))
    }

    if (scope.hostId === null && matchesText(['Tutti', 'default'], q)) {
      const active = chosenThemeId === BUILTIN_THEME_ID
      items.push({
        key: `theme:${BUILTIN_THEME_ID}`,
        discoverKey: itemKey({ kind: 'theme', id: BUILTIN_THEME_ID }),
        kind: 'themes',
        name: 'Tutti',
        tile: <ThemePreview compact className="size-8 rounded-[9px]" />,
        off: false,
        status: (
          <span>
            {t('kind.theme')} · {t('kettu.builtIn')}
          </span>
        ),
        end: active ? (
          <span className="mk4-inuse">{t('themes.inUse')}</span>
        ) : (
          <GetPill
            state="use"
            label={t('themes.use')}
            ariaLabel={t('row.action', { action: t('themes.use'), name: 'Tutti' })}
            onClick={() => applyTheme(BUILTIN_THEME_ID)}
          />
        ),
        onOpen: () =>
          openMarketplace({
            item: itemKey({ kind: 'theme', id: BUILTIN_THEME_ID }),
            tab: 'installed',
          }),
      })
    }

    for (const theme of installedThemes) {
      if (
        !matchesText(
          [
            theme.theme.name,
            theme.theme.author,
            theme.theme.description,
            theme.plugin?.title,
            theme.marketplace?.handle,
          ],
          q,
        )
      ) {
        continue
      }
      const active = scope.hostId === null && chosenThemeId === theme.id
      items.push({
        key: `theme:${theme.id}`,
        discoverKey: theme.marketplace
          ? itemKey({ kind: 'community', id: theme.marketplace.listingId })
          : itemKey({ kind: 'theme', id: theme.id }),
        kind: 'themes',
        name: theme.theme.name,
        tile: (
          <ThemePreview
            light={theme.theme.light?.colors}
            dark={theme.theme.dark?.colors}
            compact
            className="size-8 rounded-[9px]"
          />
        ),
        off: false,
        status: (
          <span>
            {t('kind.theme')}
            {active ? ` · ${t('themes.inUse')}` : ''}
          </span>
        ),
        end:
          scope.hostId === null ? (
            active ? (
              <span className="mk4-inuse">{t('themes.inUse')}</span>
            ) : (
              <GetPill
                state="use"
                label={t('themes.use')}
                ariaLabel={t('row.action', {
                  action: t('themes.use'),
                  name: theme.theme.name,
                })}
                onClick={() => applyTheme(theme.id)}
              />
            )
          ) : null,
        onOpen: () =>
          openMarketplace({ item: itemKey({ kind: 'theme', id: theme.id }), tab: 'installed' }),
      })
    }

    const counts: Record<DiscoverKind, number> = { ...emptyCounts }
    for (const item of items) {
      counts.all += 1
      counts[item.kind] += 1
    }

    return { items, counts, total: items.length }
  }, [
    q,
    installedPlugins,
    localDesktop,
    nativeAll.plugins,
    keptServers,
    mcpChecks,
    connections,
    mcpStatus,
    keptSkills,
    allWorkflows,
    installedThemes,
    chosenThemeId,
    locale,
    pluginPublisher,
    scope,
    t,
  ])
}
