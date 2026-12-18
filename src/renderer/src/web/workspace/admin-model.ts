import { Globe02Icon, LaptopIcon, PackageIcon, SmartPhone01Icon } from '@hugeicons/core-free-icons'
import type { IconSvgElement } from '@hugeicons/react'
import { copy as c, language, type Listing } from './management'

export type AuthProvider = 'google' | 'github'

export interface Member {
  id: string
  email: string
  username: string | null
  name?: string | null
  avatarUrl?: string | null
  providers?: AuthProvider[]
  disabled: number
  role: 'admin' | 'user'
  verified: number
  devices: number
  deviceLimit: number | null
  created: number | null
  lastLogin: number | null
  lastActive?: number | null
}

export interface Device {
  id: string
  name: string
  owner: string
  revoked: number
  online: boolean
  revision: number | null
  seen: number | null
  waiting: string | null
}

export interface ClientVersion {
  client: string
  version: string
  count: number
}

export interface AuditEvent {
  at: number
  actor: string
  action: string
  target: string | null
  detail: string | null
}

export interface AdminListing extends Listing {
  owner: string
  updated?: number
}

export interface Policy {
  limit: number
  registration: string
  maintenance: boolean
  announcement: string
}

export interface Overview {
  users: Member[]
  devices: Device[]
  versions: ClientVersion[]
  events: AuditEvent[]
  listings: AdminListing[]
  invites: number
  policy: Policy
  now?: number
}

export const ADMIN_TABS = [
  'overview',
  'users',
  'devices',
  'relays',
  'review',
  'policy',
  'version',
  'audit',
] as const
export type AdminTab = (typeof ADMIN_TABS)[number]

export const USER_FILTERS = [
  'all',
  'active7d',
  'admins',
  'unverifiedFilter',
  'atLimit',
  'disabled',
] as const
export type UserFilter = (typeof USER_FILTERS)[number]

export const DEVICE_FILTERS = [
  'all',
  'connected',
  'offline',
  'waiting',
  'stale',
  'revoked',
] as const
export type DeviceFilter = (typeof DEVICE_FILTERS)[number]

export const REVIEW_FILTERS = ['all', 'pending', 'published', 'hidden', 'rejected'] as const
export type ReviewFilter = (typeof REVIEW_FILTERS)[number]

export const AUDIT_FILTERS = ['auditAll', 'auditSecurity', 'auditAccess', 'auditAdmin'] as const
export type AuditFilter = (typeof AUDIT_FILTERS)[number]

export type TabFilter = UserFilter | DeviceFilter | ReviewFilter | AuditFilter

export type UserSort = 'active' | 'joined' | 'devices' | 'name'
export type DeviceSort = 'attention' | 'status' | 'seen' | 'revision' | 'name'
export type TrendWindow = 7 | 14 | 30

export interface PendingAction {
  body: Record<string, unknown>
  title: string
  target: string
  detail: string
  confirmLabel: string
  tone: 'default' | 'warning' | 'danger'
}

export interface DrillTarget {
  page: AdminTab
  filter?: TabFilter
  query?: string
  expandUserId?: string
}

export interface AttentionItem {
  id: string
  label: string
  hint: string
  count: number
  tone: 'danger' | 'warning' | 'info' | 'neutral'
  target: DrillTarget
}

export interface TrendDay {
  start: number
  shortLabel: string
  fullLabel: string
  count: number
}

export interface RegistrationTrend {
  days: TrendDay[]
  total: number
  max: number
  peak: TrendDay | null
  missingCreated: number
}

export interface ActivityBuckets {
  within24h: number
  days2to7: number
  days8to30: number
  unknown: number
  dormant: number
  active24h: number
  active7d: number
  active30d: number
  enabledTotal: number
}

export interface PlatformSummary {
  client: string
  label: string
  count: number
  share: number
}

export interface EntityMaps {
  users: Map<string, Member>
  devices: Map<string, Device>
  listings: Map<string, AdminListing>
  ownerDevices: Map<string, Device[]>
}

export const DAY_MS = 86_400_000
export const STALE_DAYS = 7

const SAFE_AVATAR_RE = /^data:image\/(?:jpeg|png);base64,[A-Za-z0-9+/=\s]+$/i

const dateTimeFormatter = new Intl.DateTimeFormat(language, {
  dateStyle: 'medium',
  timeStyle: 'short',
})
const shortDayFormatter = new Intl.DateTimeFormat(language, {
  month: 'numeric',
  day: 'numeric',
})
const fullDayFormatter = new Intl.DateTimeFormat(language, {
  month: 'short',
  day: 'numeric',
  weekday: 'short',
})
const timeFormatter = new Intl.DateTimeFormat(language, {
  hour: '2-digit',
  minute: '2-digit',
  second: '2-digit',
})

export function fmt(template: string, vars: Record<string, string | number>): string {
  return template.replace(/\{\{(\w+)\}\}/g, (_, key: string) =>
    Object.hasOwn(vars, key) ? String(vars[key]) : '',
  )
}

export function isSafeAvatarUrl(url: string | null | undefined): url is string {
  return typeof url === 'string' && url.length <= 200_000 && SAFE_AVATAR_RE.test(url)
}

export function activityOf(user: Member): number | null {
  return user.lastActive ?? user.lastLogin ?? null
}

export function displayNameOf(user: Member): string {
  const name = user.name?.trim()
  if (name) return name
  const username = user.username?.trim()
  if (username) return username
  return user.email
}

export function initialsOf(user: Member): string {
  const source = user.name?.trim() || user.username?.trim() || user.email
  return source.slice(0, 1).toUpperCase()
}

export function effectiveLimitOf(user: Member, defaultLimit: number): number {
  return user.deviceLimit ?? defaultLimit
}

export function isUserAtLimit(user: Member, defaultLimit: number): boolean {
  return !user.disabled && user.devices >= effectiveLimitOf(user, defaultLimit)
}

export function isUserActiveWithin(user: Member, now: number, days: number): boolean {
  const at = activityOf(user)
  return at !== null && now - at <= days * DAY_MS
}

export function deviceStateOf(device: Device): 'connected' | 'offline' | 'revoked' {
  return device.revoked ? 'revoked' : device.online ? 'connected' : 'offline'
}

export function isDeviceWaiting(device: Device): boolean {
  return !device.revoked && Boolean(device.waiting)
}

export function isDeviceStale(device: Device, now: number): boolean {
  return (
    !device.revoked && !device.online && (!device.seen || now - device.seen >= STALE_DAYS * DAY_MS)
  )
}

export function formatDate(time: number | null | undefined): string {
  return time ? dateTimeFormatter.format(time) : c.unknown
}

export function formatTimeOnly(time: number): string {
  return timeFormatter.format(time)
}

export function formatRelative(time: number | null | undefined, now: number): string {
  if (!time) return c.unknown
  const diff = Math.max(0, now - time)
  const mins = Math.floor(diff / 60_000)
  if (mins < 1) return c.justNow
  if (mins < 60) return fmt(c.minsAgo, { count: mins })
  const hours = Math.floor(mins / 60)
  if (hours < 24) return fmt(c.hoursAgo, { count: hours })
  const days = Math.floor(hours / 24)
  if (days < 30) return fmt(c.daysAgo, { count: days })
  return shortDayFormatter.format(time)
}

export function copyLabel(key: string): string {
  const label = Object.hasOwn(c, key) ? c[key as keyof typeof c] : undefined
  return typeof label === 'string' ? label : key
}

export function registrationLabel(mode: string): string {
  if (mode === 'open') return c.open
  if (mode === 'invite') return c.inviteOnly
  if (mode === 'closed') return c.closed
  return mode
}

export function waitingLabelOf(waiting: string): string {
  switch (waiting) {
    case 'connection':
      return c.waitConnection
    case 'terminal':
      return c.waitTerminal
    case 'background':
      return c.waitBackground
    case 'approval':
      return c.waitApproval
    case 'tool':
      return c.waitTool
    case 'queue':
      return c.waitQueue
    case 'session':
      return c.waitSession
    case 'saving':
      return c.waitSaving
    default:
      return waiting
  }
}

export function clientLabelOf(client: string): string {
  switch (client) {
    case 'web':
      return c.clientWeb
    case 'mac':
      return c.clientMac
    case 'windows':
      return c.clientWindows
    case 'linux':
      return c.clientLinux
    case 'ios':
      return 'iOS'
    case 'android':
      return c.clientAndroid
    default:
      return client
  }
}

export function clientIconOf(client: string): IconSvgElement {
  switch (client) {
    case 'web':
      return Globe02Icon
    case 'ios':
    case 'android':
      return SmartPhone01Icon
    case 'mac':
    case 'windows':
    case 'linux':
      return LaptopIcon
    default:
      return PackageIcon
  }
}

export function buildEntityMaps(data: Overview): EntityMaps {
  const users = new Map<string, Member>()
  for (const user of data.users) users.set(user.id, user)
  const devices = new Map<string, Device>()
  const ownerDevices = new Map<string, Device[]>()
  for (const device of data.devices) {
    devices.set(device.id, device)
    const list = ownerDevices.get(device.owner) ?? []
    list.push(device)
    ownerDevices.set(device.owner, list)
  }
  const listings = new Map<string, AdminListing>()
  for (const listing of data.listings) listings.set(listing.id, listing)
  return { users, devices, listings, ownerDevices }
}

export function resolveEntityLabel(id: string, maps: EntityMaps): string {
  const user = maps.users.get(id)
  if (user) return displayNameOf(user)
  const device = maps.devices.get(id)
  if (device) return device.name
  const listing = maps.listings.get(id)
  if (listing) return listing.name
  return copyLabel(id)
}

export function getMaxActiveRevision(devices: readonly Device[]): number | null {
  let max: number | null = null
  for (const device of devices) {
    if (!device.revoked && device.revision !== null) {
      if (max === null || device.revision > max) max = device.revision
    }
  }
  return max
}

function localDayStart(timestamp: number): number {
  const d = new Date(timestamp)
  d.setHours(0, 0, 0, 0)
  return d.getTime()
}

export function buildRegistrationTrend(
  users: readonly Member[],
  now: number,
  windowDays: TrendWindow,
): RegistrationTrend {
  const today = new Date(now)
  today.setHours(0, 0, 0, 0)
  const buckets = new Map<number, TrendDay>()
  const days: TrendDay[] = []

  for (let offset = windowDays - 1; offset >= 0; offset -= 1) {
    const d = new Date(today)
    d.setDate(today.getDate() - offset)
    const start = d.getTime()
    const entry: TrendDay = {
      start,
      shortLabel: shortDayFormatter.format(d),
      fullLabel: fullDayFormatter.format(d),
      count: 0,
    }
    days.push(entry)
    buckets.set(start, entry)
  }

  let total = 0
  let missingCreated = 0
  for (const user of users) {
    if (user.created === null) {
      missingCreated += 1
      continue
    }
    const bucket = buckets.get(localDayStart(user.created))
    if (bucket) {
      bucket.count += 1
      total += 1
    }
  }

  let max = 0
  let peak: TrendDay | null = null
  for (const day of days) {
    if (day.count > max) {
      max = day.count
      peak = day
    }
  }

  return { days, total, max, peak, missingCreated }
}

export function buildActivityBuckets(users: readonly Member[], now: number): ActivityBuckets {
  let within24h = 0
  let days2to7 = 0
  let days8to30 = 0
  let unknown = 0
  let dormant = 0
  let enabledTotal = 0

  for (const user of users) {
    if (user.disabled) continue
    enabledTotal += 1
    const at = activityOf(user)
    if (at === null) {
      unknown += 1
      continue
    }
    const age = Math.max(0, now - at)
    if (age <= DAY_MS) within24h += 1
    else if (age <= 7 * DAY_MS) days2to7 += 1
    else if (age <= 30 * DAY_MS) days8to30 += 1
    else dormant += 1
  }

  return {
    within24h,
    days2to7,
    days8to30,
    unknown,
    dormant,
    active24h: within24h,
    active7d: within24h + days2to7,
    active30d: within24h + days2to7 + days8to30,
    enabledTotal,
  }
}

export function buildAttentionQueue(
  data: Overview,
  now: number,
  showReview: boolean,
): AttentionItem[] {
  const waitingCount = data.devices.filter(isDeviceWaiting).length
  const atLimitCount = data.users.filter((u) => isUserAtLimit(u, data.policy.limit)).length
  const pendingCount = showReview ? data.listings.filter((l) => l.state === 'pending').length : 0
  const disabledCount = data.users.filter((u) => u.disabled !== 0).length
  const staleCount = data.devices.filter((d) => isDeviceStale(d, now)).length
  const revokedCount = data.devices.filter((d) => d.revoked !== 0).length
  const unverifiedCount = data.users.filter((u) => !u.disabled && !u.verified).length

  const candidates: AttentionItem[] = [
    {
      id: 'waiting',
      label: c.queueWaiting,
      hint: c.queueWaitingHint,
      count: waitingCount,
      tone: 'warning',
      target: { page: 'devices', filter: 'waiting' },
    },
    {
      id: 'atLimit',
      label: c.queueAtLimit,
      hint: c.queueAtLimitHint,
      count: atLimitCount,
      tone: 'warning',
      target: { page: 'users', filter: 'atLimit' },
    },
    {
      id: 'pending',
      label: c.queuePending,
      hint: c.queuePendingHint,
      count: pendingCount,
      tone: 'info',
      target: { page: 'review', filter: 'pending' },
    },
    {
      id: 'disabled',
      label: c.queueDisabled,
      hint: c.queueDisabledHint,
      count: disabledCount,
      tone: 'danger',
      target: { page: 'users', filter: 'disabled' },
    },
    {
      id: 'stale',
      label: c.queueStale,
      hint: c.queueStaleHint,
      count: staleCount,
      tone: 'neutral',
      target: { page: 'devices', filter: 'stale' },
    },
    {
      id: 'revoked',
      label: c.queueRevoked,
      hint: c.queueRevokedHint,
      count: revokedCount,
      tone: 'neutral',
      target: { page: 'devices', filter: 'revoked' },
    },
    {
      id: 'unverified',
      label: c.queueUnverified,
      hint: c.queueUnverifiedHint,
      count: unverifiedCount,
      tone: 'neutral',
      target: { page: 'users', filter: 'unverifiedFilter' },
    },
  ]

  return candidates.filter((item) => item.count > 0)
}

export function buildPlatformSummary(versions: readonly ClientVersion[]): PlatformSummary[] {
  const counts = new Map<string, number>()
  let total = 0
  for (const row of versions) {
    counts.set(row.client, (counts.get(row.client) ?? 0) + row.count)
    total += row.count
  }
  return [...counts.entries()]
    .sort((a, b) => b[1] - a[1] || a[0].localeCompare(b[0]))
    .map(([client, count]) => ({
      client,
      label: clientLabelOf(client),
      count,
      share: total > 0 ? Math.round((count / total) * 100) : 0,
    }))
}

export function matchesUserFilter(
  user: Member,
  filter: UserFilter,
  defaultLimit: number,
  now: number,
): boolean {
  switch (filter) {
    case 'all':
      return true
    case 'active7d':
      return !user.disabled && isUserActiveWithin(user, now, 7)
    case 'admins':
      return !user.disabled && user.role === 'admin'
    case 'unverifiedFilter':
      return !user.disabled && !user.verified
    case 'atLimit':
      return isUserAtLimit(user, defaultLimit)
    case 'disabled':
      return user.disabled !== 0
  }
}

export function matchesDeviceFilter(device: Device, filter: DeviceFilter, now: number): boolean {
  switch (filter) {
    case 'all':
      return true
    case 'connected':
      return !device.revoked && device.online
    case 'offline':
      return !device.revoked && !device.online
    case 'waiting':
      return isDeviceWaiting(device)
    case 'stale':
      return isDeviceStale(device, now)
    case 'revoked':
      return device.revoked !== 0
  }
}

export function auditCategoryOf(action: string): Exclude<AuditFilter, 'auditAll'> {
  if (
    ['disable', 'enable', 'role', 'revoke', 'unbind', 'reset', 'link', 'unlink'].includes(action)
  ) {
    return 'auditSecurity'
  }
  if (['login', 'register', 'enroll', 'oauth_login'].includes(action)) {
    return 'auditAccess'
  }
  return 'auditAdmin'
}

export function actionToneOf(
  action: string,
): 'danger' | 'warning' | 'success' | 'info' | 'neutral' {
  if (['disable', 'revoke', 'unbind'].includes(action)) return 'danger'
  if (['role', 'policy', 'reset'].includes(action)) return 'warning'
  if (['register', 'enable', 'enroll'].includes(action)) return 'success'
  if (['review', 'invite', 'limit', 'bootstrap'].includes(action)) return 'info'
  return 'neutral'
}

export function filterAndSortUsers(
  users: readonly Member[],
  filter: UserFilter,
  sort: UserSort,
  query: string,
  defaultLimit: number,
  now: number,
  ownerDevices: Map<string, Device[]>,
): Member[] {
  const q = query.trim().toLowerCase()
  const filtered = users.filter((u) => {
    if (!matchesUserFilter(u, filter, defaultLimit, now)) return false
    if (!q) return true
    const deviceNames = (ownerDevices.get(u.id) ?? []).map((d) => d.name)
    const haystack = [
      u.email,
      u.username ?? '',
      u.name ?? '',
      ...(u.providers ?? []),
      ...deviceNames,
    ]
      .join(' ')
      .toLowerCase()
    return haystack.includes(q)
  })

  return [...filtered].sort((a, b) => {
    switch (sort) {
      case 'active':
        return (
          (activityOf(b) ?? -1) - (activityOf(a) ?? -1) ||
          displayNameOf(a).localeCompare(displayNameOf(b))
        )
      case 'joined':
        return (
          (b.created ?? -1) - (a.created ?? -1) || displayNameOf(a).localeCompare(displayNameOf(b))
        )
      case 'devices':
        return b.devices - a.devices || (activityOf(b) ?? -1) - (activityOf(a) ?? -1)
      case 'name':
        return displayNameOf(a).localeCompare(displayNameOf(b))
    }
  })
}

export function filterAndSortDevices(
  devices: readonly Device[],
  filter: DeviceFilter,
  sort: DeviceSort,
  query: string,
  now: number,
  maps: EntityMaps,
): Device[] {
  const q = query.trim().toLowerCase()
  const filtered = devices.filter((m) => {
    if (!matchesDeviceFilter(m, filter, now)) return false
    if (!q) return true
    const owner = maps.users.get(m.owner)
    const haystack = [
      m.name,
      m.id,
      owner?.email ?? '',
      owner?.username ?? '',
      owner?.name ?? '',
      m.waiting ? waitingLabelOf(m.waiting) : '',
    ]
      .join(' ')
      .toLowerCase()
    return haystack.includes(q)
  })

  const attentionRank = (d: Device) => {
    if (isDeviceWaiting(d)) return 0
    if (isDeviceStale(d, now)) return 1
    if (d.revoked) return 2
    if (!d.online) return 3
    return 4
  }

  const statusRank = (d: Device) => {
    if (!d.revoked && d.online) return 0
    if (!d.revoked) return 1
    return 2
  }

  return [...filtered].sort((a, b) => {
    switch (sort) {
      case 'attention':
        return attentionRank(a) - attentionRank(b) || (b.seen ?? -1) - (a.seen ?? -1)
      case 'status':
        return statusRank(a) - statusRank(b) || (b.seen ?? -1) - (a.seen ?? -1)
      case 'seen':
        return (b.seen ?? -1) - (a.seen ?? -1) || a.name.localeCompare(b.name)
      case 'revision':
        return (a.revision ?? Number.MAX_SAFE_INTEGER) - (b.revision ?? Number.MAX_SAFE_INTEGER)
      case 'name':
        return a.name.localeCompare(b.name)
    }
  })
}

export function filterAuditEvents(
  events: readonly AuditEvent[],
  filter: AuditFilter,
  query: string,
  maps: EntityMaps,
): AuditEvent[] {
  const q = query.trim().toLowerCase()
  return events.filter((e) => {
    if (filter !== 'auditAll' && auditCategoryOf(e.action) !== filter) return false
    if (!q) return true
    const actor = maps.users.get(e.actor)
    const targetText = e.target ? resolveEntityLabel(e.target, maps) : ''
    const detailText = e.detail ? resolveEntityLabel(e.detail, maps) : ''
    const haystack = [
      copyLabel(e.action),
      e.action,
      actor?.email ?? '',
      actor?.name ?? '',
      actor?.username ?? '',
      e.actor,
      targetText,
      e.target ?? '',
      detailText,
      e.detail ?? '',
    ]
      .join(' ')
      .toLowerCase()
    return haystack.includes(q)
  })
}

export function compareVersionsDesc(a: ClientVersion, b: ClientVersion): number {
  if (b.count !== a.count) return b.count - a.count
  const pa = a.version.split('.').map(Number)
  const pb = b.version.split('.').map(Number)
  for (let i = 0; i < Math.max(pa.length, pb.length); i += 1) {
    const diff = (pb[i] ?? 0) - (pa[i] ?? 0)
    if (diff !== 0) return diff
  }
  return a.client.localeCompare(b.client)
}
