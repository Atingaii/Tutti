import { AppearanceDiscoverView, type AppearanceFilter } from './avatar-packs-ui'
import { buildThemesGalleryModel } from './discover-model'
import { PreviewOnly } from './preview-only'
import { useDirectorySnapshot, useDirectorySources } from './public-directory'
// Marketplace directory shell: two spaces (Discover / Installed), top-right @handle chip for
// Your page, one 3-column card everywhere, Discover organized by purpose with search counts and
// Workflows intro.

import {
  lazy,
  Suspense,
  useCallback,
  useEffect,
  useLayoutEffect,
  useMemo,
  useRef,
  useState,
  type ReactNode,
} from 'react'
import {
  Add01Icon,
  ArrowDown01Icon,
  ArrowLeft01Icon,
  ArrowRight01Icon,
  ComputerIcon,
  BookOpen01Icon,
  Flowchart01Icon,
  PaintBoardIcon,
  PlugSocketIcon,
  PuzzleIcon,
  CheckmarkBadge01Icon,
  Compass01Icon,
  LayoutTable01Icon,
  Folder01Icon,
  GithubIcon,
  Link01Icon,
  RefreshIcon,
  Search01Icon,
} from '@hugeicons/core-free-icons'
import { useTranslation } from 'react-i18next'
import type { BundlePlan } from '@shared/market-community'
import type { PublishableKind } from '@shared/market-publish'
import { PROTOCOL_BRIDGE_PLUGIN_ID } from '@shared/native-plugins'
import { Dropdown, EmptyState, Icon, SearchField } from '@renderer/components/affect/app-shell'
import { Button } from '@renderer/components/affect/button'
import { toast } from '@renderer/components/ui/toast'
import { mediumAgo } from '@renderer/lib/format'
import { errorMessage } from '@renderer/lib/host'
import { currentLocale } from '@renderer/lib/i18n'
import { isWeb } from '@renderer/lib/platform'
import { useCloudOffHere } from '@renderer/features/settings/use-cloud-off-here'
import { useAccountStore } from '@renderer/stores/account'
import { useHostScope } from '@renderer/stores/host-scope'
import { isAway, useOtherHosts } from '@renderer/stores/hosts'
import {
  SEARCH_MAX,
  SEARCH_MIN,
  communityScopeKey,
  type CommunityScope,
} from '@renderer/stores/marketplace'
import {
  setMarketplaceHost,
  setMarketplaceSubtab,
  setMarketplaceTab,
  type MarketplaceInstalledTab,
  type MarketplaceTab,
} from '@renderer/stores/view'
import { useHostName } from '@renderer/stores/window-host'
import {
  buildDiscoverAllSections,
  buildSearchBuckets,
  type DiscoverKind,
  type DiscoverSectionModel,
  type DiscoverSources,
} from './discover-model'
import { useAgentName } from './hooks'
import { buildAgentImportSummary, formatSourceList } from './import-model'
import {
  FeaturedRow,
  DiscoverRowColumns,
  DiscoverSearchView,
  MarketPageHead,
  SortDropdown,
  PluginsKindPage,
  McpKindPage,
  SkillsKindPage,
  WorkflowsKindPage,
} from './discover-views'
import { ThemesGalleryView } from './theme-gallery'
import './marketplace-discover.css'
import { useCategorySort } from './category-sort'
import type { ThemeModeFilter } from './discover-model'
import { MarketShellHeader, type MarketSpace } from './market-shell'
import { useNativePlugins } from './native-plugin-hooks'
import { MarketAway } from './parts'
import { usePluginInstall } from './plugin-hooks'
import { QuietNote, SkeletonSection } from './rows'
import { addWorkflowFromFile, retryWorkflows, useWorkflows } from './workflow-actions'
import { AddWorkflowDialog } from './workflows'

import { workspaceMarket, workspaceMarketAdmin } from '@renderer/lib/product'
const WorkspaceDirectory = lazy(() => import('@renderer/web/workspace/market'))
const loadInstalledView = () => import('./installed')
const loadPublishedView = () => import('./published')

const InstalledView = lazy(() =>
  loadInstalledView().then((module) => ({ default: module.InstalledView })),
)
const PublishedView = lazy(() =>
  loadPublishedView().then((module) => ({ default: module.PublishedView })),
)
const McpAddDialog = lazy(() =>
  import('./mcp-review').then((module) => ({ default: module.McpAddDialog })),
)
const AddSkillDialog = lazy(() =>
  import('./dialogs').then((module) => ({ default: module.AddSkillDialog })),
)
const LocalSkillPreviewDialog = lazy(() =>
  import('./local-skill-dialog').then((module) => ({ default: module.LocalSkillPreviewDialog })),
)
const LocalBundleInstallDialog = lazy(() =>
  import('./bundle-install').then((module) => ({ default: module.LocalBundleInstallDialog })),
)
const AddPluginGithubDialog = lazy(() =>
  import('./plugin-install').then((module) => ({ default: module.AddPluginGithubDialog })),
)
const ImportFromAgentsDialog = lazy(() =>
  import('./import-dialog').then((module) => ({ default: module.ImportFromAgentsDialog })),
)
const AddFromGithubChooserDialog = lazy(() =>
  import('./add-dialogs').then((module) => ({ default: module.AddFromGithubChooserDialog })),
)
const AddFromLocalChooserDialog = lazy(() =>
  import('./add-dialogs').then((module) => ({ default: module.AddFromLocalChooserDialog })),
)

const DISCOVER_TABS: readonly (DiscoverKind | 'cards')[] = [
  'all',
  'plugins',
  'skills',
  'mcp',
  'workflow',
  'themes',
  'cards',
]
const CardLibrary = lazy(() => import('./card-library'))
const SEARCH_DELAY_MS = 260

const tabToPublishKind = (tab: MarketplaceTab): PublishableKind | null =>
  tab === 'plugins'
    ? 'agent-plugin'
    : tab === 'skills'
      ? 'skill'
      : tab === 'mcp'
        ? 'mcp-server'
        : tab === 'workflow'
          ? 'workflow'
          : tab === 'themes'
            ? 'theme'
            : null

function communityScopeFor(tab: MarketplaceTab, query: string): CommunityScope {
  if (tab === 'cards') return { kind: 'card' }
  const kind = tabToPublishKind(tab)
  const q = query.slice(0, SEARCH_MAX)
  // Search always loads the unified community scope so kind chips can show true counts across all kinds.
  if (q) return { q }
  return kind ? { kind } : {}
}

function useDiscoverSources(): DiscoverSources {
  const { hostId, useMarketplaceStore } = useHostScope()
  const catalog = useMarketplaceStore((s) => s.catalog)
  const catalogPending = useMarketplaceStore((s) => !s.catalog && !s.catalogError)
  const skills = useMarketplaceStore((s) => s.skills)
  const skillsPending = useMarketplaceStore((s) => !s.skills && !s.skillsError)
  const search = useMarketplaceStore((s) => s.search)
  const { entries: workflows, loaded: workflowsLoaded } = useWorkflows()
  const workflowsPending = !workflowsLoaded
  const nativeAll = useNativePlugins()
  const nativePlugins = useMemo(
    // The protocol converter installs itself when a provider needs it, so it is never offered.
    () =>
      hostId === null && !isWeb
        ? nativeAll.plugins.filter((p) => p.compatible && p.id !== PROTOCOL_BRIDGE_PLUGIN_ID)
        : [],
    [hostId, nativeAll.plugins],
  )
  const communityPages = useMarketplaceStore((s) => s.communityPages)

  return useMemo(
    () => ({
      catalog,
      catalogPending,
      skills,
      skillsPending,
      workflows,
      workflowsPending,
      nativePlugins,
      search,
      communityPages,
    }),
    [
      catalog,
      catalogPending,
      skills,
      skillsPending,
      workflows,
      workflowsPending,
      nativePlugins,
      search,
      communityPages,
    ],
  )
}

function HostSwitcherPill() {
  const { t } = useTranslation('marketplace')
  const scope = useHostScope()
  const others = useOtherHosts()
  const hostName = useHostName()
  if (others.length === 0) return null
  const currentAway =
    scope.hostId !== null &&
    isAway(others.find((host) => host.id === scope.hostId)?.connection ?? null)
  const items = [
    { label: t('v2.hostMenuHeading'), heading: true as const },
    {
      label: hostName(null),
      icon: ComputerIcon,
      checked: scope.hostId === null,
      onSelect: () => setMarketplaceHost(null),
    },
    ...others.map((host) => ({
      label: host.name,
      description: isAway(host.connection) ? t('v2.hostOffline') : undefined,
      icon: ComputerIcon,
      checked: scope.hostId === host.id,
      onSelect: () => setMarketplaceHost(host.id),
    })),
  ]
  return (
    <Dropdown
      align="end"
      items={items}
      trigger={({ open, toggle }) => (
        <button
          type="button"
          className="k-v2-host-pill"
          aria-expanded={open}
          aria-haspopup="menu"
          aria-label={t('v2.switchHost')}
          onClick={toggle}
        >
          <span className="k-v2-host-dot" data-away={currentAway ? '' : undefined} aria-hidden />
          <span>{hostName(scope.hostId)}</span>
          <Icon icon={ArrowDown01Icon} size={13} />
        </button>
      )}
    />
  )
}

type OriginFilter = 'all' | 'official' | 'community' | 'tutti'

function filterSources(src: DiscoverSources, origin: OriginFilter): DiscoverSources {
  if (origin === 'all') return src
  const pages = Object.fromEntries(
    Object.entries(src.communityPages).map(([key, page]) => [
      key,
      {
        ...page,
        items: page.items.filter(
          (item) => origin !== 'tutti' && item.official === (origin === 'official'),
        ),
        yours: [],
      },
    ]),
  )
  if (origin === 'tutti') return { ...src, communityPages: pages, search: null }
  return {
    ...src,
    catalog: null,
    catalogPending: false,
    skills: null,
    skillsPending: false,
    search: null,
    nativePlugins: [],
    workflows: [],
    workflowsPending: false,
    communityPages: pages,
  }
}

const categoryIcon = {
  all: Compass01Icon,
  skills: BookOpen01Icon,
  mcp: PlugSocketIcon,
  workflow: Flowchart01Icon,
  themes: PaintBoardIcon,
  plugins: PuzzleIcon,
  cards: LayoutTable01Icon,
} as const

function SectionRail({ tab, showChips }: { tab: MarketplaceTab; showChips: boolean }) {
  const { t } = useTranslation('marketplace')
  const label = (id: DiscoverKind | 'cards') => {
    if (id === 'cards') return t('cardLibrary.title')
    if (id === 'mcp') return t('sections.mcp')
    return t(`page.tabs.${id}`)
  }
  return (
    <>
      <nav aria-label={t('page.title')} className="mx-rail">
        <span>{t('multi.categories')}</span>
        {DISCOVER_TABS.map((id) => (
          <button
            key={id}
            type="button"
            aria-current={tab === id ? 'page' : undefined}
            onClick={() => setMarketplaceTab(id)}
          >
            <Icon icon={categoryIcon[id]} size={16} />
            {id === 'all' ? t('v2.spaces.discover') : label(id)}
          </button>
        ))}
        <span>{t('multi.library')}</span>
        <button
          type="button"
          aria-current={tab === 'installed' ? 'page' : undefined}
          onClick={() => setMarketplaceTab('installed')}
        >
          <Icon icon={CheckmarkBadge01Icon} size={16} />
          {t('v2.spaces.installed')}
        </button>
      </nav>
      {showChips && (
        <div className="mx-chips" role="group" aria-label={t('v2.discoverFilter')}>
          {DISCOVER_TABS.map((id) => (
            <button
              key={id}
              type="button"
              className="mx-chip"
              aria-pressed={tab === id}
              onClick={() => setMarketplaceTab(id)}
            >
              <span>{label(id)}</span>
            </button>
          ))}
        </div>
      )}
    </>
  )
}

export function Directory({
  tab,
  subtab,
}: {
  tab: MarketplaceTab
  subtab: MarketplaceInstalledTab
}) {
  const { t } = useTranslation('marketplace')
  const scope = useHostScope()
  const { useMarketplaceStore } = scope
  const query = useMarketplaceStore((s) => s.query)
  const [repo, setRepo] = useState('')
  const [dialog, setDialog] = useState<
    'mcp' | 'skill' | 'workflow' | 'plugin' | 'github' | 'local' | 'import' | null
  >(null)
  const [localSkillFolder, setLocalSkillFolder] = useState<string | null>(null)
  const [localBundlePlan, setLocalBundlePlan] = useState<BundlePlan | null>(null)
  const [expanded, setExpanded] = useState<{ scopeKey: string; id: string } | null>(null)
  const pluginInstall = usePluginInstall()
  const hostName = useHostName()
  const agentName = useAgentName()
  const locale = currentLocale()
  const discovery = useMarketplaceStore((s) => s.discovery)
  const skillsData = useMarketplaceStore((s) => s.skills)
  const keptSkills = scope.useSettingsStore((s) => s.settings.marketplace.skills)
  const importSummary = useMemo(
    () =>
      buildAgentImportSummary(
        discovery,
        skillsData?.own,
        keptSkills,
        agentName,
        t('mcp.project'),
        locale,
      ),
    [discovery, skillsData?.own, keptSkills, agentName, t, locale],
  )

  const space: MarketSpace =
    tab === 'installed'
      ? 'installed'
      : tab === 'published' && (!workspaceMarket || workspaceMarketAdmin)
        ? 'you'
        : 'discover'
  const discoverKind: DiscoverKind =
    tab === 'plugins' || tab === 'skills' || tab === 'mcp' || tab === 'workflow' || tab === 'themes'
      ? tab
      : 'all'

  const prefetchInstalled = useCallback(() => {
    void loadInstalledView()
  }, [])
  const prefetchYou = useCallback(() => {
    if (!workspaceMarket) void loadPublishedView()
  }, [])

  // Prefetch the Installed and Published bundles while idle to avoid skeleton flashes on first switch.
  useEffect(() => {
    const prefetch = () => {
      void loadInstalledView()
      if (!workspaceMarket) void loadPublishedView()
    }
    if (typeof window.requestIdleCallback === 'function') {
      const id = window.requestIdleCallback(prefetch, { timeout: 600 })
      return () => window.cancelIdleCallback(id)
    }
    const timer = window.setTimeout(prefetch, 150)
    return () => window.clearTimeout(timer)
  }, [])

  // Animate the stage only when switching between spaces, not on initial mount or history back.
  const stageRef = useRef<HTMLDivElement>(null)
  const prevSpaceRef = useRef<MarketSpace>(space)
  useLayoutEffect(() => {
    const prev = prevSpaceRef.current
    prevSpaceRef.current = space
    if (prev === space) return
    const el = stageRef.current
    if (!el) return
    el.classList.remove('mx-space-panel--enter')
    void el.offsetWidth
    el.classList.add('mx-space-panel--enter')
  }, [space])

  const q = query.trim()
  const [filter, setFilter] = useState(q)
  useEffect(() => {
    const timer = setTimeout(() => setFilter(q), q ? SEARCH_DELAY_MS : 0)
    return () => clearTimeout(timer)
  }, [q])

  const [origin, setOrigin] = useState<OriginFilter>('all')
  const expandScopeKey = `${tab}|${origin}|${filter}`
  const expandedSectionId = expanded?.scopeKey === expandScopeKey ? expanded.id : null
  const onExpandSection = (id: string | null) =>
    setExpanded(id ? { scopeKey: expandScopeKey, id } : null)

  const registry =
    space === 'discover' && tab !== 'cards' && filter.length >= SEARCH_MIN
      ? filter.slice(0, SEARCH_MAX)
      : null

  useEffect(() => {
    const store = useMarketplaceStore.getState()
    if (registry === null) {
      store.clearSearch()
      return
    }
    if (
      store.search?.query === registry &&
      (store.search.result !== null || store.search.loading)
    ) {
      return
    }
    void store.find(registry)
  }, [registry, useMarketplaceStore])

  const communityKey =
    space === 'discover' ? communityScopeKey(communityScopeFor(tab, filter)) : null
  useEffect(() => {
    const store = useMarketplaceStore.getState()
    if (!filter) store.clearCommunitySearch()
    if (communityKey !== null) store.ensureCommunity(communityScopeFor(tab, filter))
    // communityKey tracks tab and filter together.
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [communityKey, useMarketplaceStore])

  useEffect(() => {
    if (communityKey === null) return
    const tick = () => {
      if (document.hidden || !navigator.onLine) return
      const store = useMarketplaceStore.getState()
      const page = store.communityPages[communityKey]
      if (page?.loading || (page && Date.now() - page.at < 45000)) return
      void store.loadCommunity(communityScopeFor(tab, filter), true)
      if (tab === 'themes' && !filter) void store.loadCommunity({ kind: 'avatar-pack' }, true)
    }
    const timer = window.setInterval(tick, 60000)
    document.addEventListener('visibilitychange', tick)
    window.addEventListener('online', tick)
    return () => {
      clearInterval(timer)
      document.removeEventListener('visibilitychange', tick)
      window.removeEventListener('online', tick)
    }
  }, [communityKey, tab, filter, useMarketplaceStore])

  // Refresh community pages when account sign-in or cloud toggle changes.
  const accountState = useAccountStore((s) => s.status?.state ?? null)
  const cloudOff = useCloudOffHere()
  useEffect(() => {
    if (scope.hostId !== null || accountState === null) return
    const expected = accountState === 'signed-in' && !cloudOff
    const store = useMarketplaceStore.getState()
    const stale = Object.values(store.communityPages).some(
      (page) => !page.loading && page.signedIn !== expected,
    )
    if (stale) {
      useMarketplaceStore.setState({ communityPages: {} })
      void store.loadCommunity({}, true)
      if (communityKey !== null && communityKey !== communityScopeKey({})) {
        void store.loadCommunity(communityScopeFor(tab, filter), true)
        if (tab === 'themes' && !filter) void store.loadCommunity({ kind: 'avatar-pack' }, true)
      }
    }
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [accountState, cloudOff, scope.hostId, useMarketplaceStore])

  const pickLocalSkillFolder = async () => {
    const picked = await scope.api.dialogs.openProject()
    if (picked) setLocalSkillFolder(picked)
  }

  const pickLocalMcpbFile = async () => {
    const picked = await scope.api.dialogs.chooseMcpbFile()
    if (!picked) return
    try {
      const staged = await scope.request('market.bundlePrepareLocal', { path: picked })
      setLocalBundlePlan(staged)
    } catch (error) {
      toast(t('toast.installFailed', { name: picked, error: errorMessage(error) }), undefined, {
        tone: 'warning',
      })
    }
  }

  const addPluginFolder = async () => {
    const path = await scope.api.dialogs.openProject()
    if (path) {
      void pluginInstall.start(
        { kind: 'local', path },
        { onInstalled: () => setMarketplaceTab('installed', 'plugins') },
      )
    }
  }

  const computerLabel =
    scope.hostId === null ? t('redesign.add.thisComputer') : hostName(scope.hostId)
  const importAgentsText = formatSourceList(importSummary.sourceNames, locale)
  const importDescription =
    importSummary.total > 0
      ? importAgentsText
        ? t('redesign.add.importFound', { count: importSummary.total, agents: importAgentsText })
        : t('redesign.add.importFoundGeneric', { count: importSummary.total })
      : t('redesign.add.importNone')

  const manualAddItems = [
    {
      label: t('redesign.add.mcp'),
      description: t('redesign.add.mcpDesc'),
      icon: Link01Icon,
      onSelect: () => setDialog('mcp'),
    },
    {
      label: t('redesign.add.github'),
      description: t('redesign.add.githubDesc'),
      icon: GithubIcon,
      onSelect: () => setDialog('github'),
    },
    {
      label: t('redesign.add.folder', { computer: computerLabel }),
      description: t('redesign.add.folderDesc'),
      icon: Folder01Icon,
      onSelect: () => setDialog('local'),
    },
    {
      label: t('redesign.add.import'),
      description: importDescription,
      icon: Search01Icon,
      divider: true,
      onSelect: () => setDialog('import'),
    },
  ]

  const sources: { id: OriginFilter; label: string }[] = [
    { id: 'all', label: t('multi.all') },
    { id: 'official', label: t('multi.official', { publisher: 'Kettu' }) },
    { id: 'community', label: t('multi.community') },
    { id: 'tutti', label: 'Tutti' },
  ]
  const barEnd: ReactNode =
    space === 'discover' ? (
      <>
        <Dropdown
          align="start"
          className="mx-origin"
          items={sources.map(({ id, label }) => ({
            label,
            checked: origin === id,
            onSelect: () => setOrigin(id),
          }))}
          trigger={({ open, toggle }) => (
            <button
              type="button"
              aria-expanded={open}
              aria-haspopup="menu"
              className="mx-origin-trigger"
              onClick={toggle}
            >
              {sources.find((x) => x.id === origin)?.label}
              <Icon icon={ArrowDown01Icon} size={13} />
            </button>
          )}
        />
        <HostSwitcherPill />
        <SearchField
          placeholder={
            discoverKind === 'workflow' ? t('redesign.search.workflows') : t('page.search')
          }
          width={260}
          value={query}
          onChange={(next) => useMarketplaceStore.setState({ query: next })}
        />
      </>
    ) : space === 'installed' ? (
      <>
        <HostSwitcherPill />
        <Dropdown
          align="end"
          className="k-mkt-add"
          items={manualAddItems}
          trigger={({ open, toggle }) => (
            <Button
              size="sm"
              variant="secondary"
              icon={<Icon icon={Add01Icon} size={14} />}
              aria-expanded={open}
              aria-haspopup="menu"
              onClick={toggle}
            >
              {t('add.button')}
            </Button>
          )}
        />
      </>
    ) : null

  return (
    <div className="ui-as-integrations k-mkt mx">
      <MarketAway>
        <MarketShellHeader
          space={space}
          end={barEnd}
          onPrefetchInstalled={prefetchInstalled}
          onPrefetchYou={prefetchYou}
        />

        <div className="mx-browse">
          <SectionRail tab={tab} showChips={space === 'discover' && !filter} />
          <div ref={stageRef} className="mx-space-panel">
            {workspaceMarketAdmin && space === 'you' ? (
              <Suspense fallback={<SkeletonSection />}>
                <WorkspaceDirectory mine query={filter} />
              </Suspense>
            ) : space === 'you' ? (
              <div key="you">
                <Suspense fallback={<SkeletonSection />}>
                  <PublishedView query="" />
                </Suspense>
              </div>
            ) : space === 'installed' ? (
              <div key="installed">
                <Suspense fallback={<SkeletonSection />}>
                  <InstalledView
                    query=""
                    subtab={subtab}
                    onSubtabChange={(next) => setMarketplaceSubtab(next)}
                    onOpenImport={() => setDialog('import')}
                    onOpenDiscover={() => setMarketplaceTab('all')}
                  />
                </Suspense>
              </div>
            ) : tab === 'cards' ? (
              <CardDirectory key={scope.hostId ?? 'local'} query={filter} origin={origin} />
            ) : (
              <DiscoverBody
                origin={origin}
                kind={discoverKind}
                onInstallRepo={(kind, url) => {
                  setRepo(url)
                  setDialog(kind)
                }}
                query={filter}
                registry={registry}
                expandedSectionId={expandedSectionId}
                onExpandSection={onExpandSection}
                onOpenAddGithub={() => setDialog('github')}
              />
            )}
          </div>
        </div>
        {dialog === 'github' && (
          <Suspense fallback={null}>
            <AddFromGithubChooserDialog
              open
              onOpenChange={(open) => setDialog(open ? 'github' : null)}
              onPick={(kind) => setDialog(kind)}
            />
          </Suspense>
        )}
        {dialog === 'local' && (
          <Suspense fallback={null}>
            <AddFromLocalChooserDialog
              open
              onOpenChange={(open) => setDialog(open ? 'local' : null)}
              computerName={computerLabel}
              allowMcpb={!isWeb && scope.hostId === null}
              allowFolders={!isWeb}
              onPickSkillFolder={() => void pickLocalSkillFolder()}
              onPickPluginFolder={() => void addPluginFolder()}
              onPickWorkflowFile={() => addWorkflowFromFile(scope)}
              onPickMcpbFile={() => void pickLocalMcpbFile()}
              onPickTheme={() => setMarketplaceTab('installed', 'themes')}
            />
          </Suspense>
        )}
        {dialog === 'import' && (
          <Suspense fallback={null}>
            <ImportFromAgentsDialog
              open
              onOpenChange={(open) => setDialog(open ? 'import' : null)}
            />
          </Suspense>
        )}

        {dialog === 'mcp' && (
          <Suspense fallback={null}>
            <McpAddDialog
              open
              onOpenChange={(open) => setDialog(open ? 'mcp' : null)}
              onAdded={() => setMarketplaceTab('installed', 'mcp')}
            />
          </Suspense>
        )}
        {dialog === 'skill' && (
          <Suspense fallback={null}>
            <AddSkillDialog
              initialUrl={repo}
              open
              onOpenChange={(open) => {
                setDialog(open ? 'skill' : null)
                if (!open) setRepo('')
              }}
            />
          </Suspense>
        )}
        {localSkillFolder !== null && (
          <Suspense fallback={null}>
            <LocalSkillPreviewDialog
              folder={localSkillFolder}
              onClose={() => setLocalSkillFolder(null)}
              onAdded={() => setMarketplaceTab('installed', 'skills')}
            />
          </Suspense>
        )}
        {localBundlePlan !== null && (
          <Suspense fallback={null}>
            <LocalBundleInstallDialog
              plan={localBundlePlan}
              onClose={() => setLocalBundlePlan(null)}
              onInstalled={() => setMarketplaceTab('installed', 'mcp')}
            />
          </Suspense>
        )}
        {dialog === 'workflow' && (
          <AddWorkflowDialog open onOpenChange={(open) => setDialog(open ? 'workflow' : null)} />
        )}
        {dialog === 'plugin' && (
          <Suspense fallback={null}>
            <AddPluginGithubDialog
              open
              initialUrl={repo}
              onOpenChange={(open) => {
                setDialog(open ? 'plugin' : null)
                if (!open) setRepo('')
              }}
              install={pluginInstall}
            />
          </Suspense>
        )}
      </MarketAway>
    </div>
  )
}

function AppearanceKindPage({
  src,
  includeLocal,
  communityAvatarPacks,
}: {
  src: DiscoverSources
  includeLocal: boolean
  communityAvatarPacks: DiscoverSources['communityPages'][string]['items']
}) {
  const { t, i18n } = useTranslation('marketplace')
  const scope = useHostScope()
  const [filter, setFilter] = useState<AppearanceFilter>('all')
  const [sort, setSort] = useCategorySort('themes')
  const [mode, setMode] = useState<ThemeModeFilter>('all')

  const themesCount = useMemo(
    () =>
      buildThemesGalleryModel(
        src,
        { mode: 'all', sort, includeBuiltIn: includeLocal && scope.hostId === null },
        i18n.language,
      ).modeCounts.all,
    [src, sort, scope.hostId, i18n.language, includeLocal],
  )

  return (
    <>
      <MarketPageHead
        title={t('page.tabs.themes')}
        subtitle={t('kindIntro.themes')}
        end={filter !== 'avatars' ? <SortDropdown sort={sort} onChange={setSort} /> : undefined}
      />
      <AppearanceDiscoverView
        filter={filter}
        onFilterChange={setFilter}
        communityAvatarPacks={communityAvatarPacks}
        themesCount={themesCount}
        includeLocal={includeLocal}
        themesContent={
          <ThemesGalleryView
            src={src}
            includeLocal={includeLocal}
            sort={sort}
            mode={mode}
            onModeChange={setMode}
            showHeading={filter === 'all'}
          />
        }
      />
    </>
  )
}

function CardDirectory({ query, origin }: { query: string; origin: OriginFilter }) {
  const { i18n } = useTranslation('marketplace')
  const { snapshot } = useDirectorySnapshot()
  const scope: CommunityScope = { kind: 'card' }
  const sources = useDirectorySources(useDiscoverSources(), scope, snapshot, i18n.language)
  const page = sources.communityPages[communityScopeKey(scope)]
  return (
    <Suspense fallback={<SkeletonSection />}>
      <CardLibrary page={page} query={query} origin={origin} />
    </Suspense>
  )
}

function DiscoverBody({
  origin,
  onInstallRepo,
  kind,
  query,
  registry,
  expandedSectionId,
  onExpandSection,
  onOpenAddGithub,
}: {
  origin: OriginFilter
  onInstallRepo: (kind: 'skill' | 'plugin', url: string) => void
  kind: DiscoverKind
  query: string
  registry: string | null
  expandedSectionId: string | null
  onExpandSection: (id: string | null) => void
  onOpenAddGithub: () => void
}) {
  const { t, i18n } = useTranslation('marketplace')
  const locale = i18n.language
  const { useMarketplaceStore } = useHostScope()
  const appearanceOpen = kind === 'themes' && !query
  const { snapshot, refresh } = useDirectorySnapshot(appearanceOpen)
  const community = communityScopeFor(kind, query)
  const primary = useDirectorySources(useDiscoverSources(), community, snapshot, locale)
  const full = useDirectorySources(
    primary,
    { kind: 'avatar-pack' },
    appearanceOpen ? snapshot : null,
    locale,
  )
  useEffect(() => {
    if (appearanceOpen) void useMarketplaceStore.getState().loadCommunity({ kind: 'avatar-pack' })
  }, [appearanceOpen, useMarketplaceStore])
  const src = useMemo(() => filterSources(full, origin), [full, origin])
  const currentPage = src.communityPages[communityScopeKey(community)]
  const isSearching = query.length > 0

  const searchBuckets = useMemo(
    () => (isSearching ? buildSearchBuckets(src, query, registry, locale) : null),
    [isSearching, src, query, registry, locale],
  )

  const sections = useMemo(
    () => (kind === 'all' && !isSearching ? buildDiscoverAllSections(src, locale) : []),
    [src, locale, isSearching, kind],
  )
  const expandedSection = expandedSectionId
    ? (sections.find((s) => s.id === expandedSectionId) ?? null)
    : null

  return (
    <>
      {workspaceMarketAdmin && (origin === 'all' || origin === 'tutti') && !expandedSection && (
        <Suspense fallback={null}>
          <WorkspaceDirectory mine={false} kind={kind} query={query} install={onInstallRepo} />
        </Suspense>
      )}

      {origin !== 'tutti' && (currentPage?.at || snapshot?.stale) ? (
        <div className="mx-sync">
          <span>
            {!currentPage?.at
              ? t('multi.unavailable')
              : currentPage.error || snapshot?.stale
                ? t('multi.stale')
                : t('multi.checked', { time: new Date(currentPage.at).toLocaleTimeString() })}
          </span>
          <button
            type="button"
            className="mx-link"
            disabled={currentPage?.loading}
            aria-label={t('multi.refresh')}
            title={t('multi.refresh')}
            onClick={() => {
              refresh()
              if (appearanceOpen)
                void useMarketplaceStore.getState().loadCommunity({ kind: 'avatar-pack' }, true)
              void useMarketplaceStore.getState().loadCommunity(community, true)
            }}
          >
            <Icon icon={RefreshIcon} size={14} />
          </button>
        </div>
      ) : null}
      <DiscoverNotes kind={kind} registry={registry} query={query} src={src} />

      {isSearching && searchBuckets ? (
        <DiscoverSearchView
          query={query}
          buckets={searchBuckets}
          includeInstalled={origin === 'all'}
          kind={kind}
          setKind={setMarketplaceTab}
          onOpenAddGithub={onOpenAddGithub}
        />
      ) : kind === 'skills' ? (
        <SkillsKindPage src={src} />
      ) : kind === 'mcp' ? (
        <McpKindPage src={src} />
      ) : kind === 'plugins' ? (
        <PluginsKindPage src={src} />
      ) : kind === 'workflow' ? (
        <WorkflowsKindPage src={src} />
      ) : kind === 'themes' ? (
        <AppearanceKindPage
          src={src}
          includeLocal={origin === 'all' || origin === 'tutti'}
          communityAvatarPacks={
            src.communityPages[communityScopeKey({ kind: 'avatar-pack' })]?.items ?? []
          }
        />
      ) : expandedSection ? (
        <section className="mx-dsec">
          <div className="mx-crumb-row">
            <button type="button" className="mx-back" onClick={() => onExpandSection(null)}>
              <Icon icon={ArrowLeft01Icon} size={14} />
              <span>{t('v2.spaces.discover')}</span>
            </button>
          </div>
          <div className="mx-sechead" style={{ marginTop: 12 }}>
            <h2>{t(expandedSection.titleKey as 'sections.featured')}</h2>
            {expandedSection.showCount && (
              <span className="mx-sechead__n">{expandedSection.entries.length}</span>
            )}
            {expandedSection.subtitleKey && (
              <span className="mx-sechead__sub">
                {t(expandedSection.subtitleKey as 'redesign.sections.featuredSub')}
              </span>
            )}
          </div>
          <DiscoverRowColumns entries={expandedSection.entries} tab="all" />
          {expandedSection.hasMorePages && expandedSection.communityScope && (
            <div className="mx-loadmore">
              <Button
                size="sm"
                variant="secondary"
                onClick={() =>
                  void useMarketplaceStore
                    .getState()
                    .loadMoreCommunity(expandedSection.communityScope!)
                }
              >
                {t('more.load')}
              </Button>
            </div>
          )}
        </section>
      ) : (
        <>
          <MarketPageHead title={t('v2.spaces.discover')} subtitle={t('rail.discoverSubtitle')} />

          {sections.length === 0 ? (
            <div className="ui-as-rise ui-as-int-empty">
              <EmptyState title={t('catalog.emptyTitle')} text={t('catalog.emptyText')} />
            </div>
          ) : (
            sections.map((section) => (
              <DiscoverSection
                key={section.id}
                section={section}
                kind="all"
                onSeeAll={() => onExpandSection(section.id)}
              />
            ))
          )}
        </>
      )}
      {origin !== 'tutti' &&
        !expandedSection &&
        (kind === 'all' || (kind === 'themes' && isSearching)) && (
          <PreviewOnly origin={origin} snapshot={snapshot} query={query} />
        )}
    </>
  )
}

function DiscoverSection({
  section,
  kind,
  onSeeAll,
}: {
  section: DiscoverSectionModel
  kind: DiscoverKind
  onSeeAll: () => void
}) {
  const { t } = useTranslation('marketplace')
  const { useMarketplaceStore } = useHostScope()
  const isFeatured = section.id === 'featured'
  const limit = section.previewLimit
  const shown = limit ? section.entries.slice(0, limit) : section.entries
  const hasOverflow =
    !isFeatured &&
    (Boolean(limit && section.entries.length > limit) || Boolean(limit && section.hasMorePages))

  return (
    <section className="mx-dsec" style={isFeatured ? { marginTop: 22 } : undefined}>
      <div className="mx-sechead">
        <h2>{t(section.titleKey as 'sections.featured')}</h2>
        {section.showCount && section.entries.length > 0 && (
          <span className="mx-sechead__n">
            {section.hasMorePages
              ? t('sections.countOpen', { count: section.entries.length })
              : section.entries.length}
          </span>
        )}
        {section.subtitleKey && (
          <span className="mx-sechead__sub">
            {t(section.subtitleKey as 'redesign.sections.featuredSub')}
          </span>
        )}
        {hasOverflow && (
          <div className="mx-sechead__end">
            <button type="button" className="mx-more" onClick={onSeeAll}>
              <span>{t('redesign.sections.seeAll')}</span>
              <Icon icon={ArrowRight01Icon} size={14} />
            </button>
          </div>
        )}
      </div>

      {isFeatured ? (
        <FeaturedRow entries={shown} pending={section.pending} tab={kind} />
      ) : (
        <DiscoverRowColumns entries={shown} pending={section.pending} tab={kind} />
      )}

      {!limit && section.hasMorePages && section.communityScope && (
        <div className="mx-loadmore">
          <Button
            size="sm"
            variant="secondary"
            onClick={() =>
              void useMarketplaceStore.getState().loadMoreCommunity(section.communityScope!)
            }
          >
            {t('more.load')}
          </Button>
        </div>
      )}
    </section>
  )
}

function DiscoverNotes({
  kind,
  registry,
  query,
  src,
}: {
  kind: DiscoverKind
  registry: string | null
  query: string
  src: DiscoverSources
}) {
  const { t } = useTranslation('marketplace')
  const scope = useHostScope()
  const { useMarketplaceStore } = scope
  const catalogError = useMarketplaceStore((s) => s.catalogError)
  const skillsError = useMarketplaceStore((s) => s.skillsError)
  const store = useMarketplaceStore.getState
  const workflows = useWorkflows()
  const notes: ReactNode[] = []

  const showSkills = kind === 'all' || kind === 'skills'
  const showMcp = kind === 'all' || kind === 'mcp'

  if (
    showSkills &&
    ((skillsError && !src.skills) || (src.skills?.error && !src.skills.repositories))
  ) {
    notes.push(
      <QuietNote key="skills" action={<Retry onRetry={() => store().loadSkills(true)} />}>
        {t('notes.skills', { error: skillsError ?? src.skills?.error })}
      </QuietNote>,
    )
  }
  if (showMcp && (catalogError || src.catalog?.error)) {
    const fetchedAt = src.catalog?.fetchedAt ?? null
    notes.push(
      <QuietNote key="catalog" action={<Retry onRetry={() => store().loadCatalog(true)} />}>
        {!src.catalog?.sections.length
          ? t('notes.catalog', { error: catalogError ?? src.catalog?.error })
          : fetchedAt === null
            ? t('catalog.stale')
            : t('catalog.staleSince', { ago: mediumAgo(fetchedAt) })}
      </QuietNote>,
    )
  }
  if (
    (kind === 'all' || kind === 'workflow') &&
    workflows.error &&
    workflows.entries.length === 0
  ) {
    notes.push(
      <QuietNote key="workflows" action={<Retry onRetry={() => retryWorkflows(scope)} />}>
        {t('workflow.readFailed', { error: workflows.error })}
      </QuietNote>,
    )
  }
  const community = communityScopeFor(kind, query)
  const currentPage = src.communityPages[communityScopeKey(community)]
  const communityFailure = currentPage?.error ?? null
  if (communityFailure) {
    notes.push(
      <QuietNote
        key="community"
        action={<Retry onRetry={() => store().loadCommunity(community, true)} />}
      >
        {t('notes.community', { error: communityFailure })}
      </QuietNote>,
    )
  }
  const search = registry !== null && src.search?.query === registry ? src.search : null
  const searchError = search?.error ?? search?.result?.error ?? null
  if (showMcp && searchError) {
    notes.push(
      <QuietNote key="search" action={<Retry onRetry={() => store().find(registry!)} />}>
        {t('notes.search', { error: searchError })}
      </QuietNote>,
    )
  }

  return notes.length > 0 ? <div className="k-mkt-notes">{notes}</div> : null
}

function Retry({ onRetry }: { onRetry: () => Promise<void> }) {
  const { t } = useTranslation('common')
  const [busy, setBusy] = useState(false)
  return (
    <Button
      size="sm"
      variant="ghost"
      loading={busy}
      icon={<Icon icon={RefreshIcon} size={14} />}
      onClick={() => {
        setBusy(true)
        void onRetry().finally(() => setBusy(false))
      }}
    >
      {t('actions.retry')}
    </Button>
  )
}
