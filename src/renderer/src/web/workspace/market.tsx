import { useEffect, useState, type FormEvent } from 'react'
import { useProfile } from '@renderer/stores/account-preferences'
import { Button, buttonVariants } from '@renderer/components/ui/button'
import { Input } from '@renderer/components/ui/input'
import { Skeleton } from '@renderer/components/ui/skeleton'
import { productIcon } from '@renderer/lib/product'
import { WorkspaceError, type WorkspaceSnapshot } from './api'
import { copy as c, manage, kinds, type Listing } from './management'

interface CatalogRow extends Listing {
  mine: boolean
}
type Official = Pick<Listing, 'id' | 'name' | 'description' | 'kind' | 'version'>
type Install = (kind: 'skill' | 'plugin', url: string) => void
interface Props {
  mine: boolean
  query: string
  install?: Install
  open?: (id: string) => void
  session?: string
}
const cards = 'grid grid-cols-1 gap-3 sm:grid-cols-2 lg:grid-cols-3'
const card =
  'flex min-w-0 flex-col gap-2 rounded-xl border border-border bg-background p-4 text-left wrap-anywhere'
const title = 'mb-3 text-lg font-semibold'
const muted = 'text-sm text-muted-foreground'
export default function Market({ mine, query, install, open, session }: Props) {
  const sid = useProfile((s) => session ?? s.profile?.session)
  const [refresh, reload] = useState(0)
  const [items, setItems] = useState<CatalogRow[] | null>(null)
  const [official, setOfficial] = useState<Official[] | null>(null)
  const [filter, setFilter] = useState('')
  const [error, setError] = useState('')
  const [message, setMessage] = useState('')
  const [busy, setBusy] = useState(false)
  useEffect(() => {
    if (!sid) return
    let current = true
    void manage<{ items: CatalogRow[] }>(sid, { action: 'catalog' })
      .then((data) => {
        if (current) setItems(data.items)
      })
      .catch(() => {
        if (current) setError(c.error)
      })
    if (!mine)
      void manage<{ items: Official[] }>(sid, { action: 'official' })
        .then((data) => {
          if (current) setOfficial(data.items)
        })
        .catch(() => {
          if (current) setOfficial([])
        })
    return () => {
      current = false
    }
  }, [sid, mine, refresh])
  async function submit(e: FormEvent<HTMLFormElement>) {
    e.preventDefault()
    if (!sid || busy) return
    const form = e.currentTarget
    setMessage('')
    setBusy(true)
    try {
      await manage(sid, { ...Object.fromEntries(new FormData(form)), action: 'submit' })
      form.reset()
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
  const match = (item: Official) =>
    (!filter || filter === item.kind) &&
    [item.name, item.description, c[item.kind]]
      .join(' ')
      .toLowerCase()
      .includes(query.trim().toLowerCase())
  const visible = items?.filter((i) => (mine ? i.mine : i.state === 'published') && match(i))
  const upstream = official?.filter(match)
  const retry = (
    <Button
      variant="outline"
      onClick={() => {
        setError('')
        reload((n) => n + 1)
      }}
    >
      {c.retry}
    </Button>
  )
  return (
    <div className="space-y-6 pb-10 text-foreground">
      {mine ? (
        <form
          className="max-w-2xl space-y-3 rounded-xl border border-border bg-background p-5"
          onSubmit={(e) => void submit(e)}
        >
          <h2 className={title}>{c.new}</h2>
          <p className={muted}>{c.reviewHint}</p>
          <div className="flex gap-2">
            <Input
              required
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
          <div className="flex justify-between gap-3">
            <Input
              className="max-w-44"
              name="version"
              required
              pattern="[0-9]+[.][0-9]+[.][0-9]+"
              placeholder="1.0.0"
              maxLength={32}
              aria-label={c.release}
            />
            <Button type="submit" disabled={busy || !sid}>
              {c.submit}
            </Button>
          </div>
          <p role="status">{message}</p>
        </form>
      ) : (
        <div className="flex flex-wrap gap-1">
          {['', ...kinds].map((k) => (
            <Button
              key={k}
              size="sm"
              variant={k === filter ? 'secondary' : 'ghost'}
              aria-pressed={k === filter}
              onClick={() => setFilter(k)}
            >
              {k ? c[k as Listing['kind']] : c.all}
            </Button>
          ))}
        </div>
      )}
      {mine || visible?.length || error || !visible ? (
        <section>
          <h2 className={title}>{mine ? c.mine : c.market}</h2>
          {error ? (
            <p role="alert">
              {error} {retry}
            </p>
          ) : !visible ? (
            <Skeleton className="h-24" />
          ) : visible.length === 0 ? (
            <p className={muted}>{c.empty}</p>
          ) : (
            <div className={cards}>
              {visible.map((i) => (
                <article className={card} key={i.id}>
                  <strong>
                    {i.featured ? '★ ' : ''}
                    {i.name}
                  </strong>
                  <p className={muted}>
                    {c[i.kind]} · {i.version} {mine && ' · ' + c[i.state]}
                  </p>
                  <p className="grow text-sm">{i.description}</p>
                  <div className="flex flex-wrap items-center justify-between gap-2">
                    <a
                      href={i.url}
                      target="_blank"
                      rel="noopener noreferrer"
                      className="text-sm underline"
                    >
                      {c.source}
                    </a>
                    {install &&
                      i.state === 'published' &&
                      (i.kind === 'skill' || i.kind === 'agent-plugin') && (
                        <Button
                          variant="outline"
                          size="sm"
                          onClick={() => install(i.kind === 'skill' ? 'skill' : 'plugin', i.url)}
                        >
                          {c.install}
                        </Button>
                      )}
                  </div>
                </article>
              ))}
            </div>
          )}
        </section>
      ) : null}
      {!mine && (
        <section>
          <h2 className={title}>{c.official}</h2>
          {!upstream ? (
            <Skeleton className="h-36" />
          ) : official?.length === 0 ? (
            <p role="alert">
              {c.error} {retry}
            </p>
          ) : !upstream.length ? (
            <p className={muted}>{c.empty}</p>
          ) : (
            <div className={cards}>
              {upstream.map((i) => (
                <article className={card} key={i.id}>
                  <strong>{i.name}</strong>
                  <p className={muted}>
                    {c[i.kind]} · {i.version}
                  </p>
                  <p className="grow text-sm">{i.description}</p>
                  {open && (
                    <Button
                      variant="outline"
                      size="sm"
                      className="self-start"
                      onClick={() => open(i.id)}
                    >
                      {c.view}
                    </Button>
                  )}
                </article>
              ))}
            </div>
          )}
        </section>
      )}
    </div>
  )
}
export function Portal({ snapshot }: { snapshot: WorkspaceSnapshot }) {
  const [mine, setMine] = useState(false)
  const [query, setQuery] = useState('')
  return (
    <main className="min-h-dvh bg-sidebar text-foreground">
      <div className="mx-auto max-w-6xl px-4 sm:px-8">
        <header className="flex flex-wrap items-center justify-between gap-4 py-6">
          <h1 className="flex items-center gap-3 text-xl font-semibold">
            <img src={productIcon} alt="" className="size-8" />
            {c.market}
          </h1>
          <a href="/?manage" className={buttonVariants({ variant: 'outline' })}>
            {c.back}
          </a>
        </header>
        <div className="mb-5 flex flex-wrap gap-3">
          <Button variant={!mine ? 'default' : 'outline'} onClick={() => setMine(false)}>
            {c.discover}
          </Button>
          <Button variant={mine ? 'default' : 'outline'} onClick={() => setMine(true)}>
            {c.mine}
          </Button>
          <Input
            className="min-w-0 sm:ml-auto sm:w-72"
            type="search"
            aria-label={c.find}
            placeholder={c.find}
            value={query}
            onChange={(e) => setQuery(e.target.value)}
          />
        </div>
        {!mine && <p className="mb-4 text-sm text-muted-foreground">{c.marketHint}</p>}
        <Market key={String(mine)} session={snapshot.sessionId} query={query} mine={mine} />
      </div>
    </main>
  )
}
