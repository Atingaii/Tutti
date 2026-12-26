import { Dialog } from '@base-ui/react/dialog'
import { useEffect, useState, type FormEvent } from 'react'
import {
  AiBrain01Icon,
  BookOpen01Icon,
  CheckmarkBadge01Icon,
  Flowchart01Icon,
  PaintBoardIcon,
  PlugSocketIcon,
  PuzzleIcon,
  ArrowRight01Icon,
  Add01Icon,
  LinkSquare01Icon,
  Cancel01Icon,
} from '@hugeicons/core-free-icons'
import { useProfile } from '@renderer/stores/account-preferences'
import { Button } from '@renderer/components/ui/button'
import { Input } from '@renderer/components/ui/input'
import { Skeleton } from '@renderer/components/ui/skeleton'
import { CatalogCard } from '@renderer/features/marketplace/catalog-card'
import type { DiscoverKind } from '@renderer/features/marketplace/discover-model'
import { ConsolePage, Glyph, SearchBox } from './console-controls'
import { WorkspaceError, type WorkspaceSnapshot } from './api'
import { copy as c, manage, kinds, type Listing } from './management'

interface CatalogRow extends Listing {
  mine: boolean
}
type Official = Pick<Listing, 'id' | 'name' | 'description' | 'version'> & {
  kind: Listing['kind'] | 'avatar-pack' | 'card'
  handle: string
  official: boolean
}
type Snapshot = { items: Official[]; stale: boolean; checkedAt: number | null }
type Item = Official | CatalogRow
type Install = (kind: 'skill' | 'plugin', url: string) => void
interface Props {
  mine: boolean
  query: string
  install?: Install
  kind?: DiscoverKind
  session?: string
}
const filters = {
  skills: 'skill',
  plugins: 'agent-plugin',
  mcp: 'mcp',
  themes: 'theme',
  workflow: 'workflow',
} as const
const glyphs = {
  workflow: Flowchart01Icon,
  skill: BookOpen01Icon,
  theme: PaintBoardIcon,
  'agent-plugin': PuzzleIcon,
  agent: AiBrain01Icon,
  'avatar-pack': PaintBoardIcon,
  card: BookOpen01Icon,
  mcp: PlugSocketIcon,
}
const colors = {
  workflow: 'bg-info-tint text-info',
  skill: 'bg-success-tint text-success',
  theme: 'bg-danger-tint text-danger',
  'agent-plugin': 'bg-subtle text-primary',
  agent: 'bg-info-tint text-info',
  'avatar-pack': 'bg-success-tint text-success',
  card: 'bg-info-tint text-info',
  mcp: 'bg-success-tint text-success',
}
const muted = 'text-small text-secondary'
function ListingGroup({
  items,
  title,
  install,
  mine,
}: {
  items: Item[]
  title: string
  install?: Install
  mine: boolean
}) {
  const [selected, select] = useState<string | null>(null)
  const active = items.find((i) => i.id === selected)
  return (
    <section className="mx-sec">
      <div className="mx-sec__head">
        <h2>
          {title}
          <small>{items.length}</small>
        </h2>
      </div>
      <Dialog.Root
        open={!!active}
        onOpenChange={(open) => {
          if (!open) select(null)
        }}
      >
        <Dialog.Portal>
          <Dialog.Backdrop className="fixed inset-0 z-40 bg-(--scrim)" />
          <Dialog.Popup className="fixed top-1/2 left-1/2 z-50 max-h-[85dvh] w-[min(28rem,90vw)] -translate-1/2 space-y-4 overflow-y-auto rounded-2xl border border-border bg-background p-5 text-ui wrap-anywhere text-primary shadow-lg">
            {active && (
              <>
                <div className="flex items-start justify-between gap-3">
                  <div>
                    <Dialog.Title className="text-base font-semibold">{active.name}</Dialog.Title>
                    <div className={muted}>
                      {c[active.kind]} · {active.version}
                      {'handle' in active && active.handle && <> · @{active.handle}</>}
                    </div>
                  </div>
                  <Dialog.Close
                    aria-label={c.cancel}
                    render={<Button size="icon-xs" variant="ghost" />}
                  >
                    <Glyph icon={Cancel01Icon} />
                  </Dialog.Close>
                </div>
                <Dialog.Description className="leading-relaxed">
                  {active.description}
                </Dialog.Description>
                {'url' in active ? (
                  <a
                    href={active.url}
                    target="_blank"
                    rel="noopener noreferrer"
                    className="inline-flex items-center gap-1.5 text-info hover:underline"
                  >
                    {c.repoOpen}
                    <Glyph icon={LinkSquare01Icon} size={14} />
                  </a>
                ) : (
                  <p className={muted}>
                    {!active.official && c.unverifiedPublisher} {c.connectedHint}
                  </p>
                )}
              </>
            )}
          </Dialog.Popup>
        </Dialog.Portal>
      </Dialog.Root>
      <div className="mx-grid">
        {items.map((item) => {
          const own = 'url' in item
          const toggle = () => select(selected === item.id ? null : item.id)
          const canInstall =
            install &&
            own &&
            item.state === 'published' &&
            (item.kind === 'skill' || item.kind === 'agent-plugin')
          return (
            <CatalogCard
              key={item.id}
              name={item.name}
              tile={
                <span
                  className={
                    'grid size-10 shrink-0 place-items-center rounded-xl ' + colors[item.kind]
                  }
                >
                  <Glyph icon={glyphs[item.kind]} size={21} />
                </span>
              }
              verified={
                !own &&
                item.official && (
                  <span className="mx-ok" title={c.official} aria-label={c.official}>
                    <Glyph icon={CheckmarkBadge01Icon} size={14} />
                  </span>
                )
              }
              publisher={
                own
                  ? mine
                    ? c[item.state]
                    : item.featured
                      ? c.recommended
                      : 'Tutti'
                  : item.official
                    ? 'Kettu'
                    : '@' + item.handle
              }
              kindLabel={c[item.kind]}
              description={item.description}
              onOpen={toggle}
              action={
                canInstall ? (
                  <Button
                    size="sm"
                    variant="outline"
                    onClick={() => install(item.kind === 'skill' ? 'skill' : 'plugin', item.url)}
                  >
                    {c.install}
                  </Button>
                ) : (
                  <Button
                    size="icon-xs"
                    variant="ghost"
                    aria-label={c.view + ' · ' + item.name}
                    aria-expanded={selected === item.id}
                    onClick={toggle}
                  >
                    <Glyph icon={ArrowRight01Icon} size={15} />
                  </Button>
                )
              }
            />
          )
        })}
      </div>
    </section>
  )
}

export default function Market({ mine, query, install, session, kind = 'all' }: Props) {
  const sid = useProfile((s) => session ?? s.profile?.session)
  const [refresh, reload] = useState(0)
  const [items, setItems] = useState<CatalogRow[] | null>(null)
  const [directory, setDirectory] = useState<Snapshot | null>(null)
  const [failed, setFailed] = useState(false)
  const [upstreamFailed, setUpstreamFailed] = useState(false)
  const [message, setMessage] = useState('')
  const [busy, setBusy] = useState(false)
  const [posting, setPosting] = useState(false)
  const [choice, setChoice] = useState<Item['kind'] | ''>('')
  useEffect(() => {
    if (!sid) return
    let current = true
    const failure = (error: unknown) => {
      if (!current) return
      if (error instanceof WorkspaceError && [401, 403].includes(error.status))
        location.replace('/?manage')
    }
    void manage<{ items: CatalogRow[] }>(sid, { action: 'catalog' })
      .then((data) => {
        if (current) setItems(data.items)
      })
      .catch((err: unknown) => {
        failure(err)
        if (current) setFailed(true)
      })
    return () => {
      current = false
    }
  }, [sid, mine, refresh, session])
  useEffect(() => {
    if (!session || !sid || mine) return
    let active = true
    let busy = false
    let lastRead = 0
    async function read() {
      if (!active || busy || document.hidden || Date.now() - lastRead < 15000) return
      busy = true
      lastRead = Date.now()
      try {
        const next = await manage<Snapshot>(sid!, { action: 'directory' })
        if (active) {
          setDirectory(next)
          setUpstreamFailed(next.checkedAt === null)
        }
      } catch (error) {
        if (active) {
          if (error instanceof WorkspaceError && [401, 403].includes(error.status))
            location.replace('/?manage')
          setUpstreamFailed(true)
        }
      } finally {
        busy = false
      }
    }
    void read()
    const timer = window.setInterval(read, 60000)
    document.addEventListener('visibilitychange', read)
    window.addEventListener('online', read)
    return () => {
      active = false
      clearInterval(timer)
      document.removeEventListener('visibilitychange', read)
      window.removeEventListener('online', read)
    }
  }, [session, sid, mine, refresh])
  async function submit(e: FormEvent<HTMLFormElement>) {
    e.preventDefault()
    if (!sid || busy) return
    const form = e.currentTarget
    setMessage('')
    setBusy(true)
    try {
      await manage(sid, { ...Object.fromEntries(new FormData(form)), action: 'submit' })
      form.reset()
      setPosting(false)
      setMessage(c.submitOk)
      reload((n) => n + 1)
    } catch (error) {
      setMessage(
        error instanceof WorkspaceError && error.code === 'duplicate' ? c.duplicate : c.error,
      )
    } finally {
      setBusy(false)
    }
  }

  const filter = session ? choice : kind === 'all' ? '' : filters[kind]
  const match = (i: Item) =>
    (!filter || filter === i.kind) &&
    [i.name, i.description, c[i.kind], 'handle' in i ? i.handle : '']
      .join(' ')
      .toLowerCase()
      .includes(query.trim().toLowerCase())
  const visible = items?.filter((i) => (mine ? i.mine : i.state === 'published') && match(i))
  const upstream = directory?.items.filter(match)
  const verified = upstream?.filter((i) => i.official) ?? []
  const publicItems = upstream?.filter((i) => !i.official) ?? []
  const retry = (
    <div role="alert" className="flex items-center gap-2 py-4 text-secondary">
      {c.error}
      <Button
        variant="outline"
        onClick={() => {
          setFailed(false)
          setUpstreamFailed(false)
          reload((i) => i + 1)
        }}
      >
        {c.retry}
      </Button>
    </div>
  )
  const loading = (
    <div className="mx-grid mt-5">
      {[0, 1, 2].map((n) => (
        <Skeleton key={n} className="h-28 rounded-xl" />
      ))}
    </div>
  )
  return (
    <>
      {mine ? (
        <div className="mb-6">
          <div className="flex items-center justify-between gap-4">
            <p className={muted}>{c.reviewHint}</p>
            <Button
              size="sm"
              variant="outline"
              aria-expanded={posting}
              onClick={() => {
                setPosting(!posting)
                setMessage('')
              }}
            >
              <Glyph icon={posting ? Cancel01Icon : Add01Icon} />
              {posting ? c.cancel : c.submit}
            </Button>
          </div>
          {posting && (
            <div className="mt-4 rounded-xl border border-border">
              <form className="space-y-3 p-5 text-primary" onSubmit={(e) => void submit(e)}>
                <p className={muted}>{c.reviewHint}</p>
                <div className="flex flex-wrap gap-2">
                  <Input
                    required
                    className="min-w-0 flex-1 basis-44"
                    name="name"
                    placeholder={c.details}
                    aria-label={c.details}
                    maxLength={72}
                  />
                  <select
                    name="kind"
                    aria-label={c.market}
                    className="rounded-lg border border-border bg-background px-2"
                  >
                    {kinds.map((k) => (
                      <option key={k} value={k}>
                        {c[k]}
                      </option>
                    ))}
                  </select>
                </div>
                <Input
                  name="description"
                  placeholder={c.intro}
                  aria-label={c.intro}
                  required
                  maxLength={480}
                />
                <Input
                  name="url"
                  type="url"
                  placeholder="https://github.com/owner/repo"
                  aria-label={c.repo}
                  pattern="https://github[.]com/[a-zA-Z0-9._\-]+/[a-zA-Z0-9._\-]+/?"
                  required
                  maxLength={260}
                />
                <div className="flex flex-wrap justify-between gap-3">
                  <Input
                    className="max-w-44"
                    aria-label={c.release}
                    name="version"
                    required
                    pattern="[0-9]+[.][0-9]+[.][0-9]+"
                    placeholder="1.0.0"
                    maxLength={32}
                  />
                  <Button type="submit" disabled={busy || !sid}>
                    {c.submit}
                  </Button>
                </div>
              </form>
            </div>
          )}
          {message && (
            <div className="mt-2 text-small" role="status">
              {message}
            </div>
          )}
        </div>
      ) : (
        session && (
          <div className="mx-chips" role="group" aria-label={c.marketTitle}>
            {(['', ...kinds, 'avatar-pack', 'card'] as const).map((k) => (
              <button
                className="mx-chip"
                key={k}
                aria-pressed={choice === k}
                onClick={() => setChoice(k)}
              >
                {k ? c[k] : c.all}
              </button>
            ))}
          </div>
        )
      )}
      {failed ? (
        retry
      ) : !visible ? (
        mine || session ? (
          loading
        ) : null
      ) : visible.length ? (
        <ListingGroup
          key={filter}
          title={mine ? c.mine : c.market}
          items={visible}
          install={install}
          mine={mine}
        />
      ) : null}
      {session && !mine && (
        <>
          {directory?.checkedAt && (
            <div className="mt-4 flex flex-wrap items-center justify-between gap-2 text-small text-secondary">
              <span>
                {c.marketSynced} · {new Date(directory.checkedAt).toLocaleString()}
              </span>
              {(directory.stale || upstreamFailed) && (
                <span role="status" className="text-warning">
                  {c.marketStale}
                </span>
              )}
            </div>
          )}
          {upstreamFailed ? retry : !upstream ? loading : null}
          {verified.length > 0 && (
            <ListingGroup
              key={'official' + filter}
              title={c.official}
              items={verified}
              mine={false}
            />
          )}
          {publicItems.length > 0 && (
            <ListingGroup
              key={'community' + filter}
              title={c.upstreamCommunity}
              items={publicItems}
              mine={false}
            />
          )}
        </>
      )}
      {(mine || session) &&
        !failed &&
        !upstreamFailed &&
        visible?.length === 0 &&
        (mine || upstream?.length === 0) && (
          <div className="py-12 text-center text-secondary">
            {query || filter || mine ? c.empty : c.noPublic}
          </div>
        )}
    </>
  )
}
export function Portal({ snapshot }: { snapshot: WorkspaceSnapshot }) {
  const [page, setPage] = useState<'discover' | 'mine'>('discover')
  const [query, setQuery] = useState('')
  return (
    <ConsolePage
      market
      items={['discover', 'mine']}
      page={page}
      select={(tab) => {
        setPage(tab)
        setQuery('')
      }}
      email={snapshot.account.email}
    >
      <div className="mx">
        <div className="mb-4 flex flex-wrap items-center justify-between gap-3">
          <p className={muted}>{page === 'mine' ? c.mine : c.marketHint}</p>
          <SearchBox value={query} label={c.find} change={setQuery} />
        </div>
        <Market key={page} session={snapshot.sessionId} query={query} mine={page === 'mine'} />
      </div>
    </ConsolePage>
  )
}
