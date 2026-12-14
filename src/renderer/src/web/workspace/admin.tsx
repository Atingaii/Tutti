import { useState, useEffect, type ReactNode } from 'react'
import { Button, buttonVariants } from '@renderer/components/ui/button'
import { Input } from '@renderer/components/ui/input'
import { Skeleton } from '@renderer/components/ui/skeleton'
import { productIcon } from '@renderer/lib/product'
import { WorkspaceError, type WorkspaceSnapshot } from './api'
import { WORKSPACE_CHANNEL } from './access'
import { copy as c, manage, language, type Listing, kinds } from './management'

interface Member {
  id: string
  email: string
  username: string | null
  disabled: number
  role: 'admin' | 'user'
  verified: number
  devices: number
  deviceLimit: number | null
  created: number | null
  lastLogin: number | null
}
interface Device {
  id: string
  name: string
  owner: string
  revoked: number
  online: boolean
  revision: number | null
  seen: number | null
  waiting: string | null
}
interface Overview {
  users: Member[]
  devices: Device[]
  versions: { client: string; version: string; count: number }[]
  events: {
    at: number
    actor: string
    action: string
    target: string | null
    detail: string | null
  }[]
  listings: (Listing & { owner: string })[]
  invites: number
  policy: { limit: number; registration: string; maintenance: boolean; announcement: string }
}
const tabs = ['users', 'devices', 'review', 'policy', 'version', 'audit'] as const
const formatter = new Intl.DateTimeFormat(language, { dateStyle: 'medium', timeStyle: 'short' })
const date = (time: number | null) => (time ? formatter.format(time) : c.unknown)
const label = (value: string) => (Object.hasOwn(c, value) ? c[value as keyof typeof c] : value)
const row =
  'flex flex-wrap items-center justify-between gap-3 border-b border-border py-4 last:border-b-0'
const muted = 'text-sm text-muted-foreground'
const button =
  'rounded-lg border border-border bg-background px-3 py-2 text-sm hover:bg-muted disabled:opacity-50'
export function Admin({ snapshot }: { snapshot: WorkspaceSnapshot }) {
  const [page, setPage] = useState<(typeof tabs)[number]>('users')
  const [query, setQuery] = useState('')
  const [data, setData] = useState<Overview | null>(null)
  const [busy, setBusy] = useState(true)
  const [message, setMessage] = useState('')
  const [invite, setInvite] = useState('')
  const [revision, refresh] = useState(0)
  const sid = snapshot.sessionId
  useEffect(() => {
    const channel = new BroadcastChannel(WORKSPACE_CHANNEL)
    channel.onmessage = () => location.reload()
    return () => channel.close()
  }, [])
  useEffect(() => {
    let current = true
    void manage<Overview>(sid, { action: 'overview' })
      .then((next) => {
        if (current) setData(next)
      })
      .catch((error: unknown) => {
        if (!current) return
        if (error instanceof WorkspaceError && [401, 403].includes(error.status)) {
          setData(null)
          location.replace('/?manage')
        } else setMessage(c.error)
      })
      .finally(() => {
        if (current) setBusy(false)
      })
    return () => {
      current = false
    }
  }, [sid, revision])
  async function update(body: object, description?: string) {
    if (busy || (description && !window.confirm(c.confirm + '\n' + description))) return
    setBusy(true)
    setMessage('')
    setInvite('')
    try {
      const result = await manage<{ invite?: string }>(sid, body)
      if (result.invite) setInvite(result.invite)
      setMessage(c.saved)
      refresh((i) => i + 1)
    } catch (error) {
      if (error instanceof WorkspaceError && [401, 403].includes(error.status)) {
        setData(null)
        location.replace('/?manage')
      }
      setMessage(c.error)
      setBusy(false)
    }
  }
  const matches = (...words: (string | null)[]) =>
    words.join(' ').toLowerCase().includes(query.trim().toLowerCase())
  const names = new Map(data?.users.map((u) => [u.id, u.email]))
  const name = (id: string) => names.get(id) ?? id
  function action(title: string, body: object, target: string) {
    return (
      <Button
        variant="outline"
        size="sm"
        disabled={busy}
        onClick={() => void update(body, title + ' · ' + target)}
      >
        {title}
      </Button>
    )
  }
  function list(children: ReactNode[]) {
    return children.length ? (
      children
    ) : (
      <div className="py-14 text-center text-muted-foreground">{c.empty}</div>
    )
  }
  function render(d: Overview) {
    switch (page) {
      case 'users':
        return list(
          d.users
            .filter((u) => matches(u.email, u.username))
            .map((u) => (
              <article key={u.id} className={row}>
                <div className="min-w-0 flex-1 basis-72 wrap-anywhere">
                  <div className="flex flex-wrap items-center gap-2">
                    <strong>{u.email}</strong>
                    <span className="rounded-md bg-muted px-2 py-1 text-xs">
                      {u.disabled ? c.disabled : u.role === 'admin' ? c.role : c.user}
                    </span>
                  </div>
                  <p className={muted}>
                    {u.username && u.username + ' · '}
                    {u.verified ? c.verified : c.unverified} · {c.devices} {u.devices}/
                    {u.deviceLimit ?? d.policy.limit}
                  </p>
                  <p className={muted}>
                    {c.last} {date(u.lastLogin)} · {c.created} {date(u.created)}
                  </p>
                </div>
                <details className="max-w-full">
                  <summary
                    aria-label={c.manage + ' · ' + u.email}
                    className="cursor-pointer rounded-lg px-3 py-2 text-sm font-medium hover:bg-muted"
                  >
                    {c.manage}
                  </summary>
                  <div className="mt-2 flex flex-wrap gap-2">
                    {u.id !== snapshot.account.id && (
                      <>
                        {!u.disabled &&
                          action(
                            u.role === 'admin' ? c.demote : c.promote,
                            {
                              action: 'role',
                              id: u.id,
                              role: u.role === 'admin' ? 'user' : 'admin',
                            },
                            u.email,
                          )}
                        {action(
                          u.disabled ? c.enable : c.disable,
                          { action: 'disable', id: u.id, disabled: !u.disabled },
                          u.email,
                        )}
                      </>
                    )}
                    {!!u.verified &&
                      !u.disabled &&
                      action(c.reset, { action: 'reset', id: u.id, language }, u.email)}
                    <form
                      className="flex items-center gap-2"
                      onSubmit={(event) => {
                        event.preventDefault()
                        const limit = new FormData(event.currentTarget).get('limit')
                        void update(
                          { action: 'limit', id: u.id, limit: limit ? Number(limit) : null },
                          u.email + ' · ' + c.limit,
                        )
                      }}
                    >
                      <Input
                        aria-label={c.deviceLimit}
                        className="w-20"
                        name="limit"
                        type="number"
                        min={1}
                        max={100}
                        defaultValue={u.deviceLimit ?? ''}
                        placeholder={String(d.policy.limit)}
                      />
                      <Button size="sm" variant="outline" disabled={busy}>
                        {c.limit}
                      </Button>
                    </form>
                  </div>
                </details>
              </article>
            )),
        )
      case 'devices':
        return list(
          d.devices
            .filter((m) => matches(m.name, name(m.owner)))
            .map((m) => (
              <article key={m.id} className={row}>
                <div className="min-w-0 wrap-anywhere">
                  <strong>{m.name}</strong> ·{' '}
                  {m.revoked ? c.revoked : m.online ? c.connected : c.offline}
                  <p className={muted}>
                    {name(m.owner)} · {m.id.slice(0, 8)} · {c.seen} {date(m.seen)}
                  </p>
                  {m.revision && (
                    <p className={muted}>
                      r{m.revision} {m.waiting}
                    </p>
                  )}
                </div>
                {action(
                  m.revoked ? c.unbind : c.revoke,
                  { action: m.revoked ? 'unbind' : 'revoke', id: m.id, confirm: m.id },
                  m.name + ' · ' + name(m.owner),
                )}
              </article>
            )),
        )
      case 'review':
        return list(
          d.listings.map((l) => (
            <article key={l.id} className={row}>
              <div className="min-w-0 basis-full wrap-anywhere">
                <a
                  href={l.url}
                  target="_blank"
                  rel="noopener noreferrer"
                  className="font-semibold underline"
                >
                  {l.name}
                </a>{' '}
                · {l.version} · {c[l.state]} {!!l.featured && '★'}
                <p>{l.description}</p>
                <p className={muted}>
                  {name(l.owner)} · {l.url}
                </p>
              </div>
              <form
                className="flex flex-wrap items-center gap-3"
                onSubmit={(e) => {
                  e.preventDefault()
                  const f = new FormData(e.currentTarget)
                  void update(
                    {
                      action: 'review',
                      state: 'published',
                      id: l.id,
                      kind: f.get('kind'),
                      featured: f.has('featured'),
                    },
                    c.approve + ' · ' + l.name,
                  )
                }}
              >
                <select name="kind" aria-label={l.name} className={button} defaultValue={l.kind}>
                  {kinds.map((k) => (
                    <option key={k} value={k}>
                      {c[k]}
                    </option>
                  ))}
                </select>
                <label>
                  <input type="checkbox" name="featured" defaultChecked={!!l.featured} />{' '}
                  {c.feature}
                </label>
                <Button size="sm" disabled={busy}>
                  {l.state === 'published' ? c.save : c.approve}
                </Button>
              </form>
              {action(
                l.state === 'published' ? c.hide : c.reject,
                {
                  action: 'review',
                  id: l.id,
                  state: l.state === 'published' ? 'hidden' : 'rejected',
                },
                l.name,
              )}
            </article>
          )),
        )
      case 'policy':
        return (
          <div className="max-w-xl space-y-6 pt-4">
            <form
              key={JSON.stringify(d.policy)}
              className="space-y-4"
              onSubmit={(e) => {
                e.preventDefault()
                const f = new FormData(e.currentTarget)
                void update(
                  {
                    action: 'policy',
                    registration: f.get('registration'),
                    announcement: f.get('announcement'),
                    limit: Number(f.get('limit')),
                    maintenance: f.has('maintenance'),
                  },
                  c.policy,
                )
              }}
            >
              <label className="flex items-center justify-between">
                {c.registration}
                <select className={button} name="registration" defaultValue={d.policy.registration}>
                  <option value="open">{c.open}</option>
                  <option value="invite">{c.inviteOnly}</option>
                  <option value="closed">{c.closed}</option>
                </select>
              </label>
              <label className="flex items-center justify-between">
                {c.deviceLimit}
                <Input
                  name="limit"
                  className="w-24"
                  type="number"
                  required
                  min="1"
                  max="100"
                  defaultValue={d.policy.limit}
                />
              </label>
              <label className="block">
                {c.announcement}
                <textarea
                  className="mt-2 block w-full rounded-lg border border-border p-3"
                  rows={3}
                  maxLength={500}
                  defaultValue={d.policy.announcement}
                  name="announcement"
                />
              </label>
              <label className="block">
                <input type="checkbox" name="maintenance" defaultChecked={d.policy.maintenance} />{' '}
                {c.maintenance}
              </label>
              <Button disabled={busy}>{c.save}</Button>
            </form>
            <p>
              {c.valid} · {d.invites}
            </p>
            <Button
              variant="outline"
              disabled={busy}
              onClick={() => void update({ action: 'invite' })}
            >
              {c.invite}
            </Button>
            {invite && (
              <div className="wrap-anywhere">
                <code className="select-all">{invite}</code>
                <p className={muted}>{c.inviteHint}</p>
              </div>
            )}
          </div>
        )
      case 'version':
        return (
          <>
            <p className={muted}>{c.activity}</p>
            {list(
              d.versions.map((v) => (
                <div className={row} key={v.client + v.version}>
                  <b>
                    {v.client} · {v.version}
                  </b>
                  {v.count}
                </div>
              )),
            )}
          </>
        )
      case 'audit':
        return list(
          d.events.map((e, i) => (
            <div key={i} className={row}>
              <span className="wrap-anywhere">
                <b>{label(e.action)}</b> · {name(e.actor)} {e.target && ' → ' + name(e.target)}{' '}
                {e.detail && label(name(e.detail))}
              </span>
              <span className={muted}>{date(e.at)}</span>
            </div>
          )),
        )
    }
  }
  return (
    <main className="min-h-dvh bg-sidebar text-foreground">
      <div className="mx-auto max-w-6xl px-4 pb-12 sm:px-8">
        <header className="flex flex-wrap items-center justify-between gap-3 py-6">
          <h1 className="flex items-center gap-3 font-heading text-xl font-bold">
            <img src={productIcon} alt="" className="size-8" />
            Tutti · {c.admin}
          </h1>
          <a href="/?manage" className={buttonVariants({ variant: 'outline' })}>
            {c.back}
          </a>
        </header>
        {!data && busy ? (
          <Skeleton className="h-64 w-full" />
        ) : (
          data && (
            <div className="mb-6 grid grid-cols-2 gap-3 sm:grid-cols-4">
              {[
                [c.total, data.users.length],
                [c.admins, data.users.filter((u) => u.role === 'admin').length],
                [c.online, data.devices.filter((m) => m.online).length],
                [c.pending, data.listings.filter((l) => l.state === 'pending').length],
              ].map(([title, count]) => (
                <div className="rounded-xl border border-border bg-background p-4" key={title}>
                  <div className={muted}>{title}</div>
                  <strong className="text-2xl tabular-nums">{count}</strong>
                </div>
              ))}
            </div>
          )
        )}
        <nav className="mb-3 flex flex-wrap gap-2">
          {tabs.map((tab) => (
            <Button
              key={tab}
              size="sm"
              variant={tab === page ? 'default' : 'ghost'}
              aria-pressed={tab === page}
              onClick={() => {
                setPage(tab)
                setQuery('')
                setMessage('')
                setInvite('')
              }}
            >
              {c[tab]}
            </Button>
          ))}
        </nav>
        <section
          aria-busy={busy}
          className="rounded-xl border border-border bg-background px-4 sm:px-6"
        >
          <div className={row}>
            <h2 className="font-semibold">{c[page]}</h2>
            <div className="flex max-w-full items-center gap-2">
              {(page === 'users' || page === 'devices') && (
                <Input
                  className="min-w-0 sm:w-80"
                  type="search"
                  value={query}
                  onChange={(e) => setQuery(e.target.value)}
                  placeholder={c.search}
                  aria-label={c.search}
                />
              )}
              <Button
                variant="outline"
                disabled={busy}
                onClick={() => {
                  setMessage('')
                  setBusy(true)
                  refresh((i) => i + 1)
                }}
              >
                {c.refresh}
              </Button>
            </div>
          </div>
          <p role="status" className="text-sm">
            {message}
          </p>
          {data && <div className="pb-4">{render(data)}</div>}
        </section>
      </div>
    </main>
  )
}
