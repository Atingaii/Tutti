import { useState, type ReactNode } from 'react'
import {
  ArrowDown01Icon,
  ArrowRight01Icon,
  CheckmarkCircle02Icon,
  Clock01Icon,
  ComputerIcon,
  Copy01Icon,
  GithubIcon,
  GoogleIcon,
  LinkSquare01Icon,
  Mail01Icon,
  SearchRemoveIcon,
  Shield01Icon,
  Ticket01Icon,
  Wrench01Icon,
} from '@hugeicons/core-free-icons'
import { Badge } from '@renderer/components/ui/badge'
import { Button } from '@renderer/components/ui/button'
import {
  Empty,
  EmptyContent,
  EmptyDescription,
  EmptyHeader,
  EmptyMedia,
  EmptyTitle,
} from '@renderer/components/ui/empty'
import { Input } from '@renderer/components/ui/input'
import { Switch } from '@renderer/components/ui/switch'
import { Glyph } from './console-controls'
import { copy as c, kinds, language } from './management'
import {
  actionToneOf,
  activityOf,
  buildPlatformSummary,
  clientIconOf,
  clientLabelOf,
  compareVersionsDesc,
  copyLabel,
  deviceStateOf,
  displayNameOf,
  effectiveLimitOf,
  fmt,
  formatDate,
  formatRelative,
  getMaxActiveRevision,
  initialsOf,
  isDeviceStale,
  isDeviceWaiting,
  isSafeAvatarUrl,
  isUserAtLimit,
  registrationLabel,
  resolveEntityLabel,
  waitingLabelOf,
  type AdminListing,
  type AuditEvent,
  type AuthProvider,
  type ClientVersion,
  type Device,
  type DrillTarget,
  type EntityMaps,
  type Member,
  type PendingAction,
  type Policy,
} from './admin-model'

const SELECT_CLASS = 'console-select'

export function MemberAvatar({ user, size = 'md' }: { user?: Member; size?: 'sm' | 'md' | 'lg' }) {
  const [failedUrl, setFailedUrl] = useState<string | null>(null)
  const avatarUrl = user?.avatarUrl
  const showImage = isSafeAvatarUrl(avatarUrl) && failedUrl !== avatarUrl
  const sizeClass = size === 'sm' ? 'console-avatar--sm' : size === 'lg' ? 'console-avatar--lg' : ''
  const toneClass = user?.disabled
    ? 'opacity-50'
    : user?.role === 'admin' && !showImage
      ? 'bg-info-tint text-info'
      : ''

  return (
    <span className={`console-avatar overflow-hidden ${sizeClass} ${toneClass}`.trim()}>
      {showImage ? (
        <img
          src={avatarUrl}
          alt=""
          className="size-full object-cover"
          onError={() => setFailedUrl(avatarUrl)}
        />
      ) : user?.role === 'admin' ? (
        <Glyph icon={Shield01Icon} size={size === 'sm' ? 13 : 16} />
      ) : user ? (
        <span className="leading-none">{initialsOf(user)}</span>
      ) : (
        <span className="leading-none">?</span>
      )}
    </span>
  )
}

export function ProviderBadges({
  providers,
  showFallback = false,
}: {
  providers?: readonly AuthProvider[]
  showFallback?: boolean
}) {
  const list = providers?.filter((p) => p === 'google' || p === 'github') ?? []
  if (!list.length) {
    if (!showFallback) return null
    return (
      <span className="inline-flex items-center gap-1 text-small text-secondary">
        <Glyph icon={Mail01Icon} size={13} />
        {c.providerEmailOnly}
      </span>
    )
  }
  return (
    <span className="inline-flex flex-wrap items-center gap-1.5">
      {list.map((provider) => (
        <span key={provider} className="console-provider-chip">
          <Glyph icon={provider === 'google' ? GoogleIcon : GithubIcon} size={12} />
          {provider === 'google' ? c.providerGoogle : c.providerGithub}
        </span>
      ))}
    </span>
  )
}

export function PagedList<T>({
  items,
  shown,
  onMore,
  hasActiveFilter,
  onResetFilters,
  renderItem,
}: {
  items: readonly T[]
  shown: number
  onMore: () => void
  hasActiveFilter: boolean
  onResetFilters?: () => void
  renderItem: (item: T, index: number) => ReactNode
}) {
  if (!items.length) {
    return (
      <div className="console-card">
        <Empty className="py-12">
          <EmptyHeader>
            <EmptyMedia variant="icon">
              <Glyph icon={SearchRemoveIcon} size={20} />
            </EmptyMedia>
            <EmptyTitle>{hasActiveFilter ? c.filteredEmptyTitle : c.empty}</EmptyTitle>
            {hasActiveFilter && <EmptyDescription>{c.filteredEmptyBody}</EmptyDescription>}
          </EmptyHeader>
          {hasActiveFilter && onResetFilters && (
            <EmptyContent>
              <Button variant="outline" size="sm" onClick={onResetFilters}>
                {c.resetFilters}
              </Button>
            </EmptyContent>
          )}
        </Empty>
      </div>
    )
  }

  return (
    <div className="console-list">
      {items.slice(0, shown).map(renderItem)}
      {shown < items.length && (
        <div className="flex justify-center py-3">
          <Button variant="ghost" size="sm" onClick={onMore}>
            {c.more} · {items.length - shown}
          </Button>
        </div>
      )}
    </div>
  )
}

export function UsersSection({
  users,
  defaultLimit,
  currentAccountId,
  now,
  maps,
  expanded,
  onToggleExpand,
  shown,
  onMore,
  busy,
  hasActiveFilter,
  onResetFilters,
  onConfirm,
  onDrill,
}: {
  users: readonly Member[]
  defaultLimit: number
  currentAccountId: string
  now: number
  maps: EntityMaps
  expanded: string | null
  onToggleExpand: (id: string) => void
  shown: number
  onMore: () => void
  busy: boolean
  hasActiveFilter: boolean
  onResetFilters: () => void
  onConfirm: (pending: PendingAction) => void
  onDrill: (target: DrillTarget) => void
}) {
  const [copiedEmailId, setCopiedEmailId] = useState<string | null>(null)

  function copyUserEmail(user: Member) {
    void navigator.clipboard
      .writeText(user.email)
      .then(() => {
        setCopiedEmailId(user.id)
        window.setTimeout(() => {
          setCopiedEmailId((curr) => (curr === user.id ? null : curr))
        }, 1800)
      })
      .catch(() => undefined)
  }

  return (
    <PagedList
      items={users}
      shown={shown}
      onMore={onMore}
      hasActiveFilter={hasActiveFilter}
      onResetFilters={onResetFilters}
      renderItem={(u) => {
        const isOpen = expanded === u.id
        const display = displayNameOf(u)
        const limit = effectiveLimitOf(u, defaultLimit)
        const atLimit = isUserAtLimit(u, defaultLimit)
        const lastActiveAt = activityOf(u)
        const ownedDevices = maps.ownerDevices.get(u.id) ?? []
        const showUsernameInline = Boolean(u.name?.trim() && u.username?.trim())
        const showEmailInline = display !== u.email

        return (
          <article key={u.id}>
            <button
              type="button"
              className="console-row-btn"
              aria-expanded={isOpen}
              title={u.email}
              aria-label={`${c.manage} · ${u.email}`}
              onClick={() => onToggleExpand(u.id)}
            >
              <MemberAvatar user={u} />
              <span className="min-w-0 flex-1">
                <span className="flex flex-wrap items-center gap-1.5">
                  <span className="truncate font-medium text-primary">{display}</span>
                  {u.id === currentAccountId && <Badge variant="neutral">{c.you}</Badge>}
                  {u.disabled ? (
                    <Badge variant="error">{c.disabled}</Badge>
                  ) : u.role === 'admin' ? (
                    <Badge variant="info">{c.role}</Badge>
                  ) : null}
                  {!u.disabled && !u.verified && <Badge variant="warning">{c.unverified}</Badge>}
                  {atLimit && <Badge variant="warning">{c.atLimitBadge}</Badge>}
                </span>
                <span className="mt-1 flex flex-wrap items-center gap-x-2 gap-y-1 text-small text-secondary">
                  {showUsernameInline && <span className="truncate">@{u.username}</span>}
                  {showEmailInline && <span className="truncate">{u.email}</span>}
                  {!showEmailInline && !showUsernameInline && (
                    <span>{u.verified ? c.verified : c.unverified}</span>
                  )}
                  <ProviderBadges providers={u.providers} />
                </span>
              </span>
              <span
                className={`hidden w-24 items-center justify-end gap-1.5 text-small tabular-nums sm:flex ${
                  atLimit ? 'font-medium text-warning' : 'text-secondary'
                }`}
                title={c.deviceLimit}
              >
                <Glyph icon={ComputerIcon} size={14} />
                {u.devices} / {limit}
              </span>
              <span
                className="hidden w-32 text-right text-small text-secondary tabular-nums lg:block"
                title={`${c.lastActive} · ${formatDate(lastActiveAt)}`}
              >
                {formatRelative(lastActiveAt, now)}
              </span>
              <span
                className={`shrink-0 text-tertiary transition-transform duration-(--duration-fast) ${
                  isOpen ? 'rotate-180' : ''
                }`}
              >
                <Glyph icon={ArrowDown01Icon} size={15} />
              </span>
            </button>
            {isOpen && (
              <div className="console-row-detail space-y-4">
                <dl className="grid grid-cols-1 gap-x-6 gap-y-3 text-small sm:grid-cols-2 lg:grid-cols-4">
                  <div className="min-w-0">
                    <dt className="text-tertiary">{c.manage}</dt>
                    <dd className="mt-0.5 flex items-center gap-1.5 text-primary">
                      <span className="truncate font-mono text-caption">{u.email}</span>
                      <Button
                        type="button"
                        variant="ghost"
                        size="icon-xs"
                        aria-label={copiedEmailId === u.id ? c.emailCopied : c.copyEmail}
                        title={copiedEmailId === u.id ? c.emailCopied : c.copyEmail}
                        onClick={() => copyUserEmail(u)}
                      >
                        <Glyph
                          icon={copiedEmailId === u.id ? CheckmarkCircle02Icon : Copy01Icon}
                          size={13}
                        />
                      </Button>
                    </dd>
                  </div>
                  <div>
                    <dt className="text-tertiary">{c.providers}</dt>
                    <dd className="mt-0.5 text-primary">
                      <ProviderBadges providers={u.providers} showFallback />
                    </dd>
                  </div>
                  <div>
                    <dt className="text-tertiary">{c.lastActive}</dt>
                    <dd className="mt-0.5 text-primary tabular-nums">{formatDate(lastActiveAt)}</dd>
                  </div>
                  <div>
                    <dt className="text-tertiary">{c.created}</dt>
                    <dd className="mt-0.5 text-primary tabular-nums">{formatDate(u.created)}</dd>
                  </div>
                  <div>
                    <dt className="text-tertiary">{c.last}</dt>
                    <dd className="mt-0.5 text-primary tabular-nums">{formatDate(u.lastLogin)}</dd>
                  </div>
                  <div>
                    <dt className="text-tertiary">{c.deviceLimit}</dt>
                    <dd className="mt-0.5 text-primary tabular-nums">
                      {u.devices} / {limit}
                    </dd>
                  </div>
                </dl>

                <div className="console-subpanel">
                  <div className="flex flex-wrap items-center justify-between gap-2">
                    <span className="text-small font-medium text-primary">
                      {c.userComputers} ({ownedDevices.length})
                    </span>
                    {ownedDevices.length > 0 && (
                      <Button
                        type="button"
                        variant="ghost"
                        size="xs"
                        onClick={() => onDrill({ page: 'devices', filter: 'all', query: u.email })}
                      >
                        {c.viewComputers}
                        <Glyph icon={ArrowRight01Icon} size={13} />
                      </Button>
                    )}
                  </div>
                  {ownedDevices.length === 0 ? (
                    <p className="mt-1 text-small text-secondary">{c.noUserComputers}</p>
                  ) : (
                    <div className="mt-2 flex flex-wrap gap-1.5">
                      {ownedDevices.slice(0, 8).map((d) => (
                        <button
                          key={d.id}
                          type="button"
                          className="console-mini-chip"
                          onClick={() => onDrill({ page: 'devices', filter: 'all', query: d.name })}
                        >
                          <span
                            className={`size-1.5 rounded-full ${
                              d.revoked
                                ? 'bg-danger'
                                : isDeviceWaiting(d)
                                  ? 'bg-warning'
                                  : d.online
                                    ? 'bg-success'
                                    : 'bg-(--text-disabled)'
                            }`}
                          />
                          <span className="max-w-36 truncate">{d.name}</span>
                        </button>
                      ))}
                    </div>
                  )}
                </div>

                <div className="flex flex-wrap items-center justify-between gap-3 border-t border-(--border-subtle) pt-3">
                  <div className="flex flex-wrap items-center gap-2">
                    {u.id !== currentAccountId && (
                      <>
                        {!u.disabled && (
                          <Button
                            type="button"
                            variant="outline"
                            size="sm"
                            disabled={busy}
                            onClick={() => {
                              const promoting = u.role !== 'admin'
                              onConfirm({
                                body: {
                                  action: 'role',
                                  id: u.id,
                                  role: promoting ? 'admin' : 'user',
                                },
                                title: promoting ? c.confirmPromoteTitle : c.confirmDemoteTitle,
                                target: `${display} (${u.email})`,
                                detail: fmt(
                                  promoting ? c.confirmPromoteDesc : c.confirmDemoteDesc,
                                  { target: u.email },
                                ),
                                confirmLabel: promoting ? c.promote : c.demote,
                                tone: 'warning',
                              })
                            }}
                          >
                            {u.role === 'admin' ? c.demote : c.promote}
                          </Button>
                        )}
                        <Button
                          type="button"
                          variant={u.disabled ? 'outline' : 'destructive-outline'}
                          size="sm"
                          disabled={busy}
                          onClick={() => {
                            const disabling = !u.disabled
                            onConfirm({
                              body: { action: 'disable', id: u.id, disabled: disabling },
                              title: disabling ? c.confirmDisableTitle : c.confirmEnableTitle,
                              target: `${display} (${u.email})`,
                              detail: fmt(disabling ? c.confirmDisableDesc : c.confirmEnableDesc, {
                                target: u.email,
                              }),
                              confirmLabel: disabling ? c.disable : c.enable,
                              tone: disabling ? 'danger' : 'default',
                            })
                          }}
                        >
                          {u.disabled ? c.enable : c.disable}
                        </Button>
                      </>
                    )}
                    {!!u.verified && !u.disabled && (
                      <Button
                        type="button"
                        variant="outline"
                        size="sm"
                        disabled={busy}
                        onClick={() =>
                          onConfirm({
                            body: { action: 'reset', id: u.id, language },
                            title: c.confirmResetTitle,
                            target: `${display} (${u.email})`,
                            detail: fmt(c.confirmResetDesc, { target: u.email }),
                            confirmLabel: c.reset,
                            tone: 'default',
                          })
                        }
                      >
                        {c.reset}
                      </Button>
                    )}
                  </div>
                  <form
                    key={`${u.id}-${u.deviceLimit ?? 'default'}`}
                    className="flex flex-wrap items-center gap-2"
                    onSubmit={(event) => {
                      event.preventDefault()
                      const raw = new FormData(event.currentTarget).get('limit')
                      const parsed = raw ? Number(raw) : null
                      const limitText =
                        parsed === null
                          ? fmt(c.confirmLimitDefault, { limit: defaultLimit })
                          : String(parsed)
                      onConfirm({
                        body: { action: 'limit', id: u.id, limit: parsed },
                        title: c.confirmLimitTitle,
                        target: `${display} (${u.email})`,
                        detail: fmt(c.confirmLimitDesc, { target: u.email, limit: limitText }),
                        confirmLabel: c.limit,
                        tone: 'default',
                      })
                    }}
                  >
                    <Input
                      aria-label={c.deviceLimit}
                      title={fmt(c.limitDefaultHint, { limit: defaultLimit })}
                      className="w-20 tabular-nums"
                      name="limit"
                      type="number"
                      min={1}
                      max={100}
                      defaultValue={u.deviceLimit ?? ''}
                      placeholder={String(defaultLimit)}
                    />
                    <Button type="submit" size="sm" variant="outline" disabled={busy}>
                      {c.limit}
                    </Button>
                  </form>
                </div>
              </div>
            )}
          </article>
        )
      }}
    />
  )
}

export function DevicesSection({
  devices,
  allDevices,
  now,
  maps,
  shown,
  onMore,
  busy,
  hasActiveFilter,
  onResetFilters,
  onConfirm,
  onDrill,
}: {
  devices: readonly Device[]
  allDevices: readonly Device[]
  now: number
  maps: EntityMaps
  shown: number
  onMore: () => void
  busy: boolean
  hasActiveFilter: boolean
  onResetFilters: () => void
  onConfirm: (pending: PendingAction) => void
  onDrill: (target: DrillTarget) => void
}) {
  const maxRevision = getMaxActiveRevision(allDevices)

  return (
    <PagedList
      items={devices}
      shown={shown}
      onMore={onMore}
      hasActiveFilter={hasActiveFilter}
      onResetFilters={onResetFilters}
      renderItem={(m) => {
        const state = deviceStateOf(m)
        const waiting = isDeviceWaiting(m)
        const stale = isDeviceStale(m, now)
        const behind =
          !m.revoked && m.revision !== null && maxRevision !== null && m.revision < maxRevision
        const owner = maps.users.get(m.owner)
        const ownerName = owner ? displayNameOf(owner) : m.owner
        const avatarTone = m.revoked
          ? 'bg-danger-tint text-danger'
          : waiting
            ? 'bg-warning-tint text-warning'
            : m.online
              ? 'bg-success-tint text-success'
              : ''

        return (
          <article
            key={m.id}
            className="flex flex-wrap items-center justify-between gap-3 px-4 py-4 sm:px-5"
          >
            <div className="flex min-w-0 flex-1 basis-64 items-start gap-3">
              <span className={`console-avatar mt-0.5 ${avatarTone}`}>
                <Glyph icon={ComputerIcon} size={17} />
              </span>
              <div className="min-w-0 flex-1 wrap-anywhere">
                <div className="flex flex-wrap items-center gap-1.5">
                  <strong className="font-medium text-primary">{m.name}</strong>
                  <Badge
                    variant={
                      state === 'connected' ? 'success' : state === 'revoked' ? 'error' : 'neutral'
                    }
                  >
                    <span
                      className={`size-1.5 rounded-full ${
                        state === 'connected'
                          ? 'bg-success'
                          : state === 'revoked'
                            ? 'bg-danger'
                            : 'bg-(--text-disabled)'
                      }`}
                    />
                    {c[state]}
                  </Badge>
                  {waiting && m.waiting && (
                    <Badge variant="warning">
                      <Glyph icon={Clock01Icon} size={11} />
                      {fmt(c.waitingReason, { reason: waitingLabelOf(m.waiting) })}
                    </Badge>
                  )}
                  {stale && <Badge variant="neutral">{c.stale}</Badge>}
                  {m.revision !== null && (
                    <span
                      className={`rounded-md px-1.5 py-0.5 font-mono text-caption tabular-nums ${
                        behind ? 'bg-warning-tint text-warning' : 'bg-subtle text-secondary'
                      }`}
                      title={behind ? fmt(c.behindBuild, { latest: maxRevision }) : undefined}
                    >
                      r{m.revision}
                    </span>
                  )}
                </div>
                <div className="mt-1 flex flex-wrap items-center gap-x-2 gap-y-1 text-small text-secondary">
                  {owner ? (
                    <button
                      type="button"
                      className="console-inline-link"
                      title={c.viewOwner}
                      onClick={() =>
                        onDrill({
                          page: 'users',
                          filter: 'all',
                          query: owner.email,
                          expandUserId: owner.id,
                        })
                      }
                    >
                      {ownerName}
                      {ownerName !== owner.email && (
                        <span className="text-tertiary"> ({owner.email})</span>
                      )}
                    </button>
                  ) : (
                    <span>{ownerName}</span>
                  )}
                  <span aria-hidden="true">·</span>
                  <code className="font-mono text-caption text-tertiary">{m.id.slice(0, 8)}</code>
                  <span aria-hidden="true">·</span>
                  <span title={`${c.seen} · ${formatDate(m.seen)}`}>
                    {c.seen} · {formatRelative(m.seen, now)}
                  </span>
                </div>
              </div>
            </div>
            <Button
              type="button"
              variant="destructive-outline"
              size="sm"
              disabled={busy}
              onClick={() =>
                onConfirm({
                  body: { action: m.revoked ? 'unbind' : 'revoke', id: m.id, confirm: m.id },
                  title: m.revoked ? c.confirmUnbindTitle : c.confirmRevokeTitle,
                  target: `${m.name} · ${owner?.email ?? ownerName}`,
                  detail: fmt(m.revoked ? c.confirmUnbindDesc : c.confirmRevokeDesc, {
                    target: m.name,
                  }),
                  confirmLabel: m.revoked ? c.unbind : c.revoke,
                  tone: 'danger',
                })
              }
            >
              {m.revoked ? c.unbind : c.revoke}
            </Button>
          </article>
        )
      }}
    />
  )
}

export function ReviewSection({
  listings,
  maps,
  shown,
  onMore,
  busy,
  hasActiveFilter,
  onResetFilters,
  onConfirm,
  onDrill,
}: {
  listings: readonly AdminListing[]
  maps: EntityMaps
  shown: number
  onMore: () => void
  busy: boolean
  hasActiveFilter: boolean
  onResetFilters: () => void
  onConfirm: (pending: PendingAction) => void
  onDrill: (target: DrillTarget) => void
}) {
  return (
    <PagedList
      items={listings}
      shown={shown}
      onMore={onMore}
      hasActiveFilter={hasActiveFilter}
      onResetFilters={onResetFilters}
      renderItem={(l) => {
        const owner = maps.users.get(l.owner)
        const stateVariant =
          l.state === 'published'
            ? 'success'
            : l.state === 'pending'
              ? 'warning'
              : l.state === 'rejected'
                ? 'error'
                : 'neutral'

        return (
          <article key={l.id} className="space-y-3 px-4 py-4 sm:px-5">
            <div className="min-w-0 space-y-1.5 wrap-anywhere">
              <div className="flex flex-wrap items-center gap-2">
                <a
                  className="inline-flex items-center gap-1.5 font-medium text-primary hover:underline"
                  target="_blank"
                  rel="noopener noreferrer"
                  href={l.url}
                >
                  {l.name}
                  <Glyph icon={LinkSquare01Icon} size={14} />
                </a>
                <Badge variant={stateVariant}>{c[l.state]}</Badge>
                {!!l.featured && <Badge variant="recommended">{c.recommended}</Badge>}
                <span className="font-mono text-caption text-tertiary">{l.version}</span>
              </div>
              <p className="text-ui text-primary">{l.description}</p>
              <div className="flex flex-wrap items-center gap-x-2 gap-y-1 text-small text-secondary">
                {owner ? (
                  <button
                    type="button"
                    className="console-inline-link"
                    onClick={() =>
                      onDrill({
                        page: 'users',
                        filter: 'all',
                        query: owner.email,
                        expandUserId: owner.id,
                      })
                    }
                  >
                    {displayNameOf(owner)}
                  </button>
                ) : (
                  <span>{l.owner}</span>
                )}
                <span aria-hidden="true">·</span>
                <span className="truncate">{l.url}</span>
                {l.updated ? (
                  <>
                    <span aria-hidden="true">·</span>
                    <span>{formatDate(l.updated)}</span>
                  </>
                ) : null}
              </div>
            </div>

            <div className="flex flex-wrap items-center justify-between gap-3 border-t border-(--border-subtle) pt-3">
              <form
                className="flex flex-wrap items-center gap-3"
                onSubmit={(e) => {
                  e.preventDefault()
                  const f = new FormData(e.currentTarget)
                  onConfirm({
                    body: {
                      action: 'review',
                      state: 'published',
                      id: l.id,
                      kind: f.get('kind'),
                      featured: f.has('featured'),
                    },
                    title: c.confirmPublishTitle,
                    target: `${l.name} (${l.version})`,
                    detail: fmt(c.confirmPublishDesc, { target: l.name }),
                    confirmLabel: l.state === 'published' ? c.save : c.approve,
                    tone: 'default',
                  })
                }}
              >
                <select
                  name="kind"
                  aria-label={l.name}
                  className={SELECT_CLASS}
                  defaultValue={l.kind}
                >
                  {kinds.map((k) => (
                    <option key={k} value={k}>
                      {c[k]}
                    </option>
                  ))}
                </select>
                <label className="flex items-center gap-2 text-small text-secondary">
                  <Switch name="featured" defaultChecked={!!l.featured} />
                  {c.feature}
                </label>
                <Button type="submit" size="sm" disabled={busy}>
                  {l.state === 'published' ? c.save : c.approve}
                </Button>
              </form>
              <Button
                type="button"
                variant={l.state === 'published' ? 'outline' : 'destructive-outline'}
                size="sm"
                disabled={busy}
                onClick={() => {
                  const hiding = l.state === 'published'
                  onConfirm({
                    body: {
                      action: 'review',
                      id: l.id,
                      state: hiding ? 'hidden' : 'rejected',
                    },
                    title: hiding ? c.confirmHideTitle : c.confirmRejectTitle,
                    target: `${l.name} (${l.version})`,
                    detail: fmt(hiding ? c.confirmHideDesc : c.confirmRejectDesc, {
                      target: l.name,
                    }),
                    confirmLabel: hiding ? c.hide : c.reject,
                    tone: 'danger',
                  })
                }}
              >
                {l.state === 'published' ? c.hide : c.reject}
              </Button>
            </div>
          </article>
        )
      }}
    />
  )
}

export function PolicySection({
  policy,
  invites,
  invite,
  copied,
  busy,
  onConfirm,
  onCreateInvite,
  onCopyInvite,
}: {
  policy: Policy
  invites: number
  invite: string
  copied: boolean
  busy: boolean
  onConfirm: (pending: PendingAction) => void
  onCreateInvite: () => void
  onCopyInvite: () => void
}) {
  const [registration, setRegistration] = useState(policy.registration)
  const [announcement, setAnnouncement] = useState(policy.announcement)
  const [maintenance, setMaintenance] = useState(policy.maintenance)

  const regDescription =
    registration === 'open'
      ? c.registrationOpenDesc
      : registration === 'invite'
        ? c.registrationInviteDesc
        : c.registrationClosedDesc

  return (
    <div className="grid max-w-4xl gap-5">
      <form
        className="console-list"
        onSubmit={(e) => {
          e.preventDefault()
          const f = new FormData(e.currentTarget)
          const nextLimit = Number(f.get('limit'))
          onConfirm({
            body: {
              action: 'policy',
              registration,
              announcement,
              limit: nextLimit,
              maintenance,
            },
            title: c.confirmPolicyTitle,
            target: c.policy,
            detail: fmt(c.confirmPolicyDesc, {
              registration: registrationLabel(registration),
              limit: nextLimit,
              maintenance: maintenance ? c.on : c.off,
            }),
            confirmLabel: c.save,
            tone: maintenance || registration === 'closed' ? 'warning' : 'default',
          })
        }}
      >
        <div className="space-y-5 p-5">
          <div>
            <h2 className="text-subheading font-semibold text-primary">{c.policyAccessTitle}</h2>
            <p className="mt-0.5 text-small text-secondary">{c.policyAccessDesc}</p>
          </div>
          <div className="flex flex-wrap items-start justify-between gap-4">
            <div className="min-w-0 flex-1">
              <label htmlFor="admin-policy-reg" className="block font-medium text-primary">
                {c.registration}
              </label>
              <p className="mt-0.5 text-small text-secondary">{regDescription}</p>
            </div>
            <select
              id="admin-policy-reg"
              className={SELECT_CLASS}
              name="registration"
              value={registration}
              onChange={(e) => setRegistration(e.target.value)}
            >
              <option value="open">{c.open}</option>
              <option value="invite">{c.inviteOnly}</option>
              <option value="closed">{c.closed}</option>
            </select>
          </div>
          <div className="flex flex-wrap items-center justify-between gap-4">
            <label htmlFor="admin-policy-limit" className="font-medium text-primary">
              {c.deviceLimit}
            </label>
            <Input
              id="admin-policy-limit"
              name="limit"
              className="w-24 tabular-nums"
              type="number"
              required
              min="1"
              max="100"
              defaultValue={policy.limit}
            />
          </div>
        </div>

        <div className="space-y-5 p-5">
          <div>
            <h2 className="text-subheading font-semibold text-primary">{c.policyNoticesTitle}</h2>
            <p className="mt-0.5 text-small text-secondary">{c.policyNoticesDesc}</p>
          </div>
          <div className="block">
            <div className="flex items-center justify-between gap-2">
              <label htmlFor="admin-policy-announcement" className="font-medium text-primary">
                {c.announcement}
              </label>
              <span className="text-caption text-tertiary tabular-nums">
                {announcement.length} / 500
              </span>
            </div>
            <textarea
              id="admin-policy-announcement"
              className="mt-2 block w-full rounded-lg border border-border bg-background p-3 text-ui text-primary focus:border-focused focus:outline-none"
              rows={3}
              maxLength={500}
              placeholder={c.announcementPlaceholder}
              value={announcement}
              onChange={(e) => setAnnouncement(e.target.value)}
              name="announcement"
            />
          </div>
          <label className="flex flex-wrap items-center justify-between gap-4">
            <span className="min-w-0 flex-1">
              <span className="flex items-center gap-2 font-medium text-primary">
                {c.maintenance}
                {maintenance && (
                  <Badge variant="warning">
                    <Glyph icon={Wrench01Icon} size={11} />
                    {c.on}
                  </Badge>
                )}
              </span>
              <span className="mt-0.5 block text-small text-secondary">{c.maintenanceHint}</span>
            </span>
            <Switch
              name="maintenance"
              checked={maintenance}
              onCheckedChange={(checked) => setMaintenance(checked)}
            />
          </label>
          <div className="flex justify-end pt-1">
            <Button type="submit" disabled={busy}>
              {c.save}
            </Button>
          </div>
        </div>
      </form>

      <div className="console-card p-5">
        <div className="flex flex-wrap items-start justify-between gap-4">
          <div className="min-w-0 flex-1">
            <h2 className="flex items-center gap-2 text-subheading font-semibold text-primary">
              <Glyph icon={Ticket01Icon} size={16} />
              {c.policyInvitesTitle}
            </h2>
            <p className="mt-0.5 text-small text-secondary">{c.policyInvitesDesc}</p>
            <p className="mt-2 text-small text-primary tabular-nums">
              {c.valid} · <strong>{invites}</strong>
            </p>
          </div>
          <Button type="button" variant="outline" disabled={busy} onClick={onCreateInvite}>
            {c.invite}
          </Button>
        </div>
        {invite && (
          <div className="console-subpanel mt-4 space-y-2 wrap-anywhere">
            <div className="flex flex-wrap items-center gap-3">
              <code className="font-mono text-code select-all">{invite}</code>
              <Button type="button" size="sm" variant="outline" onClick={onCopyInvite}>
                <Glyph icon={copied ? CheckmarkCircle02Icon : Copy01Icon} size={14} />
                {copied ? c.copied : c.copy}
              </Button>
            </div>
            <p className="text-small text-secondary">{c.inviteHint}</p>
          </div>
        )}
      </div>
    </div>
  )
}

export function VersionsSection({
  versions,
  shown,
  onMore,
}: {
  versions: readonly ClientVersion[]
  shown: number
  onMore: () => void
}) {
  const [platform, setPlatform] = useState<string>('all')
  const platforms = buildPlatformSummary(versions)
  const totalAccounts = versions.reduce((sum, item) => sum + item.count, 0)
  const filtered = [...versions]
    .filter((v) => platform === 'all' || v.client === platform)
    .sort(compareVersionsDesc)
  const filteredTotal = filtered.reduce((sum, item) => sum + item.count, 0)

  return (
    <div className="space-y-4">
      <p className="text-small text-secondary">{c.activity}</p>
      {platforms.length > 0 && (
        <div className="flex flex-wrap gap-2">
          <button
            type="button"
            aria-pressed={platform === 'all'}
            className="console-platform-pill"
            onClick={() => setPlatform('all')}
          >
            <span>{c.allPlatforms}</span>
            <span className="text-tertiary tabular-nums">{totalAccounts}</span>
          </button>
          {platforms.map((p) => (
            <button
              key={p.client}
              type="button"
              aria-pressed={platform === p.client}
              className="console-platform-pill"
              onClick={() => setPlatform(platform === p.client ? 'all' : p.client)}
            >
              <Glyph icon={clientIconOf(p.client)} size={14} />
              <span>{p.label}</span>
              <span className="text-tertiary tabular-nums">
                {p.count} ({p.share}%)
              </span>
            </button>
          ))}
        </div>
      )}
      <PagedList
        items={filtered}
        shown={shown}
        onMore={onMore}
        hasActiveFilter={platform !== 'all'}
        onResetFilters={() => setPlatform('all')}
        renderItem={(v) => {
          const share = filteredTotal > 0 ? Math.round((v.count / filteredTotal) * 100) : 0
          return (
            <div
              key={`${v.client}-${v.version}`}
              className="flex flex-wrap items-center justify-between gap-4 px-4 py-3.5 sm:px-5"
            >
              <div className="flex min-w-0 items-center gap-3">
                <span className="console-avatar console-avatar--sm">
                  <Glyph icon={clientIconOf(v.client)} size={14} />
                </span>
                <div className="min-w-0">
                  <div className="flex items-center gap-2">
                    <span className="font-medium text-primary">{clientLabelOf(v.client)}</span>
                    <code className="rounded bg-subtle px-1.5 py-0.5 font-mono text-caption text-secondary">
                      v{v.version}
                    </code>
                  </div>
                </div>
              </div>
              <div className="flex items-center gap-4">
                <div className="console-bar-track hidden w-28 sm:block" aria-hidden="true">
                  <div
                    className="console-bar-fill"
                    style={{ width: `${Math.max(share, v.count > 0 ? 4 : 0)}%` }}
                  />
                </div>
                <span className="w-28 text-right text-small text-primary tabular-nums">
                  <strong>{v.count}</strong> <span className="text-tertiary">({share}%)</span>
                </span>
              </div>
            </div>
          )
        }}
      />
    </div>
  )
}

export function AuditSection({
  events,
  now,
  maps,
  shown,
  onMore,
  hasActiveFilter,
  onResetFilters,
  onDrill,
}: {
  events: readonly AuditEvent[]
  now: number
  maps: EntityMaps
  shown: number
  onMore: () => void
  hasActiveFilter: boolean
  onResetFilters: () => void
  onDrill: (target: DrillTarget) => void
}) {
  return (
    <PagedList
      items={events}
      shown={shown}
      onMore={onMore}
      hasActiveFilter={hasActiveFilter}
      onResetFilters={onResetFilters}
      renderItem={(e, idx) => {
        const tone = actionToneOf(e.action)
        const badgeVariant = tone === 'danger' ? 'error' : tone
        const actorUser = maps.users.get(e.actor)
        const targetUser = e.target ? maps.users.get(e.target) : undefined
        const targetDevice = e.target ? maps.devices.get(e.target) : undefined
        const detailLabel = e.detail ? resolveEntityLabel(e.detail, maps) : null

        return (
          <div
            key={`${e.at}-${e.actor}-${e.action}-${idx}`}
            className="flex flex-wrap items-center justify-between gap-3 px-4 py-3.5 sm:px-5"
          >
            <div className="flex min-w-0 flex-1 flex-wrap items-center gap-2 wrap-anywhere">
              <Badge variant={badgeVariant}>{copyLabel(e.action)}</Badge>
              {actorUser ? (
                <button
                  type="button"
                  className="console-inline-link inline-flex items-center gap-1.5 font-medium text-primary"
                  onClick={() =>
                    onDrill({
                      page: 'users',
                      filter: 'all',
                      query: actorUser.email,
                      expandUserId: actorUser.id,
                    })
                  }
                >
                  <MemberAvatar user={actorUser} size="sm" />
                  <span>{displayNameOf(actorUser)}</span>
                </button>
              ) : (
                <span className="font-medium text-primary">
                  {resolveEntityLabel(e.actor, maps)}
                </span>
              )}
              {e.target && (
                <>
                  <span className="text-tertiary" aria-hidden="true">
                    →
                  </span>
                  {targetUser ? (
                    <button
                      type="button"
                      className="console-inline-link text-secondary"
                      onClick={() =>
                        onDrill({
                          page: 'users',
                          filter: 'all',
                          query: targetUser.email,
                          expandUserId: targetUser.id,
                        })
                      }
                    >
                      {displayNameOf(targetUser)}
                    </button>
                  ) : targetDevice ? (
                    <button
                      type="button"
                      className="console-inline-link text-secondary"
                      onClick={() =>
                        onDrill({
                          page: 'devices',
                          filter: 'all',
                          query: targetDevice.name,
                        })
                      }
                    >
                      {targetDevice.name}
                    </button>
                  ) : (
                    <span className="text-secondary">{resolveEntityLabel(e.target, maps)}</span>
                  )}
                </>
              )}
              {detailLabel && <Badge variant="neutral">{detailLabel}</Badge>}
            </div>
            <span
              className="shrink-0 text-small text-secondary tabular-nums"
              title={formatDate(e.at)}
            >
              {formatRelative(e.at, now)}
            </span>
          </div>
        )
      }}
    />
  )
}
