import './console.css'
import { useEffect, useMemo, useState } from 'react'
import { AlertDialog } from '@base-ui/react/alert-dialog'
import {
  Alert02Icon,
  AlertCircleIcon,
  Cancel01Icon,
  CheckmarkCircle02Icon,
  InformationCircleIcon,
  RefreshIcon,
  Shield01Icon,
} from '@hugeicons/core-free-icons'
import { marketplaceBrowsing } from '@renderer/lib/product'
import { Button } from '@renderer/components/ui/button'
import {
  Empty,
  EmptyContent,
  EmptyDescription,
  EmptyHeader,
  EmptyMedia,
  EmptyTitle,
} from '@renderer/components/ui/empty'
import { Skeleton } from '@renderer/components/ui/skeleton'
import { WorkspaceError, type WorkspaceSnapshot } from './api'
import { ConsolePage, Glyph, SearchBox } from './console-controls'
import { copy as c, manage } from './management'
import {
  ADMIN_TABS,
  AUDIT_FILTERS,
  auditCategoryOf,
  buildEntityMaps,
  DEVICE_FILTERS,
  displayNameOf,
  filterAndSortDevices,
  filterAndSortUsers,
  filterAuditEvents,
  fmt,
  formatTimeOnly,
  isDeviceWaiting,
  matchesDeviceFilter,
  matchesUserFilter,
  REVIEW_FILTERS,
  USER_FILTERS,
  type AdminTab,
  type AuditFilter,
  type DeviceFilter,
  type DeviceSort,
  type DrillTarget,
  type Overview,
  type PendingAction,
  type ReviewFilter,
  type TabFilter,
  type UserFilter,
  type UserSort,
} from './admin-model'
import { AdminRelays } from './admin-relays'
import { AdminOverview } from './admin-overview'
import {
  AuditSection,
  DevicesSection,
  MemberAvatar,
  PolicySection,
  ReviewSection,
  UsersSection,
  VersionsSection,
} from './admin-sections'

function defaultFilterFor(page: AdminTab): TabFilter {
  return page === 'audit' ? 'auditAll' : 'all'
}

function subtitleFor(page: AdminTab): string {
  switch (page) {
    case 'relays':
      return c.relayPanel.subtitle
    case 'overview':
      return c.overviewSubtitle
    case 'users':
      return c.usersSubtitle
    case 'devices':
      return c.devicesSubtitle
    case 'review':
      return c.reviewSubtitle
    case 'policy':
      return c.policySubtitle
    case 'version':
      return c.versionSubtitle
    case 'audit':
      return c.auditSubtitle
  }
}

export function Admin({ snapshot, onBack }: { snapshot: WorkspaceSnapshot; onBack?: () => void }) {
  const [page, setPage] = useState<AdminTab>('overview')
  const [query, setQuery] = useState('')
  const [data, setData] = useState<Overview | null>(null)
  const [fetchedAt, setFetchedAt] = useState<number>(0)
  const [busy, setBusy] = useState(true)
  const [message, setMessage] = useState('')
  const [invite, setInvite] = useState('')
  const [revision, refresh] = useState(0)
  const sid = snapshot.sessionId
  const [filter, setFilter] = useState<TabFilter>('all')
  const [userSort, setUserSort] = useState<UserSort>('active')
  const [deviceSort, setDeviceSort] = useState<DeviceSort>('attention')
  const [confirmation, confirm] = useState<PendingAction | null>(null)
  const [failed, setFailed] = useState(false)
  const [copied, setCopied] = useState(false)
  const [shown, setShown] = useState(30)
  const [expanded, setExpanded] = useState<string | null>(null)

  useEffect(() => {
    if (page !== 'overview' || busy || confirmation || !fetchedAt || failed) return
    const check = () => {
      if (!document.hidden && Date.now() - fetchedAt >= 60000) refresh((i) => i + 1)
    }
    const timer = setInterval(check, 60000)
    document.addEventListener('visibilitychange', check)
    return () => {
      clearInterval(timer)
      document.removeEventListener('visibilitychange', check)
    }
  }, [page, busy, confirmation, fetchedAt, failed])
  useEffect(() => {
    document.querySelector('.workspace-console main')?.scrollTo({ top: 0 })
  }, [page])
  useEffect(() => {
    let current = true
    void manage<Overview>(sid, { action: 'overview' })
      .then((next) => {
        if (!current) return
        setData(next)
        setFetchedAt(Date.now())
        setFailed(false)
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

  async function execute(body: Record<string, unknown>) {
    if (busy) return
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
        return
      }
      setFailed(true)
      setMessage(c.error)
      setBusy(false)
    }
  }

  const now = data?.now ?? fetchedAt
  const maps = useMemo(() => (data ? buildEntityMaps(data) : null), [data])
  const selfMember = maps?.users.get(snapshot.account.id)

  const filteredUsers = useMemo(() => {
    if (!data || !maps) return []
    const f = (USER_FILTERS as readonly string[]).includes(filter) ? (filter as UserFilter) : 'all'
    return filterAndSortUsers(
      data.users,
      f,
      userSort,
      query,
      data.policy.limit,
      now,
      maps.ownerDevices,
    )
  }, [data, maps, filter, userSort, query, now])

  const filteredDevices = useMemo(() => {
    if (!data || !maps) return []
    const f = (DEVICE_FILTERS as readonly string[]).includes(filter)
      ? (filter as DeviceFilter)
      : 'all'
    return filterAndSortDevices(data.devices, f, deviceSort, query, now, maps)
  }, [data, maps, filter, deviceSort, query, now])

  const filteredListings = useMemo(() => {
    if (!data || !maps) return []
    const f = (REVIEW_FILTERS as readonly string[]).includes(filter)
      ? (filter as ReviewFilter)
      : 'all'
    const q = query.trim().toLowerCase()
    return data.listings.filter((l) => {
      if (f !== 'all' && l.state !== f) return false
      if (!q) return true
      const owner = maps.users.get(l.owner)
      return [l.name, l.url, owner?.email ?? '', owner?.name ?? '', owner?.username ?? '']
        .join(' ')
        .toLowerCase()
        .includes(q)
    })
  }, [data, maps, filter, query])

  const filteredEvents = useMemo(() => {
    if (!data || !maps) return []
    const f = (AUDIT_FILTERS as readonly string[]).includes(filter)
      ? (filter as AuditFilter)
      : 'auditAll'
    return filterAuditEvents(data.events, f, query, maps)
  }, [data, maps, filter, query])

  function select(next: AdminTab) {
    setPage(next)
    setFilter(defaultFilterFor(next))
    setQuery('')
    setMessage('')
    setInvite('')
    setShown(30)
    setExpanded(null)
  }

  function drill(target: DrillTarget) {
    setPage(target.page)
    setFilter(target.filter ?? defaultFilterFor(target.page))
    setQuery(target.query ?? '')
    setMessage('')
    setInvite('')
    setShown(30)
    setExpanded(target.expandUserId ?? null)
  }

  function resetCurrentFilters() {
    setFilter(defaultFilterFor(page))
    setQuery('')
    setShown(30)
    setExpanded(null)
  }

  const pageFilters: readonly TabFilter[] | null =
    page === 'users'
      ? USER_FILTERS
      : page === 'devices'
        ? DEVICE_FILTERS
        : page === 'review'
          ? REVIEW_FILTERS
          : page === 'audit'
            ? AUDIT_FILTERS
            : null

  function filterCount(f: TabFilter): number {
    if (!data) return 0
    if (page === 'users') {
      return data.users.filter((u) => matchesUserFilter(u, f as UserFilter, data.policy.limit, now))
        .length
    }
    if (page === 'devices') {
      return data.devices.filter((m) => matchesDeviceFilter(m, f as DeviceFilter, now)).length
    }
    if (page === 'review') {
      return data.listings.filter((l) => f === 'all' || l.state === f).length
    }
    if (page === 'audit') {
      return data.events.filter((e) => f === 'auditAll' || auditCategoryOf(e.action) === f).length
    }
    return 0
  }

  const hasActiveFilter = filter !== defaultFilterFor(page) || query.trim().length > 0
  const searchLabel =
    page === 'review'
      ? c.find
      : page === 'devices'
        ? c.searchDevices
        : page === 'audit'
          ? c.searchAudit
          : c.search

  const listTotals =
    page === 'users'
      ? { shown: filteredUsers.length, total: data?.users.length ?? 0 }
      : page === 'devices'
        ? { shown: filteredDevices.length, total: data?.devices.length ?? 0 }
        : page === 'review'
          ? { shown: filteredListings.length, total: data?.listings.length ?? 0 }
          : page === 'audit'
            ? { shown: filteredEvents.length, total: data?.events.length ?? 0 }
            : null

  const waitingDevicesCount = data ? data.devices.filter(isDeviceWaiting).length : 0
  const pendingReviewCount =
    data && marketplaceBrowsing ? data.listings.filter((l) => l.state === 'pending').length : 0

  function renderContent(d: Overview) {
    if (!maps) return null
    switch (page) {
      case 'overview':
        return (
          <AdminOverview
            data={d}
            now={now}
            maps={maps}
            showReview={marketplaceBrowsing}
            onDrill={drill}
          />
        )
      case 'relays':
        return <AdminRelays sid={sid} revision={revision} />
      case 'users':
        return (
          <UsersSection
            users={filteredUsers}
            defaultLimit={d.policy.limit}
            currentAccountId={snapshot.account.id}
            now={now}
            maps={maps}
            expanded={expanded}
            onToggleExpand={(id) => setExpanded(expanded === id ? null : id)}
            shown={shown}
            onMore={() => setShown((s) => s + 30)}
            busy={busy}
            hasActiveFilter={hasActiveFilter}
            onResetFilters={resetCurrentFilters}
            onConfirm={confirm}
            onDrill={drill}
          />
        )
      case 'devices':
        return (
          <DevicesSection
            devices={filteredDevices}
            allDevices={d.devices}
            now={now}
            maps={maps}
            shown={shown}
            onMore={() => setShown((s) => s + 30)}
            busy={busy}
            hasActiveFilter={hasActiveFilter}
            onResetFilters={resetCurrentFilters}
            onConfirm={confirm}
            onDrill={drill}
          />
        )
      case 'review':
        return (
          <ReviewSection
            listings={filteredListings}
            maps={maps}
            shown={shown}
            onMore={() => setShown((s) => s + 30)}
            busy={busy}
            hasActiveFilter={hasActiveFilter}
            onResetFilters={resetCurrentFilters}
            onConfirm={confirm}
            onDrill={drill}
          />
        )
      case 'policy':
        return (
          <PolicySection
            key={JSON.stringify(d.policy)}
            policy={d.policy}
            invites={d.invites}
            invite={invite}
            copied={copied}
            busy={busy}
            onConfirm={confirm}
            onCreateInvite={() => void execute({ action: 'invite' })}
            onCopyInvite={() =>
              void navigator.clipboard
                .writeText(invite)
                .then(() => setCopied(true))
                .catch(() => {
                  setFailed(true)
                  setMessage(c.copyFailed)
                })
            }
          />
        )
      case 'version':
        return (
          <VersionsSection
            versions={d.versions}
            shown={shown}
            onMore={() => setShown((s) => s + 30)}
          />
        )
      case 'audit':
        return (
          <AuditSection
            events={filteredEvents}
            now={now}
            maps={maps}
            shown={shown}
            onMore={() => setShown((s) => s + 30)}
            hasActiveFilter={hasActiveFilter}
            onResetFilters={resetCurrentFilters}
            onDrill={drill}
          />
        )
    }
  }

  return (
    <ConsolePage
      onBack={onBack}
      wide
      email={snapshot.account.email}
      displayName={selfMember ? displayNameOf(selfMember) : snapshot.account.username}
      avatar={selfMember ? <MemberAvatar user={selfMember} /> : undefined}
      subtitle={subtitleFor(page)}
      items={ADMIN_TABS.filter((tab) => tab !== 'review' || marketplaceBrowsing)}
      page={page}
      select={select}
      counts={
        data
          ? {
              users: data.users.length,
              devices: data.devices.length,
              review: pendingReviewCount,
            }
          : {}
      }
      alerts={
        data
          ? {
              ...(waitingDevicesCount > 0 ? { devices: waitingDevicesCount } : {}),
              ...(pendingReviewCount > 0 ? { review: pendingReviewCount } : {}),
            }
          : {}
      }
      tools={
        <>
          {fetchedAt > 0 && (
            <span className="hidden text-caption text-tertiary tabular-nums sm:inline">
              {fmt(c.updatedAt, { time: formatTimeOnly(fetchedAt) })}
            </span>
          )}
          <Button
            type="button"
            variant="outline"
            size="sm"
            disabled={busy}
            onClick={() => {
              setMessage('')
              setBusy(true)
              refresh((i) => i + 1)
            }}
          >
            <Glyph
              icon={RefreshIcon}
              size={15}
              className={busy ? 'motion-safe:animate-spin' : undefined}
            />
            {c.refresh}
          </Button>
        </>
      }
    >
      <section aria-busy={busy} className="space-y-4">
        {pageFilters && (
          <div className="space-y-2.5">
            <div className="flex flex-wrap items-center justify-between gap-3">
              <div className="console-filter-tray">
                {pageFilters.map((f) => (
                  <button
                    key={f}
                    type="button"
                    aria-pressed={f === filter}
                    className="console-filter-btn"
                    onClick={() => {
                      setFilter(f)
                      setShown(30)
                      setExpanded(null)
                    }}
                  >
                    <span>{c[f]}</span>
                    {data && (
                      <span className="text-caption text-tertiary tabular-nums">
                        {filterCount(f)}
                      </span>
                    )}
                  </button>
                ))}
              </div>
              <div className="flex w-full min-w-0 items-center justify-end gap-2 sm:w-80">
                {page === 'users' && (
                  <select
                    aria-label={c.sortLabel}
                    className="console-select"
                    value={userSort}
                    onChange={(e) => {
                      setUserSort(e.target.value as UserSort)
                      setShown(30)
                    }}
                  >
                    <option value="active">{c.sortActive}</option>
                    <option value="joined">{c.sortJoined}</option>
                    <option value="devices">{c.sortDevices}</option>
                    <option value="name">{c.sortName}</option>
                  </select>
                )}
                {page === 'devices' && (
                  <select
                    aria-label={c.sortLabel}
                    className="console-select"
                    value={deviceSort}
                    onChange={(e) => {
                      setDeviceSort(e.target.value as DeviceSort)
                      setShown(30)
                    }}
                  >
                    <option value="attention">{c.sortAttention}</option>
                    <option value="status">{c.sortStatus}</option>
                    <option value="seen">{c.sortSeen}</option>
                    <option value="revision">{c.sortRevision}</option>
                    <option value="name">{c.sortName}</option>
                  </select>
                )}
                <SearchBox
                  value={query}
                  label={searchLabel}
                  change={(v) => {
                    setQuery(v)
                    setShown(30)
                    setExpanded(null)
                  }}
                />
              </div>
            </div>

            {data && listTotals && hasActiveFilter && (
              <div className="flex flex-wrap items-center justify-between gap-2 text-small text-secondary">
                <span className="tabular-nums">
                  {fmt(c.showingCount, { shown: listTotals.shown, total: listTotals.total })}
                </span>
                <Button type="button" variant="ghost" size="xs" onClick={resetCurrentFilters}>
                  {c.resetFilters}
                </Button>
              </div>
            )}
          </div>
        )}

        {message && (
          <div
            role={failed ? 'alert' : 'status'}
            className={`console-notice ${failed ? 'console-notice--danger' : 'console-notice--success'}`}
          >
            <Glyph icon={failed ? AlertCircleIcon : CheckmarkCircle02Icon} size={16} />
            <span className="min-w-0 flex-1">{message}</span>
            <Button
              type="button"
              variant="ghost"
              size="icon-xs"
              aria-label={c.dismiss}
              onClick={() => setMessage('')}
            >
              <Glyph icon={Cancel01Icon} size={14} />
            </Button>
          </div>
        )}

        {!data && busy ? (
          page === 'overview' ? (
            <div className="space-y-4">
              <div className="grid grid-cols-2 gap-2.5 sm:gap-3.5 lg:grid-cols-4">
                {[0, 1, 2, 3].map((n) => (
                  <Skeleton key={n} className="h-28 rounded-xl" />
                ))}
              </div>
              <div className="grid grid-cols-1 gap-4 lg:grid-cols-12">
                <Skeleton className="h-72 rounded-xl lg:col-span-7" />
                <Skeleton className="h-72 rounded-xl lg:col-span-5" />
              </div>
            </div>
          ) : (
            <div className="space-y-2.5">
              {[0, 1, 2, 3].map((n) => (
                <Skeleton key={n} className="h-18 rounded-xl" />
              ))}
            </div>
          )
        ) : !data && failed ? (
          <div className="console-card">
            <Empty className="py-14">
              <EmptyHeader>
                <EmptyMedia variant="icon">
                  <Glyph icon={AlertCircleIcon} size={20} />
                </EmptyMedia>
                <EmptyTitle>{c.loadErrorTitle}</EmptyTitle>
                <EmptyDescription>{c.loadErrorBody}</EmptyDescription>
              </EmptyHeader>
              <EmptyContent>
                <Button
                  type="button"
                  variant="outline"
                  size="sm"
                  onClick={() => {
                    setFailed(false)
                    setMessage('')
                    setBusy(true)
                    refresh((i) => i + 1)
                  }}
                >
                  <Glyph icon={RefreshIcon} size={14} />
                  {c.retry}
                </Button>
              </EmptyContent>
            </Empty>
          </div>
        ) : (
          data && renderContent(data)
        )}
      </section>

      <AlertDialog.Root
        open={confirmation !== null}
        onOpenChange={(open) => {
          if (!open && !busy) confirm(null)
        }}
      >
        <AlertDialog.Portal>
          <AlertDialog.Backdrop className="fixed inset-0 z-40 bg-(--scrim)" />
          <AlertDialog.Popup className="fixed top-1/2 left-1/2 z-50 w-[min(27rem,92vw)] -translate-1/2 rounded-2xl border border-border bg-background p-5 text-ui text-primary shadow-dialog">
            {confirmation && (
              <>
                <div className="flex items-start gap-3">
                  <span
                    className={`mt-0.5 grid size-9 shrink-0 place-items-center rounded-xl ${
                      confirmation.tone === 'danger'
                        ? 'bg-danger-tint text-danger'
                        : confirmation.tone === 'warning'
                          ? 'bg-warning-tint text-warning'
                          : 'bg-subtle text-secondary'
                    }`}
                  >
                    <Glyph
                      icon={
                        confirmation.tone === 'danger'
                          ? Alert02Icon
                          : confirmation.tone === 'warning'
                            ? Shield01Icon
                            : InformationCircleIcon
                      }
                      size={18}
                    />
                  </span>
                  <div className="min-w-0 flex-1">
                    <AlertDialog.Title className="text-base font-semibold text-primary">
                      {confirmation.title}
                    </AlertDialog.Title>
                    <p className="mt-1.5 rounded-lg bg-subtle px-2.5 py-1.5 text-small font-medium wrap-anywhere text-primary">
                      {confirmation.target}
                    </p>
                  </div>
                </div>
                <AlertDialog.Description className="my-4 leading-relaxed wrap-anywhere text-secondary">
                  {confirmation.detail}
                </AlertDialog.Description>
                <div className="flex flex-wrap justify-end gap-2">
                  <AlertDialog.Close render={<Button variant="outline" disabled={busy} />}>
                    {c.cancel}
                  </AlertDialog.Close>
                  <Button
                    type="button"
                    variant={confirmation.tone === 'danger' ? 'destructive' : 'default'}
                    disabled={busy}
                    onClick={() => void execute(confirmation.body)}
                  >
                    {confirmation.confirmLabel}
                  </Button>
                </div>
              </>
            )}
          </AlertDialog.Popup>
        </AlertDialog.Portal>
      </AlertDialog.Root>
    </ConsolePage>
  )
}
