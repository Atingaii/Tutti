import {
  lazy,
  Suspense,
  useEffect,
  useLayoutEffect,
  useMemo,
  useRef,
  useState,
  type KeyboardEvent,
} from 'react'
import { useTranslation } from 'react-i18next'
import {
  Add01Icon,
  ArrowLeft01Icon,
  PlugSocketIcon,
  Search01Icon,
  UserIcon,
} from '@hugeicons/core-free-icons'
import type { RoleDraft } from '@shared/agent-host'
import {
  BOT_EXAMPLES,
  BOT_EXAMPLE_GROUPS,
  BOT_ROLE_CHARS,
  type BotExampleGroup,
} from '@shared/bots'
import type { MarketRoleItem } from '@shared/marketplace'
import { Icon } from '@renderer/components/affect/app-shell'
import { Button } from '@renderer/components/ui/button'
import { DialogClose, DialogTitle } from '@renderer/components/ui/dialog'
import { Empty, EmptyTitle } from '@renderer/components/ui/empty'
import { Input } from '@renderer/components/ui/input'
import { Skeleton } from '@renderer/components/ui/skeleton'
import { useIsMobile } from '@renderer/hooks/use-mobile'
import { cn } from '@renderer/lib/utils'
import { BotAvatar } from './bot-avatar'
import { HostScopeContext, type HostScope } from '@renderer/stores/host-scope'
import type { TemplateFromBot } from '../settings/role-drafts'
import type { TemplateChoice } from './use-bot-template'

const SaveBotTemplate = lazy(() =>
  import('../settings/role-editor').then(({ SaveBotTemplate }) => ({ default: SaveBotTemplate })),
)

export interface TemplatePickerProps {
  current?: TemplateFromBot
  scope: HostScope
  mode: 'new' | 'edit' | 'library'
  hasDraft?: boolean
  disabled?: boolean
  onPick: (value: TemplateChoice) => void
}

type Builtin = Extract<TemplateChoice, { kind: 'example' }>
type Tile = (Builtin | { kind: 'host'; role: MarketRoleItem }) & {
  key: string
  title: string
  description: string
  group: BotExampleGroup | MarketRoleItem['origin']
  keywords: string
}
type Filter = 'all' | Tile['group']

function hostTile(role: MarketRoleItem): Tile {
  return {
    kind: 'host',
    key: role.origin + ':' + role.name,
    role,
    group: role.origin,
    title: role.title,
    description: role.description || role.name,
    keywords: [role.name, role.pluginId].join(' '),
  }
}

function Portrait({ tile, large = false }: { tile: Tile; large?: boolean }) {
  const size = large ? 'size-11' : 'size-8'
  if (tile.kind === 'example')
    return <BotAvatar avatar={tile.spec.avatar} name="" size={large ? 44 : 32} surface="sidebar" />
  return (
    <span
      className={cn(
        'grid shrink-0 place-items-center rounded-xl bg-control-on-tint text-link',
        size,
      )}
    >
      <Icon icon={tile.group === 'plugin' ? PlugSocketIcon : UserIcon} size={large ? 23 : 17} />
    </span>
  )
}

// The two-column list stays mounted behind a narrow preview to preserve its scroll position.
export default function TemplateGallery({
  scope,
  mode,
  current,
  hasDraft,
  disabled,
  onPick,
}: TemplatePickerProps) {
  const { t } = useTranslation(['bots', 'settings', 'common'])
  const compact = useIsMobile()
  const { useMarketplaceStore } = scope
  const data = useMarketplaceStore((s) => s.commandsAndRoles)
  const error = useMarketplaceStore((s) => s.commandsAndRolesError)
  const loading = useMarketplaceStore((s) => s.commandsAndRolesLoading)
  const [filter, setFilter] = useState<Filter>('all')
  const [query, setQuery] = useState('')
  const [creating, setCreating] = useState<TemplateChoice | null>(null)
  const [justSaved, setJustSaved] = useState('')
  const [choice, setChoice] = useState<Tile | 'blank' | null>(null)
  const list = useRef<HTMLDivElement>(null)
  const search = useRef<HTMLInputElement>(null)
  const back = useRef<HTMLButtonElement>(null)
  const returnTo = useRef<HTMLButtonElement | null>(null)
  const library = mode === 'library'
  const canCreate = !library && data?.roleEditing && !error
  const detail = compact && choice !== null
  const tiles = useMemo(() => {
    const entries: Tile[] = BOT_EXAMPLES.map((spec) => ({
      kind: 'example',
      key: spec.id,
      spec,
      title: t(`examples.${spec.id}.name`),
      description: t(`examples.${spec.id}.description`),
      body: t(`examples.${spec.id}.role`),
      group: spec.group,
      keywords: spec.id + ' ' + spec.defaultHandle + ' ' + t(`gallery.${spec.group}`),
    }))
    if (data?.roleEditing) {
      for (const role of data.roles) entries.push(hostTile(role))
    }
    return entries
  }, [t, data])
  const needle = query.trim().toLowerCase()
  const matches = tiles.filter(
    (tile) =>
      (filter === 'all' || tile.group === filter) &&
      (!needle ||
        [tile.title, tile.description, tile.keywords].join(' ').toLowerCase().includes(needle)),
  )
  if (justSaved && filter === 'user') {
    const index = matches.findIndex(
      (m) => m.kind === 'host' && m.role.name.split(':').pop() === justSaved,
    )
    if (index > 0) matches.unshift(...matches.splice(index, 1))
  }
  const first = matches[0]
  // Filter changes can preview bundled examples, but must never fetch personal instructions.
  const active = choice ?? (first?.kind === 'example' && !compact ? first : null)
  const categories: Filter[] = ['all', ...BOT_EXAMPLE_GROUPS]
  const collections: Filter[] = []
  if (data?.roleEditing || filter === 'user') collections.push('user')
  if (tiles.some((tile) => tile.group === 'plugin') || filter === 'plugin')
    collections.push('plugin')

  function change(group: Filter, value: string) {
    setChoice(null)
    setFilter(group)
    setQuery(value)
    list.current?.scrollTo({ top: 0 })
  }
  function reload() {
    setChoice(null)
    void useMarketplaceStore.getState().loadCommandsAndRoles()
  }
  useLayoutEffect(() => {
    if (detail) back.current?.focus({ preventScroll: true })
    else if (returnTo.current) {
      if (returnTo.current.isConnected) returnTo.current.focus({ preventScroll: true })
      else search.current?.focus()
      returnTo.current = null
    }
  }, [detail])

  function select(value: Tile | 'blank', button: HTMLButtonElement) {
    if (compact) returnTo.current = button
    setChoice(value)
  }
  function move(event: KeyboardEvent<HTMLButtonElement>, index: number) {
    if (event.altKey || event.metaKey || event.ctrlKey || event.nativeEvent.isComposing) return
    const targets: Record<string, number> = {
      ArrowRight: index + 1,
      ArrowLeft: index - 1,
      ArrowUp: index - 2,
      ArrowDown: index + 2,
      Home: 0,
      End: matches.length - 1,
    }
    const target = targets[event.key]
    if (target === undefined) return
    event.preventDefault()
    const next = matches[target]
    if (!next) return
    list.current?.querySelectorAll<HTMLButtonElement>('[data-template]')[target]?.focus()
    if (!compact) setChoice(next)
  }
  const blank = (
    <Button
      type="button"
      variant="ghost"
      size="sm"
      disabled={disabled}
      onClick={(event) =>
        hasDraft ? select('blank', event.currentTarget) : onPick({ kind: 'blank' })
      }
    >
      {library && <Icon icon={Add01Icon} size={15} />}
      {library ? t('settings:roles.actions.blank') : t('create.blank')}
    </Button>
  )
  return (
    <>
      <header
        className={cn(
          'flex flex-wrap items-center gap-x-5 gap-y-2 px-4 pt-4 pb-3 sm:gap-y-3 sm:px-5',
          detail && 'hidden',
        )}
      >
        <DialogTitle className="mr-auto pr-7 font-display">
          {library ? t('settings:roles.actions.new') : t('gallery.title')}
        </DialogTitle>
        <label className="relative w-full sm:mr-7 sm:w-60">
          <span className="pointer-events-none absolute inset-y-0 left-2.5 flex items-center text-tertiary">
            <Icon icon={Search01Icon} size={15} />
          </span>
          <Input
            ref={search}
            type="search"
            value={query}
            className="pl-8"
            aria-label={t('gallery.search')}
            placeholder={t('gallery.search')}
            onChange={(event) => change(filter, event.target.value)}
            onKeyDown={(event) => {
              if (
                event.nativeEvent.isComposing ||
                event.keyCode === 229 ||
                (event.key !== 'Enter' && event.key !== 'ArrowDown')
              )
                return
              event.preventDefault()
              list.current?.querySelector<HTMLButtonElement>('[data-template]')?.focus()
            }}
          />
        </label>
        <div
          role="group"
          aria-label={t('gallery.filter')}
          className="flex min-w-0 basis-full flex-wrap items-center gap-1"
        >
          {[categories, collections].map((groups) =>
            groups.length ? (
              <div key={groups[0]} className="flex max-w-full flex-wrap items-center gap-1">
                {groups.map((group) => (
                  <Button
                    type="button"
                    key={group}
                    size="sm"
                    variant="ghost"
                    aria-pressed={filter === group}
                    className="shrink-0 rounded-full px-1.5 text-secondary aria-pressed:bg-control-on-tint aria-pressed:text-link sm:px-2.75"
                    onClick={() => change(group, query)}
                  >
                    {t(`gallery.${group}`)}
                    {(group === 'all' || group === 'user' || group === 'plugin') && (
                      <span className="text-caption tabular-nums">
                        {group === 'all'
                          ? tiles.length
                          : tiles.filter((tile) => tile.group === group).length}
                      </span>
                    )}
                  </Button>
                ))}
              </div>
            ) : null,
          )}
        </div>
      </header>
      {detail && (
        <div className="flex items-center border-b border-border p-3">
          <Button
            ref={back}
            type="button"
            size="sm"
            variant="ghost"
            onClick={() => setChoice(null)}
          >
            <Icon icon={ArrowLeft01Icon} size={15} /> {t('gallery.back')}
          </Button>
        </div>
      )}
      <div className={cn('flex min-h-0 flex-1', !detail && 'border-t border-border')}>
        <div className={cn('min-w-0 flex-1 flex-col', detail ? 'hidden' : 'flex')}>
          <div ref={list} className="min-h-0 flex-1 overflow-y-auto overscroll-contain p-3 sm:p-4">
            {error && !loading && (
              <div
                className="mb-2 flex flex-wrap items-center justify-between gap-2 text-hint text-secondary"
                role="alert"
              >
                {t('gallery.loadFailed')}
                <Button type="button" variant="outline" size="sm" onClick={reload}>
                  {t('gallery.retry')}
                </Button>
              </div>
            )}
            <div className="grid grid-cols-2 gap-2">
              {matches.map((tile, index) => {
                const selected = active && active !== 'blank' && active.key === tile.key
                return (
                  <button
                    type="button"
                    key={tile.key}
                    data-template={tile.kind}
                    aria-pressed={Boolean(selected)}
                    onKeyDown={(event) => move(event, index)}
                    onClick={(event) => select(tile, event.currentTarget)}
                    className="flex min-w-0 flex-col items-start gap-2 rounded-xl border border-border bg-surface p-3 text-left transition-colors outline-none hover:border-strong hover:bg-hover focus-visible:ring-2 focus-visible:ring-focus active:bg-selected aria-pressed:border-control-on aria-pressed:bg-control-on-tint sm:flex-row sm:items-center sm:gap-3"
                  >
                    <Portrait tile={tile} />
                    <span className="grid min-w-0 gap-0.5">
                      <span className="line-clamp-2 text-ui leading-snug font-medium wrap-anywhere">
                        {tile.title}
                      </span>
                      <span className="line-clamp-3 text-small text-pretty wrap-anywhere text-secondary sm:line-clamp-2">
                        {tile.kind === 'host' && tile.role.pluginId
                          ? tile.role.pluginId + ' · '
                          : ''}
                        {tile.description}
                      </span>
                    </span>
                  </button>
                )
              })}
              {loading && (
                <Skeleton
                  role="status"
                  aria-label={t('create.readingTemplate')}
                  className="col-span-full h-14"
                />
              )}
            </div>
            {!loading &&
              matches.length === 0 &&
              (filter === 'user' && !needle && !error ? (
                <Empty>
                  <EmptyTitle>{t('gallery.noPersonal')}</EmptyTitle>
                  <p className="text-small text-secondary text-pretty">
                    {t('gallery.personalHint')}
                  </p>
                </Empty>
              ) : (
                <Empty>
                  <EmptyTitle>{t('gallery.none')}</EmptyTitle>
                  <Button
                    type="button"
                    size="sm"
                    variant="outline"
                    onClick={() => change('all', '')}
                  >
                    {t('gallery.clear')}
                  </Button>
                </Empty>
              ))}
          </div>
          {(mode !== 'edit' || canCreate) && (
            <div className="flex flex-wrap items-center justify-between gap-1 border-t border-border px-3 py-2.5">
              {canCreate && (
                <Button
                  variant="outline"
                  size="sm"
                  type="button"
                  disabled={disabled}
                  onClick={() => setCreating({ kind: 'blank' })}
                >
                  <Icon icon={Add01Icon} size={15} />
                  {t('settings:roles.actions.new')}
                </Button>
              )}
              {mode !== 'edit' && blank}
            </div>
          )}
        </div>
        {(!compact || detail) && (
          <section
            aria-label={t('gallery.preview')}
            className="flex w-full min-w-0 flex-col md:w-2/5 md:border-l md:border-border"
          >
            {active ? (
              <Preview
                key={active === 'blank' ? active : active.key}
                tile={active}
                scope={scope}
                mode={mode}
                disabled={disabled}
                onPick={onPick}
                customize={canCreate ? setCreating : undefined}
                hasDraft={hasDraft}
                reload={reload}
                roles={data?.roleEditing ? data.roles : []}
              />
            ) : (
              <Empty className="text-hint text-secondary">{t('gallery.select')}</Empty>
            )}
          </section>
        )}
      </div>
      {creating && (
        <HostScopeContext value={scope}>
          <Suspense
            fallback={
              <span
                role="status"
                className="absolute inset-0 grid place-items-center bg-card text-small text-secondary"
              >
                {t('create.readingTemplate')}
              </span>
            }
          >
            <SaveBotTemplate
              roles={data?.roles ?? []}
              current={current}
              source={creating}
              close={() => setCreating(null)}
              onSaved={(slug) => {
                setJustSaved(slug)
                change('user', '')
                // Only preview the revision just created. Applying it to the Bot is still explicit.
                const refreshed = useMarketplaceStore.getState().commandsAndRoles
                const saved = refreshed?.roles.find(
                  (role) => role.origin === 'user' && role.name.split(':').pop() === slug,
                )
                if (!compact && refreshed?.roleEditing && saved?.version) setChoice(hostTile(saved))
              }}
            />
          </Suspense>
        </HostScopeContext>
      )}
    </>
  )
}

function Preview({
  tile,
  customize,
  roles,
  mode,
  hasDraft,
  disabled,
  scope,
  onPick,
  reload,
}: TemplatePickerProps & {
  tile: Tile | 'blank'
  customize?: (choice: TemplateChoice) => void
  roles: MarketRoleItem[]
  reload: () => void
}) {
  const { t } = useTranslation('bots')
  const [source, setSource] = useState<RoleDraft | null>(null)
  const [failure, setFailure] = useState(false)
  const role = tile !== 'blank' && tile.kind === 'host' ? tile.role : null
  const current = role && roles.find((r) => r.name === role.name && r.origin === role.origin)
  const stale = Boolean(
    role &&
    (!current ||
      current.version !== role.version ||
      (role.origin === 'user' && !role.version) ||
      (source && source.version !== role.version)),
  )
  useEffect(() => {
    if (!role || stale) return
    let live = true
    void scope.request('roles.read', { name: role.name }).then(
      (value) => {
        if (live) setSource(value)
      },
      () => {
        if (live) setFailure(true)
      },
    )
    return () => {
      live = false
    }
  }, [role, scope, stale])
  const choice: TemplateChoice | null =
    tile === 'blank'
      ? { kind: 'blank' }
      : tile.kind === 'example'
        ? tile
        : source
          ? { kind: 'saved', source }
          : null
  const library = mode === 'library'
  const long = !library && source && source.body.length > BOT_ROLE_CHARS
  const note = library
    ? t('gallery.libraryHint')
    : mode === 'edit'
      ? t('manage.templateNote')
      : role
        ? t('gallery.savedHint')
        : t('create.exampleNote')
  const action =
    tile === 'blank'
      ? t('gallery.clearConfirm')
      : library
        ? t('gallery.next')
        : hasDraft
          ? t('gallery.replace')
          : t('gallery.apply')
  return (
    <>
      <div className="min-h-0 flex-1 overflow-y-auto overscroll-contain p-5" aria-live="polite">
        {tile === 'blank' ? (
          <>
            <h3 className="text-subheading font-semibold">{t('gallery.blankTitle')}</h3>
            <p className="mt-3 text-ui leading-relaxed text-secondary">{t('gallery.clearBody')}</p>
          </>
        ) : (
          <>
            <div className="flex items-center gap-3">
              <Portrait tile={tile} large />
              <div className="min-w-0 flex-1">
                <div className="text-hint text-secondary wrap-anywhere">
                  {role?.pluginId ?? t(`gallery.${tile.group}`)}
                </div>
                <h3 className="text-subheading font-semibold wrap-anywhere">{tile.title}</h3>
              </div>
              {customize && (
                <Button
                  type="button"
                  variant="ghost"
                  size="sm"
                  className="shrink-0 px-1.5 text-link"
                  disabled={!!(disabled || stale || failure || !choice)}
                  onClick={() => choice && customize(choice)}
                >
                  {role ? t('gallery.duplicate') : t('gallery.customize')}
                </Button>
              )}
            </div>
            <div className="mt-4 border-t border-border pt-4">
              {stale || failure ? (
                <div className="grid justify-items-start gap-3 text-hint text-danger" role="alert">
                  {stale ? t('create.templateChanged') : t('gallery.hostUnavailable')}
                  <Button type="button" size="sm" variant="outline" onClick={reload}>
                    {t('gallery.retry')}
                  </Button>
                </div>
              ) : choice && choice.kind !== 'blank' ? (
                <div
                  data-selectable
                  className="text-ui leading-relaxed text-pretty whitespace-pre-wrap wrap-anywhere"
                >
                  {choice.kind === 'example' ? (
                    <Instructions body={choice.body} />
                  ) : (
                    choice.source.body
                  )}
                </div>
              ) : (
                <Skeleton className="h-28" role="status" aria-label={t('create.readingTemplate')} />
              )}
            </div>
          </>
        )}
      </div>
      <div className="grid gap-3 border-t border-border p-4">
        {long ? (
          <p role="alert" className="text-hint text-danger">
            {t('create.templateTooLong', { max: BOT_ROLE_CHARS })}
          </p>
        ) : (
          tile !== 'blank' && (
            <p className="text-hint text-secondary">
              {hasDraft && (
                <span className="block font-medium text-primary">{t('gallery.draft')}</span>
              )}
              {note}
            </p>
          )
        )}
        <div className="flex items-center justify-end gap-2">
          <DialogClose type="button" render={<Button variant="ghost" />}>
            {t('create.cancel')}
          </DialogClose>
          <Button
            type="button"
            onClick={() => choice && onPick(choice)}
            disabled={!!(disabled || long || stale || failure || !choice)}
          >
            {action}
          </Button>
        </div>
      </div>
    </>
  )
}

// The bundled examples use paragraphs and simple lists. Host text stays verbatim.
function Instructions({ body }: { body: string }) {
  return (
    <div className="space-y-3">
      {body.split('\n\n').map((part, index) =>
        part.startsWith('- ') ? (
          <ul key={index} className="list-disc space-y-2 pl-4 marker:text-tertiary">
            {part.split('\n').map((line, i) => (
              <li key={i}>{line.replace(/^- /, '')}</li>
            ))}
          </ul>
        ) : (
          <p key={index}>{part}</p>
        ),
      )}
    </div>
  )
}
