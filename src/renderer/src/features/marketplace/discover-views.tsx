import { useCategorySort } from './category-sort'
import { isWeb } from '@renderer/lib/platform'
import { useMemo, useState, type ReactNode, type CSSProperties, type KeyboardEvent } from 'react'
import {
  Add01Icon,
  ArrowDown01Icon,
  ArrowRight01Icon,
  InformationCircleIcon,
  Tick02Icon,
} from '@hugeicons/core-free-icons'
import { useTranslation } from 'react-i18next'
import { EmptyState, Icon } from '@renderer/components/affect/app-shell'
import { Button } from '@renderer/components/affect/button'
import { Popover, PopoverContent, PopoverTrigger } from '@renderer/components/ui/popover'
import { Skeleton } from '@renderer/components/ui/skeleton'
import { useHostScope } from '@renderer/stores/host-scope'
import type { MarketplaceTab } from '@renderer/stores/view'
import {
  MCP_CATEGORY_ORDER,
  SKILL_SCENARIO_ORDER,
  buildMcpPageModel,
  buildPluginsPageModel,
  buildSearchBuckets,
  buildSkillsPageModel,
  buildWorkflowsPageModel,
  entryFeaturedWhy,
  splitHighlightSegments,
  type CatalogSort,
  type DiscoverEntry,
  type DiscoverKind,
  type DiscoverSources,
  type McpCategory,
  type SkillScenario,
} from './discover-model'
import { summarizeListDescription } from '@shared/marketplace-discover'
import { SearchInstalledSection } from './search-installed'
import { useInstalledSearchMatches } from './search-installed-hooks'
import { DiscoverCard, PublisherField } from './market-card'
import { Presentation } from './presentation'
import { featuredCoverArt, type FeaturedCoverArt } from './tile-art'
const SCENARIO_SWATCH_VAR: Record<SkillScenario, string> = {
  docs: 'var(--tile-sky)',
  frontend: 'var(--tile-pink)',
  backend: 'var(--tile-teal)',
  mobile: 'var(--tile-cyan)',
  dev: 'var(--tile-violet)',
  security: 'var(--tile-amber)',
}

const SEARCH_GROUP_ORDER: readonly Exclude<DiscoverKind, 'all'>[] = [
  'plugins',
  'skills',
  'mcp',
  'workflow',
  'themes',
]

const KIND_PAGE_INITIAL = 12
const KIND_PAGE_STEP = 24
const SEARCH_GROUP_PREVIEW = 4

/** Highlights case-insensitive occurrences of `query` in `text` without altering casing. */
export function HighlightedText({ text, query }: { text: string; query?: string }) {
  if (!query?.trim()) return <>{text}</>
  const parts = splitHighlightSegments(text, query)
  return (
    <>
      {parts.map((part, idx) =>
        part.match ? (
          <mark key={idx} className="mx-mark">
            {part.text}
          </mark>
        ) : (
          <span key={idx}>{part.text}</span>
        ),
      )}
    </>
  )
}

export type GetPillState = 'install' | 'busy' | 'done' | 'update' | 'use'

/** Quiet grey action pill shared across Featured cards, Discover rows, and Best matches. */
export function GetPill({
  state,
  label,
  ariaLabel,
  onClick,
}: {
  state: GetPillState
  label: string
  ariaLabel: string
  onClick: () => void
}) {
  return (
    <button
      type="button"
      className="mx-get"
      data-state={state}
      disabled={state === 'busy'}
      aria-label={ariaLabel}
      onClick={(event) => {
        event.stopPropagation()
        onClick()
      }}
    >
      {state === 'busy' && <span className="mx-get__spin" aria-hidden="true" />}
      {state === 'done' && <Icon icon={Tick02Icon} size={13} />}
      <span>{label}</span>
    </button>
  )
}

type PresentationVariant = 'featured' | 'row' | 'hit'

interface PresentationFrameProps {
  variant: PresentationVariant
  tile: ReactNode
  cover?: FeaturedCoverArt
  name: string
  verified: boolean
  publisher: string
  kindLabel: string | null
  description: string | null
  whyText?: string | null
  query?: string
  first?: boolean
  action: ReactNode
  onOpen: () => void
}

function MetaLine({
  publisher,
  verified,
  kindLabel,
}: {
  publisher: string
  verified: boolean
  kindLabel: string | null
}) {
  if (!publisher && !kindLabel) return null
  return (
    <>
      {publisher && <PublisherField name={publisher} verified={verified} size={12} />}
      {publisher && kindLabel && <span> · </span>}
      {kindLabel && <span>{kindLabel}</span>}
    </>
  )
}

function FeaturedCover({
  cover,
  kindLabel,
}: {
  cover?: FeaturedCoverArt
  kindLabel: string | null
}) {
  return (
    <div className="mk4-fc__cover">
      {cover && (
        <span className="mk4-fc__glyph" aria-hidden="true">
          {cover.type === 'mark' ? (
            <svg
              width={118}
              height={118}
              viewBox={cover.mark.viewBox ?? '0 0 24 24'}
              fill="currentColor"
            >
              {cover.mark.paths.map((path) => (
                <path key={path.d} d={path.d} />
              ))}
            </svg>
          ) : (
            <Icon icon={cover.icon} size={118} />
          )}
        </span>
      )}
      {kindLabel && <span className="mk4-fc__tag">{kindLabel}</span>}
    </div>
  )
}

function EntryPresentationFrame({
  variant,
  tile,
  cover,
  name,
  verified,
  publisher,
  kindLabel,
  description: rawDescription,
  whyText,
  query,
  first,
  action,
  onOpen,
}: PresentationFrameProps) {
  const description = summarizeListDescription(rawDescription)
  const onKeyDown = (event: KeyboardEvent<HTMLElement>) => {
    if (event.target !== event.currentTarget) return
    if (event.key === 'Enter' || event.key === ' ') {
      event.preventDefault()
      onOpen()
    }
  }

  if (variant === 'featured') {
    return (
      <article
        className="mk4-fc"
        style={{ '--c': cover?.color ?? 'var(--tile-slate)' } as CSSProperties}
        tabIndex={0}
        role="link"
        onClick={onOpen}
        onKeyDown={onKeyDown}
      >
        <FeaturedCover cover={cover} kindLabel={kindLabel} />
        <span className="mk4-fc__tile">{tile}</span>
        <div className="mk4-fc__body">
          <div
            className="mk4-fc__top"
            onClick={(event) => event.stopPropagation()}
            onKeyDown={(event) => event.stopPropagation()}
          >
            {action}
          </div>
          <div className="mk4-fc__name">{name}</div>
          {publisher && (
            <div className="mk4-fc__meta">
              <PublisherField name={publisher} verified={verified} size={12} />
            </div>
          )}
          {description && <p className="mk4-fc__desc">{description}</p>}
          {whyText && (
            <div className="mk4-fc__why">
              <Icon icon={InformationCircleIcon} size={13} />
              <span>{whyText}</span>
            </div>
          )}
        </div>
      </article>
    )
  }

  if (variant === 'hit') {
    return (
      <article className="mx-hit" tabIndex={0} role="link" onClick={onOpen} onKeyDown={onKeyDown}>
        {tile}
        <div className="mx-hit__head">
          <div className="mx-hit__name">
            <HighlightedText text={name} query={query} />
          </div>
          <div className="mx-hit__meta">
            <MetaLine publisher={publisher} verified={verified} kindLabel={kindLabel} />
          </div>
        </div>
        <p className="mx-hit__desc">
          {description ? <HighlightedText text={description} query={query} /> : null}
        </p>
        <div
          className="mx-hit__act"
          onClick={(event) => event.stopPropagation()}
          onKeyDown={(event) => event.stopPropagation()}
        >
          {action}
        </div>
      </article>
    )
  }

  return (
    <div
      className="mx-drow"
      data-first={first ? 'true' : undefined}
      tabIndex={0}
      role="link"
      onClick={onOpen}
      onKeyDown={onKeyDown}
    >
      {tile}
      <div className="mx-drow__text">
        <div className="mx-drow__name">
          <HighlightedText text={name} query={query} />
        </div>
        {description && (
          <div className="mx-drow__desc">
            <HighlightedText text={description} query={query} />
          </div>
        )}
        <div className="mx-drow__meta">
          <MetaLine publisher={publisher} verified={verified} kindLabel={kindLabel} />
        </div>
      </div>
      <div
        className="mx-drow__end"
        onClick={(event) => event.stopPropagation()}
        onKeyDown={(event) => event.stopPropagation()}
      >
        {action}
      </div>
    </div>
  )
}

/**
 * A listing drawn as Discover draws a row of its list, at the width of one column, for a page that
 * shows how a listing will look; it can be neither opened nor focused.
 */
export function DiscoverRowPreview({
  tile,
  name,
  publisher,
  verified = false,
  kindLabel,
  description,
}: {
  tile: ReactNode
  name: string
  publisher: string
  verified?: boolean
  kindLabel: string
  description: string
}) {
  return (
    <div className="mx-rowpreview" inert>
      <EntryPresentationFrame
        variant="row"
        first
        tile={tile}
        name={name}
        verified={verified}
        publisher={publisher}
        kindLabel={kindLabel}
        description={description}
        action={null}
        onOpen={() => {}}
      />
    </div>
  )
}

function useFeaturedWhyText(entry: DiscoverEntry): string {
  const { t } = useTranslation('marketplace')
  const why = entryFeaturedWhy(entry)
  switch (why.kind) {
    case 'oauth':
      return t('featuredWhy.oauth')
    case 'mcp-remote':
      return t('featuredWhy.mcpRemote')
    case 'mcp-local':
      return t('featuredWhy.mcpLocal')
    case 'workflow':
      if (why.steps > 0 && why.waits > 0) {
        return t('featuredWhy.workflowWithApproval', { steps: why.steps })
      }
      if (why.steps > 0) {
        return t('featuredWhy.workflowSteps', { steps: why.steps })
      }
      return t('featuredWhy.workflowGeneric')
    case 'plugin-sandbox':
      return t('featuredWhy.pluginSandbox')
    case 'plugin-local':
      return t('featuredWhy.pluginLocal')
    case 'skill':
      return t('featuredWhy.skill')
    case 'theme':
      return t('featuredWhy.theme')
  }
}

export function DiscoverEntryItem({
  entry,
  tab,
  variant,
  hideKind = false,
  query,
  first,
}: {
  entry: DiscoverEntry
  tab: MarketplaceTab
  variant: PresentationVariant
  hideKind?: boolean
  query?: string
  first?: boolean
}) {
  const whyText = useFeaturedWhyText(entry)
  const resolvedWhy = variant === 'featured' ? whyText : null

  return (
    <Presentation.Provider
      value={(props) => (
        <EntryPresentationFrame
          {...props}
          publisher={props.publisher ?? ''}
          variant={variant}
          cover={variant === 'featured' ? featuredCoverArt(entry.subject) : undefined}
          whyText={resolvedWhy}
          query={query}
          first={first}
        />
      )}
    >
      <DiscoverCard entry={entry} tab={tab} hideKind={hideKind} />
    </Presentation.Provider>
  )
}
export function MarketPageHead({
  title,
  subtitle,
  end,
}: {
  title: ReactNode
  subtitle?: ReactNode
  end?: ReactNode
}) {
  return (
    <header className="mk4-head">
      <div className="mk4-head__main">
        <div className="mk4-head__title-row">
          <h1 className="ui-as-page-title">{title}</h1>
        </div>
        {subtitle && <p className="ui-as-page-sub">{subtitle}</p>}
      </div>
      {end && <div className="mk4-head__end">{end}</div>}
    </header>
  )
}

/** 3-up Featured card grid for Discover > All. */
export function FeaturedRow({
  entries,
  pending,
  tab,
}: {
  entries: DiscoverEntry[]
  pending: number
  tab: MarketplaceTab
}) {
  return (
    <div className="mx-feat">
      {entries.map((entry) => (
        <DiscoverEntryItem key={entry.key} entry={entry} tab={tab} variant="featured" />
      ))}
      {entries.length === 0 &&
        Array.from({ length: pending }, (_, idx) => (
          <div key={idx} className="mk4-fc mk4-fc--skeleton" aria-hidden="true">
            <div className="mk4-fc__cover" />
            <span className="mk4-fc__tile">
              <Skeleton className="k-mkt-skeleton__tile" />
            </span>
            <div className="mk4-fc__body">
              <div className="mk4-fc__top" />
              <Skeleton className="k-mkt-skeleton__name" />
              <Skeleton className="k-mkt-skeleton__line" style={{ marginTop: 6 }} />
              <Skeleton className="k-mkt-skeleton__line" style={{ marginTop: 10 }} />
            </div>
          </div>
        ))}
    </div>
  )
}

/** Borderless 2-column rows filling column by column (first half left, second half right). */
export function DiscoverRowColumns({
  entries,
  pending = 0,
  tab,
  hideKind = false,
  query,
}: {
  entries: DiscoverEntry[]
  pending?: number
  tab: MarketplaceTab
  hideKind?: boolean
  query?: string
}) {
  if (entries.length === 0 && pending > 0) {
    const split = Math.ceil(pending / 2)
    return (
      <div className="mx-rows" aria-hidden="true">
        <div className="mx-rows__col">
          {Array.from({ length: split }, (_, idx) => (
            <div
              key={idx}
              className="mx-drow mx-drow--skeleton"
              data-first={idx === 0 ? 'true' : undefined}
            >
              <Skeleton className="k-mkt-skeleton__tile" />
              <div className="mx-drow__text">
                <Skeleton className="k-mkt-skeleton__name" />
                <Skeleton className="k-mkt-skeleton__line" style={{ marginTop: 6 }} />
              </div>
            </div>
          ))}
        </div>
        <div className="mx-rows__col">
          {Array.from({ length: pending - split }, (_, idx) => (
            <div
              key={idx}
              className="mx-drow mx-drow--skeleton"
              data-first={idx === 0 ? 'true' : undefined}
            >
              <Skeleton className="k-mkt-skeleton__tile" />
              <div className="mx-drow__text">
                <Skeleton className="k-mkt-skeleton__name" />
                <Skeleton className="k-mkt-skeleton__line" style={{ marginTop: 6 }} />
              </div>
            </div>
          ))}
        </div>
      </div>
    )
  }

  const split = Math.ceil(entries.length / 2)
  const left = entries.slice(0, split)
  const right = entries.slice(split)

  return (
    <div className="mx-rows">
      <div className="mx-rows__col">
        {left.map((entry, idx) => (
          <DiscoverEntryItem
            key={entry.key}
            entry={entry}
            tab={tab}
            variant="row"
            hideKind={hideKind}
            query={query}
            first={idx === 0}
          />
        ))}
      </div>
      {right.length > 0 && (
        <div className="mx-rows__col">
          {right.map((entry, idx) => (
            <DiscoverEntryItem
              key={entry.key}
              entry={entry}
              tab={tab}
              variant="row"
              hideKind={hideKind}
              query={query}
              first={idx === 0}
            />
          ))}
        </div>
      )}
    </div>
  )
}

/** Shared category sort menu used in kind page headers. */
export function SortDropdown({
  sort,
  onChange,
}: {
  sort: CatalogSort
  onChange: (next: CatalogSort) => void
}) {
  const { t } = useTranslation('marketplace')
  const [open, setOpen] = useState(false)
  const label = (option: CatalogSort) => t(`skillsPage.sort.${option}`)
  return (
    <Popover open={open} onOpenChange={setOpen}>
      <PopoverTrigger render={<button type="button" className="mx-drop" aria-expanded={open} />}>
        <span>{t('skillsPage.sortLabel')}</span>
        <b>{label(sort)}</b>
        <Icon icon={ArrowDown01Icon} size={14} />
      </PopoverTrigger>
      <PopoverContent align="end" sideOffset={6} className="mx-menu">
        <div role="menu" aria-label={t('skillsPage.sortLabel')}>
          {(['popular', 'recent', 'az'] as const).map((option) => (
            <button
              key={option}
              type="button"
              role="menuitemradio"
              aria-checked={sort === option}
              className="mx-mi"
              data-selected={sort === option || undefined}
              onClick={() => {
                onChange(option)
                setOpen(false)
              }}
            >
              <span>{label(option)}</span>
            </button>
          ))}
        </div>
      </PopoverContent>
    </Popover>
  )
}

/** MCP servers kind page: Sort menu, use filter chips with counts, one 2-col list, pagination. */
export function McpKindPage({ src }: { src: DiscoverSources }) {
  const { t, i18n } = useTranslation('marketplace')
  const { useMarketplaceStore } = useHostScope()
  const [category, setCategory] = useState<McpCategory | 'all'>('all')
  const [sort, setSort] = useCategorySort('mcp')
  const [visibleCount, setVisibleCount] = useState(KIND_PAGE_INITIAL)

  const model = buildMcpPageModel(src, { category, sort }, i18n.language)
  const shown = model.entries.slice(0, visibleCount)
  const remaining = Math.max(0, model.entries.length - shown.length)

  const selectCategory = (next: McpCategory | 'all') => {
    setCategory(next)
    setVisibleCount(KIND_PAGE_INITIAL)
  }

  const selectSort = (next: CatalogSort) => {
    setSort(next)
    setVisibleCount(KIND_PAGE_INITIAL)
  }

  return (
    <>
      <MarketPageHead
        title={t('sections.mcp')}
        subtitle={t('kindIntro.mcp')}
        end={<SortDropdown sort={sort} onChange={selectSort} />}
      />

      <div
        className="mx-filters"
        style={{ marginTop: 20 }}
        role="group"
        aria-label={t('mcpPage.categoriesLabel')}
      >
        <button
          type="button"
          className="mx-fchip"
          aria-pressed={category === 'all'}
          onClick={() => selectCategory('all')}
        >
          <span>{t('page.tabs.all')}</span>
          <small>{model.categoryCounts.all}</small>
        </button>
        {MCP_CATEGORY_ORDER.map((id) => {
          const count = model.categoryCounts[id]
          if (count === 0 && category !== id) return null
          return (
            <button
              key={id}
              type="button"
              className="mx-fchip"
              aria-pressed={category === id}
              onClick={() => selectCategory(id)}
            >
              <span>{t(`mcpPage.categories.${id}`)}</span>
              <small>{count}</small>
            </button>
          )
        })}
      </div>

      {!model.pending && model.entries.length === 0 ? (
        <div className="ui-as-rise ui-as-int-empty">
          <EmptyState title={t('catalog.emptyTitle')} text={t('catalog.emptyText')} />
        </div>
      ) : (
        <section className="mx-dsec" style={{ marginTop: 22 }}>
          <DiscoverRowColumns entries={shown} pending={model.pending ? 6 : 0} tab="mcp" />
          {(remaining > 0 || model.hasMorePages) && (
            <div className="mx-loadmore">
              <Button
                size="sm"
                variant="secondary"
                onClick={() => {
                  if (remaining > 0) {
                    setVisibleCount((prev) => prev + KIND_PAGE_STEP)
                  }
                  if (remaining <= KIND_PAGE_STEP && model.hasMorePages) {
                    void useMarketplaceStore.getState().loadMoreCommunity(model.communityScope)
                  }
                }}
              >
                {remaining > 0 ? t('skillsPage.showMore', { count: remaining }) : t('more.load')}
              </Button>
            </div>
          )}
        </section>
      )}
    </>
  )
}

/** Plugins kind page: one unified 2-column list with Sort and Show N more. */
export function PluginsKindPage({ src }: { src: DiscoverSources }) {
  const { t, i18n } = useTranslation('marketplace')
  const { useMarketplaceStore } = useHostScope()
  const [sort, setSort] = useCategorySort('plugins')
  const [visibleCount, setVisibleCount] = useState(KIND_PAGE_INITIAL)

  const model = buildPluginsPageModel(src, { sort }, i18n.language)
  const shown = model.entries.slice(0, visibleCount)
  const remaining = Math.max(0, model.entries.length - shown.length)

  const selectSort = (next: CatalogSort) => {
    setSort(next)
    setVisibleCount(KIND_PAGE_INITIAL)
  }

  return (
    <>
      <MarketPageHead
        title={t('page.tabs.plugins')}
        subtitle={t('kindIntro.plugins')}
        end={<SortDropdown sort={sort} onChange={selectSort} />}
      />

      {!model.pending && model.entries.length === 0 ? (
        <div className="ui-as-rise ui-as-int-empty">
          <EmptyState
            title={t('empty.pluginsTitle')}
            text={t(isWeb ? 'empty.pluginsWeb' : 'empty.plugins')}
          />
        </div>
      ) : (
        <section className="mx-dsec" style={{ marginTop: 22 }}>
          <DiscoverRowColumns entries={shown} pending={model.pending ? 6 : 0} tab="plugins" />
          {(remaining > 0 || model.hasMorePages) && (
            <div className="mx-loadmore">
              <Button
                size="sm"
                variant="secondary"
                onClick={() => {
                  if (remaining > 0) {
                    setVisibleCount((prev) => prev + KIND_PAGE_STEP)
                  }
                  if (remaining <= KIND_PAGE_STEP && model.hasMorePages) {
                    void useMarketplaceStore.getState().loadMoreCommunity(model.communityScope)
                  }
                }}
              >
                {remaining > 0 ? t('skillsPage.showMore', { count: remaining }) : t('more.load')}
              </Button>
            </div>
          )}
        </section>
      )}
    </>
  )
}

/** Workflows kind page: one unified 2-column list with Sort and Show N more. */
export function WorkflowsKindPage({ src }: { src: DiscoverSources }) {
  const { t, i18n } = useTranslation('marketplace')
  const { useMarketplaceStore } = useHostScope()
  const [sort, setSort] = useCategorySort('workflow')
  const [visibleCount, setVisibleCount] = useState(KIND_PAGE_INITIAL)

  const model = buildWorkflowsPageModel(src, { sort }, i18n.language)
  const shown = model.entries.slice(0, visibleCount)
  const remaining = Math.max(0, model.entries.length - shown.length)

  const selectSort = (next: CatalogSort) => {
    setSort(next)
    setVisibleCount(KIND_PAGE_INITIAL)
  }

  return (
    <>
      <MarketPageHead
        title={t('page.tabs.workflow')}
        subtitle={t('redesign.workflows.intro')}
        end={<SortDropdown sort={sort} onChange={selectSort} />}
      />

      {!model.pending && model.entries.length === 0 ? (
        <div className="ui-as-rise ui-as-int-empty">
          <EmptyState title={t('page.tabs.workflow')} text={t('workflow.communityEmpty')} />
        </div>
      ) : (
        <section className="mx-dsec" style={{ marginTop: 22 }}>
          <DiscoverRowColumns entries={shown} pending={model.pending ? 6 : 0} tab="workflow" />
          {(remaining > 0 || model.hasMorePages) && (
            <div className="mx-loadmore">
              <Button
                size="sm"
                variant="secondary"
                onClick={() => {
                  if (remaining > 0) {
                    setVisibleCount((prev) => prev + KIND_PAGE_STEP)
                  }
                  if (remaining <= KIND_PAGE_STEP && model.hasMorePages) {
                    void useMarketplaceStore.getState().loadMoreCommunity(model.communityScope)
                  }
                }}
              >
                {remaining > 0 ? t('skillsPage.showMore', { count: remaining }) : t('more.load')}
              </Button>
            </div>
          )}
        </section>
      )}
    </>
  )
}

/** Skills kind page: title + intro, Publisher/Sort dropdowns, 6 scenario chips, 2-col rows, pagination. */
export function SkillsKindPage({ src }: { src: DiscoverSources }) {
  const { t, i18n } = useTranslation('marketplace')
  const { useMarketplaceStore } = useHostScope()
  const [scenario, setScenario] = useState<SkillScenario | 'all'>('all')
  const [publisher, setPublisher] = useState<string>('all')
  const [sort, setSort] = useCategorySort('skills')
  const [visibleCount, setVisibleCount] = useState(KIND_PAGE_INITIAL)
  const [pubOpen, setPubOpen] = useState(false)

  const model = buildSkillsPageModel(src, { scenario, publisher, sort }, i18n.language)
  const shown = model.entries.slice(0, visibleCount)
  const remaining = Math.max(0, model.entries.length - shown.length)

  const selectScenario = (next: SkillScenario | 'all') => {
    setScenario(next)
    setVisibleCount(KIND_PAGE_INITIAL)
  }

  const selectPublisher = (next: string) => {
    setPublisher(next)
    setPubOpen(false)
    setVisibleCount(KIND_PAGE_INITIAL)
  }

  const selectSort = (next: CatalogSort) => {
    setSort(next)
    setVisibleCount(KIND_PAGE_INITIAL)
  }

  const scenarioLabel = (id: SkillScenario | 'all'): string =>
    id === 'all' ? t('skillsPage.scenarios.all') : t(`skillsPage.scenarios.${id}`)

  const headingLabel =
    scenario === 'all' ? t('skillsPage.allSkillsHeading') : scenarioLabel(scenario)

  return (
    <>
      <MarketPageHead
        title={t('page.tabs.skills')}
        subtitle={t('skillsPage.intro')}
        end={
          <>
            <Popover open={pubOpen} onOpenChange={setPubOpen}>
              <PopoverTrigger
                render={<button type="button" className="mx-drop" aria-expanded={pubOpen} />}
              >
                <span>{t('skillsPage.publisherLabel')}</span>
                <b>{publisher === 'all' ? t('page.tabs.all') : publisher}</b>
                <Icon icon={ArrowDown01Icon} size={14} />
              </PopoverTrigger>
              <PopoverContent align="end" sideOffset={6} className="mx-menu">
                <div role="menu" aria-label={t('skillsPage.publisherLabel')}>
                  <button
                    type="button"
                    role="menuitemradio"
                    aria-checked={publisher === 'all'}
                    className="mx-mi"
                    data-selected={publisher === 'all' || undefined}
                    onClick={() => selectPublisher('all')}
                  >
                    <span>{t('page.tabs.all')}</span>
                  </button>
                  {model.publishers.map((item) => (
                    <button
                      key={item.name}
                      type="button"
                      role="menuitemradio"
                      aria-checked={publisher === item.name}
                      className="mx-mi"
                      data-selected={publisher === item.name || undefined}
                      onClick={() => selectPublisher(item.name)}
                    >
                      <span>{item.name}</span>
                      <span className="mx-mi__badge">{item.count}</span>
                    </button>
                  ))}
                </div>
              </PopoverContent>
            </Popover>

            <SortDropdown sort={sort} onChange={selectSort} />
          </>
        }
      />

      <div
        className="mx-filters"
        style={{ marginTop: 20 }}
        role="group"
        aria-label={t('skillsPage.scenariosLabel')}
      >
        <button
          type="button"
          className="mx-fchip"
          aria-pressed={scenario === 'all'}
          onClick={() => selectScenario('all')}
        >
          <span>{t('page.tabs.all')}</span>
          <small>{model.scenarioCounts.all}</small>
        </button>
        {SKILL_SCENARIO_ORDER.map((id) => {
          const count = model.scenarioCounts[id]
          if (count === 0 && scenario !== id) return null
          return (
            <button
              key={id}
              type="button"
              className="mx-fchip"
              aria-pressed={scenario === id}
              onClick={() => selectScenario(id)}
            >
              <span
                className="mx-fchip__sw"
                style={{ background: SCENARIO_SWATCH_VAR[id] }}
                aria-hidden="true"
              />
              <span>{scenarioLabel(id)}</span>
              <small>{count}</small>
            </button>
          )
        })}
      </div>

      {!model.pending && model.entries.length === 0 ? (
        <div className="ui-as-rise ui-as-int-empty">
          <EmptyState title={t('empty.skillsTitle')} text={t('empty.skills')} />
        </div>
      ) : (
        <section className="mx-dsec" style={{ marginTop: 22 }}>
          <div className="mx-sechead">
            <h2>{headingLabel}</h2>
            {!model.pending && <span className="mx-sechead__n">{model.entries.length}</span>}
          </div>
          <DiscoverRowColumns entries={shown} pending={model.pending ? 6 : 0} tab="skills" />
          {(remaining > 0 || model.hasMorePages) && (
            <div className="mx-loadmore">
              <Button
                size="sm"
                variant="secondary"
                onClick={() => {
                  if (remaining > 0) {
                    setVisibleCount((prev) => prev + KIND_PAGE_STEP)
                  }
                  if (remaining <= KIND_PAGE_STEP && model.hasMorePages) {
                    void useMarketplaceStore.getState().loadMoreCommunity(model.communityScope)
                  }
                }}
              >
                {remaining > 0 ? t('skillsPage.showMore', { count: remaining }) : t('more.load')}
              </Button>
            </div>
          )}
        </section>
      )}
    </>
  )
}

/** Relevance-ranked search results: Installed first, then Best matches (3 cards) + per-kind groups + closing tail note. */
export function DiscoverSearchView({
  query,
  src,
  registry,
  includeInstalled,
  kind,
  setKind,
  onOpenAddGithub,
}: {
  query: string
  src: DiscoverSources
  registry: string | null
  includeInstalled: boolean
  kind: DiscoverKind
  setKind: (id: DiscoverKind) => void
  onOpenAddGithub: () => void
}) {
  const { t, i18n } = useTranslation('marketplace')
  const installedMatches = useInstalledSearchMatches(includeInstalled ? query : '')
  const locale = i18n.language
  const installedKeys = useMemo(
    () => new Set(installedMatches.items.map((item) => item.discoverKey)),
    [installedMatches.items],
  )
  const buckets = useMemo(
    () => buildSearchBuckets(src, query, registry, installedKeys, locale),
    [src, query, registry, installedKeys, locale],
  )
  const countForKind = (id: DiscoverKind): number => {
    const entries = id === 'all' ? buckets.all : buckets.byKind[id]
    return entries.reduce(
      (count, entry) => count + Number(!installedKeys.has(entry.key)),
      installedMatches.counts[id],
    )
  }

  const kindTitle = (id: Exclude<DiscoverKind, 'all'>): string =>
    id === 'mcp' ? t('sections.mcp') : t(`page.tabs.${id}`)

  const activeEntries = kind === 'all' ? buckets.all : buckets.byKind[kind]
  const visibleInstalledCount =
    kind === 'all' ? installedMatches.total : installedMatches.counts[kind]

  const subtitle = (() => {
    const total = countForKind(kind)
    const installed = visibleInstalledCount
    if (activeEntries.length > 0 && installed > 0) {
      return t('search.resultsSubtitleWithInstalled', { total, installed })
    }
    if (activeEntries.length > 0) return t('search.resultsSubtitle', { total })
    if (installed > 0) return t('search.installedOnlySubtitle', { installed })
    return undefined
  })()

  return (
    <>
      <MarketPageHead title={t('search.resultsTitle', { query })} subtitle={subtitle} />

      <div className="mx-filters" role="group" aria-label={t('page.search')}>
        <button
          type="button"
          className="mx-fchip"
          aria-pressed={kind === 'all'}
          onClick={() => setKind('all')}
        >
          <span>{t('page.tabs.all')}</span>
          <small>{countForKind('all')}</small>
        </button>
        {SEARCH_GROUP_ORDER.map((id) => {
          const count = countForKind(id)
          return (
            <button
              key={id}
              type="button"
              className="mx-fchip"
              aria-pressed={kind === id}
              onClick={() => setKind(id)}
            >
              <span>{kindTitle(id)}</span>
              <small>{count}</small>
            </button>
          )
        })}
      </div>

      <SearchInstalledSection query={query} kind={kind} matches={installedMatches} />

      {activeEntries.length === 0 && buckets.pending ? (
        <section className="mx-dsec">
          <FeaturedRow entries={[]} pending={3} tab={kind} />
        </section>
      ) : activeEntries.length === 0 && visibleInstalledCount === 0 ? (
        <div role="status" className="my-8 grid justify-items-center gap-2 px-4 py-6 text-center">
          <p className="text-ui font-medium text-primary">{t('search.noneTitle')}</p>
          <p className="text-small text-secondary wrap-anywhere">{t('search.none', { query })}</p>
        </div>
      ) : activeEntries.length === 0 ? null : kind === 'all' ? (
        <>
          {buckets.bestMatches.length > 0 && (
            <section className="mx-dsec" style={{ marginTop: 26 }}>
              <div className="mx-sechead">
                <h2>{t('search.bestMatches')}</h2>
              </div>
              <div className="mx-best">
                {buckets.bestMatches.map((entry) => (
                  <DiscoverEntryItem
                    key={entry.key}
                    entry={entry}
                    tab="all"
                    variant="hit"
                    query={query}
                  />
                ))}
              </div>
            </section>
          )}

          {SEARCH_GROUP_ORDER.map((groupKind) => {
            const entries = buckets.remainingByKind[groupKind]
            if (entries.length === 0) return null
            const totalForKind = buckets.counts[groupKind]
            const showAllBtn =
              entries.length > SEARCH_GROUP_PREVIEW || entries.length < totalForKind
            const preview = entries.slice(0, SEARCH_GROUP_PREVIEW)
            return (
              <section key={groupKind} className="mx-dsec">
                <div className="mx-sechead">
                  <h2>{kindTitle(groupKind)}</h2>
                  <span className="mx-sechead__n">{totalForKind}</span>
                  {showAllBtn && (
                    <div className="mx-sechead__end">
                      <button type="button" className="mx-more" onClick={() => setKind(groupKind)}>
                        <span>{t('search.showAllCount', { count: totalForKind })}</span>
                        <Icon icon={ArrowRight01Icon} size={14} />
                      </button>
                    </div>
                  )}
                </div>
                <DiscoverRowColumns entries={preview} tab={groupKind} query={query} />
              </section>
            )
          })}
        </>
      ) : (
        <section className="mx-dsec">
          <div className="mx-sechead">
            <h2>{kindTitle(kind)}</h2>
            <span className="mx-sechead__n">{activeEntries.length}</span>
          </div>
          <DiscoverRowColumns entries={activeEntries} tab={kind} query={query} />
        </section>
      )}

      <div className="mx-tailnote">
        <Icon icon={InformationCircleIcon} size={16} />
        <span className="mx-tailnote__text">{t('search.tailNote')}</span>
        <Button
          size="sm"
          variant="secondary"
          icon={<Icon icon={Add01Icon} size={14} />}
          onClick={onOpenAddGithub}
        >
          {t('search.addFromGithub')}
        </Button>
      </div>
    </>
  )
}
