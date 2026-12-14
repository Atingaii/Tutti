import { useState, useEffect, type ReactNode } from 'react'
import { marketplaceBrowsing } from '@renderer/lib/product'
import { Button } from '@renderer/components/ui/button'
import { Input } from '@renderer/components/ui/input'
import { Skeleton } from '@renderer/components/ui/skeleton'
import { AlertDialog } from '@base-ui/react/alert-dialog'
import {
  ArrowDown01Icon,
  ComputerIcon,
  RefreshIcon,
  Shield01Icon,
  Copy01Icon,
  CheckmarkCircle02Icon,
  SearchRemoveIcon,
  LinkSquare01Icon,
  InformationCircleIcon,
} from '@hugeicons/core-free-icons'
import { Switch } from '@renderer/components/ui/switch'
import { ConsolePage, Glyph, SearchBox } from './console-controls'
import { WorkspaceError, type WorkspaceSnapshot } from './api'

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
const row = 'flex flex-wrap items-center justify-between gap-3 px-4 sm:px-5 py-4'
const filters = {
  users: ['all', 'admins', 'disabled'],
  devices: ['all', 'connected', 'offline', 'revoked'],
  review: ['all', 'pending', 'published', 'hidden', 'rejected'],
} as const
type Filter = (typeof filters)[keyof typeof filters][number]
const roleOf = (u: Member) => (u.disabled ? 'disabled' : u.role === 'admin' ? 'admins' : 'user')
const stateOf = (m: Device) => (m.revoked ? 'revoked' : m.online ? 'connected' : 'offline')

const muted = 'text-small text-secondary leading-relaxed'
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
  const [filter, setFilter] = useState<Filter>('all')
  const [confirmation, confirm] = useState<{
    body: Record<string, unknown>
    description: string
  } | null>(null)
  const [failed, setFailed] = useState(false)
  const [copied, setCopied] = useState(false)
  const [shown, setShown] = useState(30)
  const [expanded, setExpanded] = useState<string | null>(null)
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
        } else {
          setFailed(true)
          setMessage(c.error)
        }
      })
      .finally(() => {
        if (current) setBusy(false)
      })
    return () => {
      current = false
    }
  }, [sid, revision])
  async function update(body: Record<string, unknown>, description?: string) {
    if (busy) return
    if (description) {
      confirm({ body, description })
      return
    }
    confirm(null)
    setFailed(false)
    setCopied(false)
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
      setFailed(true)
      setMessage(c.error)
      setBusy(false)
    }
  }
  const matches = (...words: (string | null)[]) =>
    words.join(' ').toLowerCase().includes(query.trim().toLowerCase())
  const names = new Map(data?.users.map((u) => [u.id, u.email]))
  const name = (id: string) => names.get(id) ?? id
  function action(title: string, body: Record<string, unknown>, target: string) {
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
  function list<T>(items: T[], content: (item: T, i: number) => ReactNode) {
    if (!items.length)
      return (
        <div className="grid justify-items-center gap-3 py-16 text-secondary">
          <Glyph icon={SearchRemoveIcon} size={25} />
          {c.empty}
        </div>
      )
    return (
      <div className="console-list">
        {items.slice(0, shown).map(content)}
        {shown < items.length && (
          <div className="flex justify-center py-3">
            <Button variant="ghost" size="sm" onClick={() => setShown(shown + 30)}>
              {c.more} · {items.length - shown}
            </Button>
          </div>
        )}
      </div>
    )
  }
  function render(d: Overview) {
    switch (page) {
      case 'users':
        return list(
          d.users.filter(
            (u) =>
              (filter === 'all' || roleOf(u) === filter) &&
              matches(u.email, u.username, ...(ownerDevices.get(u.id) ?? [])),
          ),
          (u) => (
            <article key={u.id}>
              <button
                type="button"
                className="flex w-full items-center gap-3 rounded-[inherit] px-4 py-4 text-left hover:bg-hover sm:gap-4 sm:px-5"
                aria-expanded={expanded === u.id}
                title={u.email}
                aria-label={c.manage + ' · ' + u.email}
                onClick={() => setExpanded(expanded === u.id ? null : u.id)}
              >
                <span
                  className={
                    'console-avatar ' +
                    (u.disabled ? 'opacity-50' : u.role === 'admin' ? 'bg-info-tint text-info' : '')
                  }
                >
                  {u.role === 'admin' ? (
                    <Glyph icon={Shield01Icon} />
                  ) : (
                    (u.username || u.email).slice(0, 1).toUpperCase()
                  )}
                </span>
                <span className="min-w-0 flex-1">
                  <span className="flex items-center gap-2">
                    <span className="truncate font-medium">{u.username || u.email}</span>
                    {u.id === snapshot.account.id && (
                      <span className="shrink-0 text-small text-secondary">{c.you}</span>
                    )}
                  </span>
                  <span className="mt-1 block truncate text-small text-secondary">
                    {u.username ? u.email : u.verified ? c.verified : c.unverified}
                  </span>
                </span>
                <span
                  className="hidden w-24 items-center gap-2 text-secondary tabular-nums sm:flex"
                  title={c.deviceLimit}
                >
                  <Glyph icon={ComputerIcon} size={15} />
                  {u.devices} / {u.deviceLimit ?? d.policy.limit}
                </span>
                <span className="hidden w-40 text-small text-secondary xl:block" title={c.last}>
                  {date(u.lastLogin)}
                </span>
                <span
                  className={
                    'rounded-md px-2 py-1 text-small ' +
                    (u.disabled
                      ? 'bg-danger-tint text-danger'
                      : u.role === 'admin'
                        ? 'bg-info-tint text-info'
                        : 'bg-subtle text-secondary')
                  }
                >
                  {u.disabled ? c.disabled : u.role === 'admin' ? c.role : c.user}
                </span>
                <span
                  className={expanded === u.id ? 'rotate-180 text-secondary' : 'text-secondary'}
                >
                  <Glyph icon={ArrowDown01Icon} size={15} />
                </span>
              </button>
              {expanded === u.id && (
                <div className="space-y-4 px-4 pb-5 sm:px-5 sm:pl-18">
                  <div className="flex flex-wrap gap-x-6 gap-y-1 text-small text-secondary">
                    <span>{u.verified ? c.verified : c.unverified}</span>
                    <span>
                      {c.created} · {date(u.created)}
                    </span>
                    <span>
                      {c.last} · {date(u.lastLogin)}
                    </span>
                    <span>
                      {c.devices} · {u.devices} / {u.deviceLimit ?? d.policy.limit}
                    </span>
                  </div>
                  <div className="flex flex-wrap items-center gap-2">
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
                      key={u.deviceLimit ?? 'default'}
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
                </div>
              )}
            </article>
          ),
        )
      case 'devices':
        return list(
          d.devices.filter(
            (m) =>
              (filter === 'all' || filter === stateOf(m)) && matches(m.name, name(m.owner), m.id),
          ),
          (m) => (
            <article key={m.id} className={row}>
              <span className="console-avatar">
                <Glyph icon={ComputerIcon} />
              </span>
              <div className="min-w-0 flex-1 basis-52 wrap-anywhere">
                <div className="mb-1 flex flex-wrap items-center gap-2">
                  <strong className="font-medium">{m.name}</strong>
                  <span className="flex items-center gap-1.5 text-small text-secondary">
                    <span
                      className={
                        'size-1.5 rounded-full ' +
                        (m.online && !m.revoked ? 'bg-success' : 'bg-(--text-disabled)')
                      }
                    />
                    {c[stateOf(m)]}
                  </span>
                </div>
                <p className={muted}>
                  {name(m.owner)} · {m.id.slice(0, 8)}
                </p>
                <p className={muted}>
                  {c.seen} · {date(m.seen)}{' '}
                  {m.revision && (
                    <>
                      {' '}
                      · r{m.revision} {m.waiting}
                    </>
                  )}
                </p>
              </div>
              {action(
                m.revoked ? c.unbind : c.revoke,
                { action: m.revoked ? 'unbind' : 'revoke', id: m.id, confirm: m.id },
                m.name + ' · ' + name(m.owner),
              )}
            </article>
          ),
        )
      case 'review':
        return list(
          d.listings.filter(
            (l) =>
              (filter === 'all' || filter === l.state) && matches(l.name, l.url, name(l.owner)),
          ),
          (l) => (
            <article key={l.id} className={row}>
              <div className="min-w-0 w-full space-y-1 wrap-anywhere">
                <div className="flex flex-wrap items-center gap-2">
                  <a
                    className="inline-flex items-center gap-1.5 font-medium hover:underline"
                    target="_blank"
                    rel="noopener noreferrer"
                    href={l.url}
                  >
                    {l.name}
                    <Glyph icon={LinkSquare01Icon} size={14} />
                  </a>
                  <span className="rounded-md bg-subtle px-2 py-1 text-small text-secondary">
                    {c[l.state]}
                  </span>
                  <span className="text-secondary">{l.version}</span>
                </div>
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
                <label className="flex items-center gap-2">
                  <Switch name="featured" defaultChecked={!!l.featured} /> {c.feature}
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
          ),
        )
      case 'policy':
        return (
          <div className="console-list max-w-3xl">
            <form
              key={JSON.stringify(d.policy)}
              className="space-y-5 p-5"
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
              <label className="flex items-center justify-between">
                <Switch name="maintenance" defaultChecked={d.policy.maintenance} /> {c.maintenance}
              </label>
              <Button disabled={busy}>{c.save}</Button>
            </form>
            <div className="flex flex-wrap items-center justify-between gap-4 p-5">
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
                <div className="w-full space-y-2 wrap-anywhere">
                  <div className="flex flex-wrap items-center gap-3">
                    <code className="select-all">{invite}</code>
                    <Button
                      size="sm"
                      variant="outline"
                      onClick={() =>
                        void navigator.clipboard
                          .writeText(invite)
                          .then(() => setCopied(true))
                          .catch(() => {
                            setFailed(true)
                            setMessage(c.copyFailed)
                          })
                      }
                    >
                      <Glyph icon={Copy01Icon} />
                      {copied ? c.copied : c.copy}
                    </Button>
                  </div>
                  <p className={muted}>{c.inviteHint}</p>
                </div>
              )}
            </div>
          </div>
        )
      case 'version':
        return (
          <>
            <p className={muted}>{c.activity}</p>
            {list(d.versions, (v) => (
              <div className={row} key={v.client + v.version}>
                <b>
                  {v.client} · {v.version}
                </b>
                {v.count}
              </div>
            ))}
          </>
        )
      case 'audit':
        return list(d.events, (e, i) => (
          <div key={i} className={row}>
            <span className="wrap-anywhere">
              <b>{label(e.action)}</b> · {name(e.actor)} {e.target && ' → ' + name(e.target)}{' '}
              {e.detail && label(name(e.detail))}
            </span>
            <span className={muted}>{date(e.at)}</span>
          </div>
        ))
    }
  }

  const ownerDevices = new Map<string, string[]>()
  for (const device of data?.devices ?? []) {
    const names = ownerDevices.get(device.owner) ?? []
    names.push(device.name)
    ownerDevices.set(device.owner, names)
  }
  const pageFilters =
    page === 'users' || page === 'devices' || page === 'review' ? filters[page] : null
  const total = (f: Filter) => {
    if (!data) return 0
    if (page === 'users') return data.users.filter((u) => f === 'all' || roleOf(u) === f).length
    if (page === 'devices')
      return data.devices.filter((m) => f === 'all' || stateOf(m) === f).length
    return data.listings.filter((l) => f === 'all' || l.state === f).length
  }
  function select(next: typeof page) {
    setPage(next)
    setFilter('all')
    setQuery('')
    setMessage('')
    setInvite('')
    setShown(30)
    setExpanded(null)
  }
  return (
    <ConsolePage
      email={snapshot.account.email}
      items={tabs.filter((tab) => tab !== 'review' || marketplaceBrowsing)}
      page={page}
      select={select}
      counts={
        data
          ? {
              users: data.users.length,
              devices: data.devices.length,
              review: data.listings.filter((l) => l.state === 'pending').length,
            }
          : {}
      }
      tools={
        <Button
          variant="outline"
          size="sm"
          disabled={busy}
          onClick={() => {
            setMessage('')
            setBusy(true)
            refresh((i) => i + 1)
          }}
        >
          <Glyph icon={RefreshIcon} size={15} />
          {c.refresh}
        </Button>
      }
    >
      <section aria-busy={busy} className="space-y-4">
        {pageFilters && (
          <div className="flex flex-wrap items-center justify-between gap-3">
            <div className="flex max-w-full items-center gap-1 overflow-x-auto rounded-xl bg-subtle p-1">
              {pageFilters.map((f) => (
                <button
                  key={f}
                  type="button"
                  aria-pressed={f === filter}
                  className="flex items-center gap-2 rounded-lg px-3 py-1.5 whitespace-nowrap text-secondary hover:text-primary aria-pressed:bg-background aria-pressed:font-medium aria-pressed:text-primary aria-pressed:shadow-sm"
                  onClick={() => {
                    setFilter(f)
                    setShown(30)
                    setExpanded(null)
                  }}
                >
                  {c[f]}
                  {data && (
                    <span className="text-small text-tertiary tabular-nums">{total(f)}</span>
                  )}
                </button>
              ))}
            </div>
            <SearchBox
              value={query}
              label={page === 'review' ? c.find : c.search}
              change={(v) => {
                setQuery(v)
                setShown(30)
                setExpanded(null)
              }}
            />
          </div>
        )}
        {message && (
          <p
            role={failed ? 'alert' : 'status'}
            className={
              'flex items-center gap-2 text-small ' + (failed ? 'text-danger' : 'text-success')
            }
          >
            <Glyph icon={failed ? InformationCircleIcon : CheckmarkCircle02Icon} />
            {message}
          </p>
        )}
        {!data && busy ? <Skeleton className="h-64 w-full" /> : data && render(data)}
      </section>
      <AlertDialog.Root
        open={confirmation !== null}
        onOpenChange={(open) => {
          if (!open) confirm(null)
        }}
      >
        <AlertDialog.Portal>
          <AlertDialog.Backdrop className="fixed inset-0 z-40 bg-(--scrim)" />
          <AlertDialog.Popup className="fixed top-1/2 left-1/2 z-50 w-[min(25rem,90vw)] -translate-1/2 rounded-2xl border border-border bg-background p-5 text-ui text-primary shadow-lg">
            <AlertDialog.Title className="text-base font-semibold">{c.confirm}</AlertDialog.Title>
            <AlertDialog.Description className="my-4 wrap-anywhere text-secondary">
              {confirmation?.description}
            </AlertDialog.Description>
            <div className="flex justify-end gap-2">
              <AlertDialog.Close render={<Button variant="outline" />}>
                {c.cancel}
              </AlertDialog.Close>
              <Button onClick={() => confirmation && void update(confirmation.body)}>
                {c.accept}
              </Button>
            </div>
          </AlertDialog.Popup>
        </AlertDialog.Portal>
      </AlertDialog.Root>
    </ConsolePage>
  )
}
