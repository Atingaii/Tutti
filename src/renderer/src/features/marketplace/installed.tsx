// Adapted from https://github.com/KettuAI/Kettu/blob/v0.2.0/src/renderer/src/features/marketplace/installed.tsx
import { useEffect, useMemo, useState } from 'react'
import {
  ArrowRight01Icon,
  ComputerTerminal01Icon,
  PackageIcon,
  PaintBoardIcon,
  Search01Icon,
} from '@hugeicons/core-free-icons'
import { useTranslation } from 'react-i18next'
import { type MarketServer, type MarketSkill } from '@shared/marketplace'
import { MCP_TERMINAL_APPS, terminalApp, type McpTerminalRow } from '@shared/mcp-terminal'
import {
  nativePluginLocaleText,
  PROTOCOL_BRIDGE_PLUGIN_ID,
  type NativePluginRecord,
} from '@shared/native-plugins'
import {
  missingSettings,
  pluginState,
  pluginUpdatePending,
  type InstalledTuttiPlugin,
} from '@shared/plugins'
import type { AgentId } from '@shared/thread'
import type { WireWorkflowEntry } from '@shared/workflow'
import { Icon } from '@renderer/components/affect/app-shell'
import { Button } from '@renderer/components/affect/button'
import { AgentMark } from '@renderer/components/agents/agent-mark'
import { BrandIcon } from '@renderer/components/brand'
import { toast } from '@renderer/components/ui/toast'
import { SettingSwitch } from '@renderer/features/settings/controls'
import { errorMessage } from '@renderer/lib/host'
import { currentLocale } from '@renderer/lib/i18n'
import { isWeb } from '@renderer/lib/platform'
import { useHostScope } from '@renderer/stores/host-scope'
import { useThemesStore } from '@renderer/stores/themes'
import { openMarketplace, type MarketplaceInstalledTab } from '@renderer/stores/view'
import { setServerOn, setSkillOn } from './actions'
import { buildDiscoverAllSections } from './discover-model'
import { useAgentName, useKeptServers, useMcpState, useMcpToolChanges } from './hooks'
import { buildAgentImportSummary, formatSourceList } from './import-model'
import { InstalledAvatarPacksSection } from './avatar-packs-ui'
import {
  avatarPackHostKey,
  EMPTY_AVATAR_PACKS,
  useAvatarPacksStore,
} from '@renderer/stores/avatar-packs'
import { InstalledThemesSection } from './installed-themes'
import { useUpdates } from './use-installed-updates'
import { InstalledUpdates, type AttentionEntry } from './installed-updates'
import { FilterBar, PageHeading, Shelf, type MarketFilter } from './market-ui'
import { AgentsUse, InstalledRow, RowList } from './installed-list'
import { useHostName } from '@renderer/stores/window-host'
import { useCards, loadCards, setCardEnabled } from '@renderer/stores/market-cards'
import { cardDescription, cardName, type InstalledCard } from '@shared/market-cards'
import { LayoutTable01Icon } from '@hugeicons/core-free-icons'
import './market-installed.css'
import { DiscoverCard } from './market-card'
import { mcpState } from './mcp-state'
import { McpSignIn } from './mcp-library'
import { DriftDialog } from './mcp-terminal'
import { McpToolChangesDialog } from './mcp-tool-changes'
import { itemKey, keptItemKey, matchesText, type Listing } from './model'
import { nativePluginItemKey, useNativePlugins } from './native-plugin-hooks'
import { NativePluginIcon } from './native-plugin-icon'
import { setPluginOn } from './plugin-actions'
import { useInstalledPlugins, usePluginItemOff, usePluginPublisher } from './plugin-hooks'
import { PluginUpdateDialog } from './plugin-install'
import { openPluginPage } from './plugin-landing'
import { missingWords, pluginDescription, pluginTitle } from './plugin-model'
import { KETTU_ITEM } from './published-keys'
import { SkeletonRows } from './rows'
import { kettuPluginSubject, serverSubject, skillSubject, workflowSubject } from './tile-art'
import { ItemTile } from './tiles'
import { setWorkflowEnabled, useWorkflows } from './workflow-actions'
import { listingOrigin, workflowMatches, workflowName, workflowState } from './workflow-model'

type InstalledKindFilter = Exclude<MarketplaceInstalledTab, 'commands' | 'overview'> | 'all'

function subtabToFilter(subtab: MarketplaceInstalledTab): InstalledKindFilter {
  return subtab === 'overview' || subtab === 'commands' ? 'all' : subtab
}

/** Shared agent switch row reused by BuiltinServerPage. */
export function AgentSwitchRow({
  agentId,
  off,
  set,
}: {
  agentId: AgentId
  off: boolean
  set: (agentId: AgentId, on: boolean) => void
}) {
  const { t } = useTranslation('marketplace')
  const { useAgentsStore } = useHostScope()
  const status = useAgentsStore((s) => s.byId[agentId])
  const name = status?.name ?? agentId
  const active = status?.kettuServer.active ?? null
  const runs = status?.kettuServer.runs ?? !off
  const takesNone = status?.capabilities.mcpHttp === false
  const note = takesNone
    ? t('kettu.agent.takesNone', { name })
    : active !== null && active !== runs
      ? t('kettu.agent.nextStart', { name })
      : null
  return (
    <div className="k-mkt-switch-row" data-disabled={takesNone || undefined}>
      <AgentMark agent={agentId} size={16} dot={null} />
      <span className="k-mkt-switch-row__text">
        <span className="k-mkt-agents__name">{name}</span>
        {note && <small>{note}</small>}
      </span>
      {!takesNone && (
        <SettingSwitch
          label={t('kettu.agent.switch', { name })}
          checked={!off}
          onChange={(on) => set(agentId, on)}
        />
      )}
    </div>
  )
}

export function InstalledView({
  query,
  subtab,
  onSubtabChange,
  onOpenImport,
  onOpenDiscover,
}: {
  query: string
  subtab: MarketplaceInstalledTab
  onSubtabChange: (next: MarketplaceInstalledTab) => void
  onOpenImport: () => void
  onOpenDiscover: () => void
}) {
  const { t } = useTranslation(['marketplace', 'common'])
  const scope = useHostScope()
  const { useMcpStore, useMarketplaceStore, useSettingsStore } = scope
  const hostName = useHostName()
  const cards = useCards(scope.hostId)
  useEffect(() => {
    void loadCards(scope.hostId)
  }, [scope.hostId])
  const loadMcp = useMcpStore((s) => s.load)
  const locale = currentLocale()
  const filteredCards = useMemo(
    () =>
      (cards ?? []).filter((card) =>
        matchesText([card.ref, cardName(card, locale), cardDescription(card, locale)], query),
      ),
    [cards, query, locale],
  )
  const agentName = useAgentName()
  const pluginPublisher = usePluginPublisher()

  useEffect(() => {
    void loadMcp()
  }, [loadMcp])
  useEffect(() => {
    const store = useMarketplaceStore.getState()
    store.visitAuxiliary({ installed: true })
    if (!store.skills && !store.skillsLoading) void store.loadSkills(false, true)
    if (!store.terminal) void store.loadTerminal()
    if (!store.discovery && !store.discoveryLoading) void store.loadDiscovery()
  }, [useMarketplaceStore])

  const filter = subtabToFilter(subtab)
  const packs = useAvatarPacksStore(
    (s) => s.packsByHost[avatarPackHostKey(scope.hostId)] ?? EMPTY_AVATAR_PACKS,
  )
  const refreshPacks = useAvatarPacksStore((s) => s.refresh)
  useEffect(() => {
    void refreshPacks(scope.hostId)
  }, [scope.hostId, refreshPacks])
  const packCount = packs.filter((p) => matchesText([p.name, p.description, p.id], query)).length

  const servers = useKeptServers(query)
  const keptSkills = useSettingsStore((s) => s.settings.marketplace.skills)
  const filteredSkills = useMemo(
    () =>
      keptSkills.filter((skill) =>
        matchesText(
          [skill.name, skill.name.replace(/[-_]+/g, ' '), skill.description, skill.origin],
          query,
        ),
      ),
    [keptSkills, query],
  )
  const skillsData = useMarketplaceStore((s) => s.skills)
  const mcpChecks = useMarketplaceStore((s) => s.mcpChecks)
  const connections = useMarketplaceStore((s) => s.connections)
  const toolChangesMap = useMarketplaceStore((s) => s.mcpToolChanges)
  const discovery = useMarketplaceStore((s) => s.discovery)
  const terminalRows = useMarketplaceStore((s) => s.terminal)
  const catalog = useMarketplaceStore((s) => s.catalog)
  const communityPages = useMarketplaceStore((s) => s.communityPages)
  const installedPlugins = useInstalledPlugins()
  const pluginsError = useMarketplaceStore((s) => s.pluginsError)
  const pluginsLoading = installedPlugins === null && !pluginsError
  const filteredPlugins = useMemo(
    () =>
      (installedPlugins ?? []).filter((plugin) =>
        matchesText(
          [
            pluginTitle(plugin.contents, locale),
            pluginDescription(plugin.contents, locale),
            plugin.contents.name,
            pluginPublisher(plugin),
          ],
          query,
        ),
      ),
    [installedPlugins, locale, pluginPublisher, query],
  )

  const localDesktop = scope.hostId === null && !isWeb
  const nativeAll = useNativePlugins()
  const nativeInstalled = useMemo(
    () =>
      localDesktop
        ? nativeAll.plugins.filter((item) => {
            if (item.installState === 'not-installed') return false
            const texts = nativePluginLocaleText(item.manifest, locale)
            return matchesText(
              [
                item.manifest.name,
                texts.title,
                texts.description,
                item.platformLabel,
                item.manifest.publisher,
              ],
              query,
            )
          })
        : [],
    [localDesktop, nativeAll.plugins, locale, query],
  )

  const { entries: allWorkflows, loaded: workflowsLoaded } = useWorkflows()
  const updates = useUpdates(allWorkflows)
  const filteredWorkflows = useMemo(
    () => allWorkflows.filter((entry) => workflowMatches(entry, query, locale)),
    [allWorkflows, query, locale],
  )
  const themesState = useThemesStore((s) => s.state)
  const installedThemes = themesState.installed
  const failedTheme = scope.hostId === null ? themesState.failed : null

  const [reviewServerId, setReviewServerId] = useState<string | null>(null)
  const [updatePluginId, setUpdatePluginId] = useState<string | null>(null)
  const [driftRow, setDriftRow] = useState<McpTerminalRow | null>(null)

  const importSummary = useMemo(
    () =>
      buildAgentImportSummary(
        discovery,
        skillsData?.own,
        keptSkills,
        agentName,
        t('marketplace:mcp.project'),
        locale,
      ),
    [discovery, skillsData?.own, keptSkills, agentName, t, locale],
  )

  // Build "Needs attention" rows matching the orange count badge.
  const attentionRows = useMemo<AttentionEntry[]>(() => {
    const rows: AttentionEntry[] = []
    for (const { server, listing } of servers) {
      const conn = connections?.[server.id]
      const check = mcpState(server, mcpChecks[server.id], conn)
      const openServer = () =>
        openMarketplace({ item: keptItemKey('mcp', server.id), tab: 'installed' })
      if (server.on) {
        if (check?.state === 'error') {
          rows.push({
            key: `mcp-err:${server.id}`,
            tile: <ItemTile subject={serverSubject({ ...listing, spec: server.spec })} />,
            title: server.title,
            marker: t('marketplace:redesign.installed.connError'),
            note: t('marketplace:mcp.fix.' + check.reason, {
              defaultValue: t('marketplace:redesign.installed.connErrorNote'),
            }),
            action: (
              <Button
                size="sm"
                variant="secondary"
                onClick={() =>
                  void scope
                    .request('market.checkMcp', { serverId: server.id })
                    .catch(() =>
                      toast(t('marketplace:mcp.checkFailed'), undefined, { tone: 'warning' }),
                    )
                }
              >
                {t('common:actions.retry')}
              </Button>
            ),
            onOpen: openServer,
          })
        } else if (check?.state === 'needs-sign-in') {
          const expired = conn?.state === 'needs-reconnect'
          rows.push({
            key: `mcp-auth:${server.id}`,
            tile: <ItemTile subject={serverSubject({ ...listing, spec: server.spec })} />,
            title: server.title,
            marker: t(
              expired
                ? 'marketplace:redesign.installed.signInExpired'
                : 'marketplace:redesign.installed.needsSignIn',
            ),
            note: t('marketplace:redesign.installed.signInNote', { name: server.title }),
            action: <McpSignIn server={server} />,
            onOpen: openServer,
          })
        }
      }
      const changes = toolChangesMap[server.id]
      if (changes) {
        const count = changes.added.length + changes.changed.length + changes.removed.length
        rows.push({
          key: `mcp-tools:${server.id}`,
          tile: <ItemTile subject={serverSubject({ ...listing, spec: server.spec })} />,
          title: server.title,
          marker: t('marketplace:redesign.installed.toolsChanged', { count: Math.max(count, 1) }),
          note: t('marketplace:redesign.installed.toolsChangedNote'),
          action: (
            <Button size="sm" variant="secondary" onClick={() => setReviewServerId(server.id)}>
              {t('marketplace:mcp.review')}
            </Button>
          ),
          onOpen: openServer,
        })
      }
    }

    for (const plugin of installedPlugins ?? []) {
      const title = pluginTitle(plugin.contents, locale)
      const state = pluginState(plugin)
      const openPlugin = () => openPluginPage(plugin.id)
      if (state === 'needsSetup') {
        const missing = missingSettings(plugin)
        rows.push({
          key: `plugin-setup:${plugin.id}`,
          tile: (
            <ItemTile
              subject={kettuPluginSubject({
                name: plugin.contents.name,
                icon: plugin.contents.icon,
              })}
            />
          ),
          title,
          marker: t('marketplace:redesign.installed.needsSetup'),
          note: t('marketplace:plugin.page.missing', { what: missingWords(missing) }),
          action: (
            <Button
              size="sm"
              variant="secondary"
              onClick={() => openPluginPage(plugin.id, { setup: true })}
            >
              {t('marketplace:plugin.row.setUp')}
            </Button>
          ),
          onOpen: openPlugin,
        })
      } else if (state === 'error') {
        rows.push({
          key: `plugin-error:${plugin.id}`,
          tile: (
            <ItemTile
              subject={kettuPluginSubject({
                name: plugin.contents.name,
                icon: plugin.contents.icon,
              })}
            />
          ),
          title,
          marker: t('marketplace:redesign.installed.stopped'),
          note: t('marketplace:plugin.page.crashed'),
          action: (
            <Button size="sm" variant="secondary" onClick={openPlugin}>
              {t('marketplace:mcp.review')}
            </Button>
          ),
          onOpen: openPlugin,
        })
      }
      if (pluginUpdatePending(plugin)) {
        rows.push({
          key: `plugin-held:${plugin.id}`,
          tile: (
            <ItemTile
              subject={kettuPluginSubject({
                name: plugin.contents.name,
                icon: plugin.contents.icon,
              })}
            />
          ),
          title,
          marker: t('marketplace:redesign.installed.updateNeedsReview'),
          note: t('marketplace:plugin.row.asksNote'),
          action: (
            <Button size="sm" variant="secondary" onClick={() => setUpdatePluginId(plugin.id)}>
              {t('marketplace:mcp.review')}
            </Button>
          ),
          onOpen: openPlugin,
        })
      }
    }

    for (const native of nativeInstalled) {
      if (native.runState.state !== 'failed') continue
      const texts = nativePluginLocaleText(native.manifest, locale)
      const openNative = () =>
        openMarketplace({ item: nativePluginItemKey(native.id), tab: 'installed', hostId: null })
      rows.push({
        key: `native-err:${native.id}`,
        tile: <NativePluginIcon id={native.id} size="row" />,
        title: texts.title,
        marker: t('marketplace:nativePlugins.state.failed'),
        note: native.runState.detail ?? t('marketplace:redesign.installed.nativeFailedNote'),
        action: (
          <Button
            size="sm"
            variant="secondary"
            onClick={() => {
              void window.tutti.nativePlugins
                .restart(native.id)
                .then(() =>
                  toast(
                    t('marketplace:nativePlugins.toast.restarted', { name: texts.title }),
                    undefined,
                    {
                      tone: 'success',
                    },
                  ),
                )
                .catch((err) =>
                  toast(
                    t('marketplace:nativePlugins.toast.failed', { error: errorMessage(err) }),
                    undefined,
                    { tone: 'warning' },
                  ),
                )
            }}
          >
            {t('marketplace:nativePlugins.restart')}
          </Button>
        ),
        onOpen: openNative,
      })
    }

    for (const row of terminalRows ?? []) {
      if (!row.on || row.changed <= 0) continue
      const app = terminalApp(row.target)
      const label = app ? MCP_TERMINAL_APPS[app] : agentName(row.target as AgentId)
      rows.push({
        key: `terminal-drift:${row.target}`,
        tile: (
          <span className="mx-icon-tile">
            <Icon icon={ComputerTerminal01Icon} size={18} />
          </span>
        ),
        title: label,
        marker: t('marketplace:mcpTerminal.changed', { count: row.changed }),
        note: t('marketplace:redesign.installed.terminalDriftNote'),
        action: (
          <Button size="sm" variant="secondary" onClick={() => setDriftRow(row)}>
            {t('marketplace:mcp.review')}
          </Button>
        ),
        onOpen: () => setDriftRow(row),
      })
    }

    if (failedTheme && filter !== 'themes') {
      rows.push({
        key: `theme-failed:${failedTheme.id}`,
        tile: (
          <span className="mx-icon-tile">
            <Icon icon={PaintBoardIcon} size={18} />
          </span>
        ),
        title: failedTheme.id,
        marker: t('marketplace:themes.loadFailedMarker'),
        note: t('marketplace:themes.loadFailedAttentionNote'),
        action: (
          <Button size="sm" variant="secondary" onClick={() => onSubtabChange('themes')}>
            {t('marketplace:mcp.review')}
          </Button>
        ),
        onOpen: () => onSubtabChange('themes'),
      })
    }

    return rows
  }, [
    servers,
    mcpChecks,
    connections,
    toolChangesMap,
    installedPlugins,
    nativeInstalled,
    terminalRows,
    failedTheme,
    filter,
    onSubtabChange,
    locale,
    agentName,
    scope,
    t,
  ])

  const pluginsCount = filteredPlugins.length + nativeInstalled.length
  const skillsCount = filteredSkills.length
  const mcpCount = servers.length
  const workflowsCount = filteredWorkflows.length
  const themesCount = useMemo(() => {
    const q = query.trim()
    if (!q) return installedThemes.length
    return installedThemes.filter((item) =>
      matchesText(
        [
          item.theme.name,
          item.theme.author,
          item.theme.description,
          item.plugin?.title,
          item.marketplace?.handle,
        ],
        q,
      ),
    ).length
  }, [installedThemes, query])
  const extensionsCount = pluginsCount + skillsCount + mcpCount + workflowsCount
  const appearanceCount = themesCount + packCount
  const totalCount = extensionsCount + appearanceCount + filteredCards.length

  const starterCards = useMemo(() => {
    if (totalCount > 0) return []
    const sections = buildDiscoverAllSections({
      catalog,
      catalogPending: false,
      skills: skillsData,
      skillsPending: false,
      workflows: allWorkflows,
      workflowsPending: !workflowsLoaded,
      nativePlugins: [],
      search: null,
      communityPages,
    })
    const featured = sections.find((section) => section.id === 'featured') ?? sections[0]
    return (featured?.entries ?? []).slice(0, 3)
  }, [totalCount, catalog, skillsData, allWorkflows, workflowsLoaded, communityPages])

  const loadingInitial =
    filter !== 'themes' && pluginsLoading && !workflowsLoaded && totalCount === 0

  if (loadingInitial) {
    return <SkeletonRows rows={4} />
  }

  const reviewServer = reviewServerId
    ? (servers.find(({ server }) => server.id === reviewServerId)?.server ?? null)
    : null
  const updatePlugin = updatePluginId
    ? ((installedPlugins ?? []).find((plugin) => plugin.id === updatePluginId) ?? null)
    : null

  const filters: MarketFilter[] = [
    { id: 'mcp', label: t('marketplace:market.kinds.mcp'), count: mcpCount },
    { id: 'skills', label: t('marketplace:market.kinds.skills'), count: skillsCount },
    { id: 'workflows', label: t('marketplace:market.kinds.workflow'), count: workflowsCount },
    { id: 'plugins', label: t('marketplace:market.kinds.plugins'), count: pluginsCount },
    { id: 'themes', label: t('marketplace:market.kinds.themes'), count: appearanceCount },
    { id: 'cards', label: t('marketplace:market.kinds.cards'), count: filteredCards.length },
    { id: 'builtin', label: t('marketplace:market.kinds.builtin') },
  ]
  for (const chip of filters) {
    const key = chip.id === 'workflows' ? 'wf' : chip.id.replace(/s$/, '')
    if (
      attentionRows.some(
        (row) =>
          row.key.startsWith(key + '-') ||
          (key === 'plugin' && row.key.startsWith('native-')) ||
          (key === 'mcp' && row.key.startsWith('terminal-')),
      )
    )
      chip.dot = 'warn'
    else if (updates.items.some((item) => item.key.startsWith(key + ':'))) chip.dot = 'new'
  }

  const builtinSkillCount = skillsData?.builtIn?.length ?? 0
  const builtInHeading = t('marketplace:redesign.installed.builtIntoKettu')
  const builtInSummary =
    builtinSkillCount > 0
      ? t('marketplace:redesign.installed.builtInSummaryWithSkills', {
          count: builtinSkillCount,
        })
      : t('marketplace:redesign.installed.builtInSummary')
  const showBuiltIn =
    (filter === 'all' || filter === 'builtin') &&
    matchesText(
      [
        'Tutti',
        'MCP',
        'skills',
        builtInHeading,
        builtInSummary,
        ...(skillsData?.builtIn?.map((skill) => skill.name) ?? []),
      ],
      query,
    )

  const importSources = formatSourceList(importSummary.sourceNames, locale)
  const selected = filters.find((chip) => chip.id === filter)
  const visible = (kind: InstalledKindFilter) => filter === 'all' || filter === kind
  return (
    <div className="mkt mkt-installed">
      <PageHeading
        title={t('marketplace:market.nav.installed')}
        line={t('marketplace:market.installed.line', { computer: hostName(scope.hostId) })}
      />
      <FilterBar
        label={t('marketplace:market.nav.installed')}
        filters={filters}
        value={selected?.id}
        onChange={(id) => onSubtabChange((id ?? 'overview') as MarketplaceInstalledTab)}
        end={
          <InstalledUpdates
            key={scope.hostId}
            data={updates}
            waiting={attentionRows}
            asking={!!(updatePlugin || reviewServer || driftRow)}
          />
        }
      />
      <div className="mkt-list">
        {filter === 'all' && totalCount === 0 && !query.trim() && (
          <>
            <div className="mx-empty">
              <Icon icon={PackageIcon} size={28} />
              <h2>{t('marketplace:redesign.empty.title')}</h2>
              <p>{t('marketplace:redesign.empty.body')}</p>
              <div className="mx-empty__acts">
                {importSummary.total > 0 && (
                  <Button size="md" variant="primary" onClick={onOpenImport}>
                    {t('marketplace:redesign.empty.importFromAgents', {
                      count: importSummary.total,
                    })}
                  </Button>
                )}
                <Button
                  size="md"
                  variant={importSummary.total > 0 ? 'secondary' : 'primary'}
                  onClick={onOpenDiscover}
                >
                  {t('marketplace:redesign.empty.browseDiscover')}
                </Button>
              </div>
            </div>

            {starterCards.length > 0 && (
              <section className="mx-sec">
                <div className="mx-sec__head">
                  <h2>{t('marketplace:redesign.empty.startWith')}</h2>
                </div>
                <div className="mx-grid">
                  {starterCards.map((card) => (
                    <DiscoverCard key={card.key} entry={card} tab="installed" />
                  ))}
                </div>
              </section>
            )}
          </>
        )}
        {selected?.count === 0 && filter !== 'themes' && (
          <div className="mx-empty">
            <p>{t('marketplace:market.installed.empty')}</p>
            <Button size="sm" variant="secondary" onClick={onOpenDiscover}>
              {t('marketplace:market.installed.browse')}
            </Button>
          </div>
        )}
        {visible('mcp') && mcpCount > 0 && (
          <Shelf title={t('marketplace:market.kinds.mcp')} note={mcpCount}>
            <RowList>
              {servers.map(({ server, listing }) => (
                <InstalledMcpRow key={server.id} server={server} listing={listing} />
              ))}
            </RowList>
          </Shelf>
        )}
        {visible('skills') && skillsCount > 0 && (
          <Shelf title={t('marketplace:market.kinds.skills')} note={skillsCount}>
            <RowList>
              {filteredSkills.map((skill) => (
                <InstalledSkillRow key={skill.id} skill={skill} />
              ))}
            </RowList>
          </Shelf>
        )}
        {visible('workflows') && workflowsCount > 0 && (
          <Shelf title={t('marketplace:market.kinds.workflow')} note={workflowsCount}>
            <RowList>
              {filteredWorkflows.map((entry) => (
                <InstalledWorkflowRow key={entry.id} entry={entry} />
              ))}
            </RowList>
          </Shelf>
        )}
        {visible('plugins') && pluginsCount > 0 && (
          <Shelf title={t('marketplace:market.kinds.plugins')} note={pluginsCount}>
            <RowList>
              {filteredPlugins.map((plugin) => (
                <InstalledPluginRow key={plugin.id} plugin={plugin} />
              ))}
              {nativeInstalled.map((native) => (
                <InstalledNativePluginRow key={native.id} plugin={native} />
              ))}
            </RowList>
          </Shelf>
        )}
        {filter === 'themes' && <InstalledThemesSection query={query} />}

        {filter === 'all' && themesCount > 0 && (
          <InstalledThemesSection
            query={query}
            compact
            onOpenAllThemes={() => onSubtabChange('themes')}
          />
        )}

        {(filter === 'all' || filter === 'themes') && (
          <InstalledAvatarPacksSection query={query} compact={filter === 'all'} />
        )}

        {visible('cards') && filteredCards.length > 0 && (
          <Shelf title={t('marketplace:market.kinds.cards')} note={filteredCards.length}>
            <RowList>
              {filteredCards.map((card) => (
                <InstalledCardRow key={card.ref} card={card} />
              ))}
            </RowList>
          </Shelf>
        )}
        <div className="mkt-footer">
          {totalCount > 0 &&
            (filter === 'all' || filter === 'skills' || filter === 'mcp') &&
            importSummary.total > 0 && (
              <div className="mx-note" role="status">
                <Icon icon={Search01Icon} size={15} />
                <span className="mx-note__text">
                  <b>
                    {importSources
                      ? t('marketplace:redesign.installed.moreInAgents', {
                          count: importSummary.total,
                          agents: importSources,
                        })
                      : t('marketplace:redesign.installed.moreInAgentsGeneric', {
                          count: importSummary.total,
                        })}
                  </b>
                  {' · '}
                  {t('marketplace:redesign.installed.moreInAgentsNote')}
                </span>
                <Button size="sm" variant="secondary" onClick={onOpenImport}>
                  {t('marketplace:mcp.review')}
                </Button>
              </div>
            )}

          {showBuiltIn && <BuiltIntoKettuSection summary={builtInSummary} />}
        </div>
      </div>
      {reviewServer && (
        <McpToolChangesDialog
          server={reviewServer}
          changes={toolChangesMap[reviewServer.id] ?? null}
          open
          onOpenChange={(open) => {
            if (!open) setReviewServerId(null)
          }}
        />
      )}
      {updatePlugin && (
        <PluginUpdateDialog
          plugin={updatePlugin}
          open
          onOpenChange={(open) => {
            if (!open) setUpdatePluginId(null)
          }}
        />
      )}
      {driftRow && <DriftDialog row={driftRow} close={() => setDriftRow(null)} />}
    </div>
  )
}

/** Built-in Tutti MCP server and skills entry shown in Installed, including empty state. */
function BuiltIntoKettuSection({ summary }: { summary: string }) {
  const { t } = useTranslation('marketplace')
  const open = () => openMarketplace({ item: KETTU_ITEM, tab: 'installed' })
  return (
    <section className="mx-group">
      <h3>{t('redesign.installed.builtIntoKettu')}</h3>
      <div className="mx-list">
        <div className="mx-row">
          <BrandIcon size={40} icon="kettu" className="k-mkt-kettu-tile" />
          <button type="button" className="mx-row__btn" onClick={open}>
            <span className="mx-row__text">
              <b>Tutti</b>
              <small>{summary}</small>
            </span>
          </button>
          <div className="mx-row__end">
            <button
              type="button"
              className="mx-row__chev-btn"
              aria-label={t('mcp.openNamed', { name: 'Tutti' })}
              onClick={open}
            >
              <Icon icon={ArrowRight01Icon} size={15} />
            </button>
          </div>
        </div>
      </div>
    </section>
  )
}

function InstalledPluginRow({ plugin }: { plugin: InstalledTuttiPlugin }) {
  const { t } = useTranslation('marketplace')
  const scope = useHostScope()
  const locale = currentLocale()
  const title = pluginTitle(plugin.contents, locale)
  const desc = pluginDescription(plugin.contents, locale)
  const state = pluginState(plugin)
  const open = () => openPluginPage(plugin.id)

  const warnLabel =
    state === 'needsSetup'
      ? t('redesign.installed.needsSetup')
      : state === 'error'
        ? t('redesign.installed.stopped')
        : pluginUpdatePending(plugin)
          ? t('redesign.installed.updateNeedsReview')
          : null

  const publisher = usePluginPublisher()
  return (
    <InstalledRow
      tile={
        <ItemTile
          subject={kettuPluginSubject({ name: plugin.contents.name, icon: plugin.contents.icon })}
        />
      }
      name={title}
      maker={publisher(plugin)}
      description={desc}
      open={open}
      status={plugin.status}
      warn={warnLabel}
      off={!plugin.enabled}
      middle={
        plugin.contents.tools.length > 0 ? <AgentsUse agents={plugin.toolAgents ?? 'all'} /> : null
      }
      end={
        <SettingSwitch
          label={t('listing.switch', { name: title })}
          checked={plugin.enabled}
          onChange={(on) => void setPluginOn(scope, plugin, on)}
        />
      }
    />
  )
}

function InstalledNativePluginRow({ plugin }: { plugin: NativePluginRecord }) {
  const { t } = useTranslation('marketplace')
  const locale = currentLocale()
  const [busy, setBusy] = useState(false)
  const texts = nativePluginLocaleText(plugin.manifest, locale)
  const open = () =>
    openMarketplace({ item: nativePluginItemKey(plugin.id), tab: 'installed', hostId: null })
  const failed = plugin.runState.state === 'failed'
  const summary =
    !plugin.enabled && plugin.installState === 'installed'
      ? t('installed.off')
      : (texts.summary ?? texts.description)

  const toggle = async (next: boolean) => {
    setBusy(true)
    try {
      await window.tutti.nativePlugins.setEnabled(plugin.id, next)
    } catch (err) {
      toast(t('nativePlugins.toast.failed', { error: errorMessage(err) }), undefined, {
        tone: 'warning',
      })
    } finally {
      setBusy(false)
    }
  }

  return (
    <InstalledRow
      tile={<NativePluginIcon id={plugin.id} size="row" />}
      name={texts.title}
      maker={plugin.manifest.publisher}
      description={summary}
      open={open}
      off={!plugin.enabled}
      warn={failed ? t('nativePlugins.state.failed') : null}
      end={
        plugin.id !== PROTOCOL_BRIDGE_PLUGIN_ID && (
          <SettingSwitch
            label={t('listing.switch', { name: texts.title })}
            checked={plugin.enabled}
            disabled={busy || plugin.installState !== 'installed'}
            onChange={(next) => void toggle(next)}
          />
        )
      }
    />
  )
}

function InstalledSkillRow({ skill }: { skill: MarketSkill }) {
  const { t } = useTranslation('marketplace')
  const scope = useHostScope()
  const pluginOff = usePluginItemOff(skill.id)
  const maker =
    skill.source === 'local'
      ? t('redesign.account.you')
      : skill.source === 'plugin'
        ? skill.origin
        : skill.source === 'kettu'
          ? skill.origin.split('/')[0]!
          : URL.parse(skill.origin)?.pathname.split('/')[1] || skill.origin
  return (
    <InstalledRow
      name={skill.name}
      maker={maker}
      description={skill.description}
      off={!skill.on}
      open={() => openMarketplace({ item: keptItemKey('skill', skill.id), tab: 'installed' })}
      tile={<ItemTile subject={skillSubject(skill.name)} />}
      middle={<AgentsUse agents={skill.agents} />}
      end={
        <SettingSwitch
          label={t('listing.switch', { name: skill.name })}
          checked={skill.on}
          disabled={pluginOff}
          onChange={(on) => void setSkillOn(scope, skill.id, on)}
        />
      }
    />
  )
}

function InstalledMcpRow({ server, listing }: { server: MarketServer; listing: Listing }) {
  const { t } = useTranslation('marketplace')
  const scope = useHostScope()
  const check = useMcpState(server)
  const conn = scope.useMarketplaceStore((s) => s.connections?.[server.id])
  const changes = useMcpToolChanges(server.id)
  const pluginOff = usePluginItemOff(server.id)
  const open = () => openMarketplace({ item: keptItemKey('mcp', server.id), tab: 'installed' })

  let warn: { label: string; extra?: string } | null = null
  if (server.on && check?.state === 'error') {
    warn = { label: t('redesign.installed.connError') }
  } else if (server.on && check?.state === 'needs-sign-in') {
    warn = {
      label: t(
        conn?.state === 'needs-reconnect'
          ? 'redesign.installed.signInExpired'
          : 'redesign.installed.needsSignIn',
      ),
    }
  } else if (changes) {
    const count = changes.added.length + changes.changed.length + changes.removed.length
    warn = {
      label: t('redesign.installed.toolsChanged', { count: Math.max(count, 1) }),
      extra: t('redesign.installed.waitingReview'),
    }
  }

  const notConnected = check?.state === 'disconnected'
  const account = conn?.state === 'connected' ? conn.account : null
  const status = notConnected
    ? t('market.is.notConnected')
    : check?.state === 'checking'
      ? t('mcp.state.checking')
      : account
        ? t('market.is.connectedAs', { who: account })
        : conn?.state === 'connected' || check?.state === 'connected'
          ? t('market.is.connected')
          : t('market.is.on')
  return (
    <InstalledRow
      name={server.title}
      maker={listing.publisher ?? t('redesign.account.you')}
      description={listing.description}
      tile={<ItemTile subject={serverSubject({ ...listing, spec: server.spec })} />}
      open={open}
      middle={<AgentsUse agents={server.agents} />}
      off={!server.on}
      warn={warn?.label}
      status={status}
      tone={notConnected || check?.state === 'checking' ? 'off' : 'ok'}
      action={
        server.on &&
        (notConnected || check?.state === 'needs-sign-in') && <McpSignIn server={server} />
      }
      end={
        <SettingSwitch
          label={t('listing.switch', { name: server.title })}
          checked={server.on}
          disabled={pluginOff}
          onChange={(on) => void setServerOn(scope, server.id, on)}
        />
      }
    />
  )
}

function InstalledWorkflowRow({ entry }: { entry: WireWorkflowEntry }) {
  const { t } = useTranslation('marketplace')
  const scope = useHostScope()
  const locale = currentLocale()
  const name = workflowName(entry, locale)
  const state = workflowState(entry)
  const open = () =>
    openMarketplace({ item: itemKey({ kind: 'workflow', id: entry.id }), tab: 'installed' })
  const warnLabel = state !== 'ready' ? t(`workflow.state.${state}`) : null

  return (
    <InstalledRow
      name={name}
      maker={listingOrigin(entry)?.handle ?? t('redesign.account.you')}
      open={open}
      warn={warnLabel}
      off={entry.enabled === false}
      tile={<ItemTile subject={workflowSubject(entry)} />}
      end={
        <SettingSwitch
          label={t('listing.switch', { name })}
          checked={entry.enabled !== false}
          onChange={(on) => void setWorkflowEnabled(scope, entry.id, on)}
        />
      }
    />
  )
}

function InstalledCardRow({ card }: { card: InstalledCard }) {
  const { t } = useTranslation('marketplace')
  const { hostId } = useHostScope()
  const locale = currentLocale()
  const name = cardName(card, locale)
  return (
    <InstalledRow
      name={name}
      maker={card.source.kind === 'local' ? t('redesign.account.you') : card.source.handle}
      description={cardDescription(card, locale)}
      off={!card.enabled}
      open={() => openMarketplace({ tab: 'cards', hostId, cardRef: card.ref })}
      tile={
        <span className="grid size-10 shrink-0 place-items-center rounded-xl bg-info-tint text-info">
          <Icon icon={LayoutTable01Icon} size={21} />
        </span>
      }
      end={
        <SettingSwitch
          label={t('listing.switch', { name })}
          checked={card.enabled}
          onChange={(on) =>
            void setCardEnabled(hostId, card.ref, on).catch((error) =>
              toast(errorMessage(error), undefined, { tone: 'warning' }),
            )
          }
        />
      }
    />
  )
}
