import { isClientId } from './protocol'

export interface AccountSidebar {
  projectSort?: 'manual' | 'activity'
  machines?: string[]
}

export function isAccountSidebar(value: unknown): value is AccountSidebar {
  if (!value || typeof value !== 'object' || Array.isArray(value)) return false
  const keys = Object.entries(value)
  return (
    keys.length > 0 &&
    keys.every(([k, v]) =>
      k === 'projectSort'
        ? v === 'manual' || v === 'activity'
        : k === 'machines' &&
          Array.isArray(v) &&
          v.length <= 100 &&
          new Set(v).size === v.length &&
          v.every(isClientId),
    )
  )
}

export interface WorkspaceBinding {
  origin: string
  accountId: string
  familyId: string
  relayId: string
}

export const TUTTI_ORIGIN = 'https://tutti.sparkon.cn'
export const WORKSPACE_RELAY_PATH = '/workspace/relay'

export function workspaceRelayAddress(origin: string, target: string): string {
  const url = new URL(target)
  if (url.origin.replace(/^ws/, 'http') !== origin) {
    throw new Error('The workspace relay must use the account origin')
  }
  url.pathname = WORKSPACE_RELAY_PATH + url.pathname
  return url.href
}

// Only portable controls belong here. In particular this is not a SettingsPatch.
export interface AccountPreferences {
  fontSize?: 12 | 13 | 14
  fontFamily?: string | null
  ctrlCopyPaste?: boolean
  sidebar?: 'today' | 'cost' | 'limit' | 'off'
  tokenUnit?: 'locale' | 'kmb'
  limits?: 'used' | 'left'
  indicators?: ('context' | 'quota' | 'reset')[]
  documentProjectFiles?: boolean
  memoryEnabled?: boolean
  syncMemory?: boolean
}

export function isAccountPreferences(value: unknown): value is AccountPreferences {
  if (!value || typeof value !== 'object' || Array.isArray(value)) return false
  const entries = Object.entries(value)
  return (
    entries.length > 0 &&
    entries.every(([key, v]) => {
      switch (key) {
        case 'fontSize':
          return [12, 13, 14].includes(v)
        case 'fontFamily':
          return (
            v === null ||
            (typeof v === 'string' &&
              v.length <= 128 &&
              !Array.from(v).some((c) => c.charCodeAt(0) < 32 || c.charCodeAt(0) === 127))
          )
        case 'ctrlCopyPaste':
        case 'documentProjectFiles':
        case 'memoryEnabled':
        case 'syncMemory':
          return typeof v === 'boolean'
        case 'sidebar':
          return ['today', 'cost', 'limit', 'off'].includes(v)
        case 'tokenUnit':
          return v === 'locale' || v === 'kmb'
        case 'limits':
          return v === 'used' || v === 'left'
        case 'indicators':
          return (
            Array.isArray(v) &&
            v.length <= 3 &&
            new Set(v).size === v.length &&
            v.every((i) => ['context', 'quota', 'reset'].includes(i))
          )
        default:
          return false
      }
    })
  )
}

// Only operator-owned, single-label TLS endpoints can participate. Never relax the primary
// origin check above: the main account credential must not travel over a regional socket.
export const WORKSPACE_EDGE = /^https:\/\/[a-z0-9](?:[a-z0-9-]{0,45}[a-z0-9])?\.relay\.sparkon\.cn$/
export interface WorkspaceRoute {
  id: string
  url: string
  name: string
  priority: number
  online: boolean
  hosts: Record<string, number>
}
export interface WorkspaceGrant extends WorkspaceRoute {
  token: string
}

export function workspaceLegs(hosts: unknown) {
  const legs: Record<string, number> = {}
  if (hosts && typeof hosts === 'object')
    for (const [host, ms] of Object.entries(hosts)) {
      if (/^[a-z2-7]{26}$/.test(host) && typeof ms === 'number' && ms >= 0 && ms <= 60000)
        legs[host] = ms
    }
  return legs
}

export function workspaceRoutes(value: unknown): WorkspaceRoute[] {
  const routes: WorkspaceRoute[] = []
  if (!Array.isArray(value)) return routes
  for (const row of value.slice(0, 7)) {
    if (!row || typeof row !== 'object') continue
    const { id, url, name, priority, hosts, online } = row
    if (
      typeof id !== 'string' ||
      !/^[a-f0-9-]{36}$/.test(id) ||
      typeof url !== 'string' ||
      !WORKSPACE_EDGE.test(url) ||
      typeof name !== 'string' ||
      name.length > 48 ||
      !Number.isInteger(priority) ||
      priority < 0 ||
      priority > 100 ||
      routes.some((r) => r.id === id || r.url === url)
    )
      continue
    const legs = workspaceLegs(hosts)
    routes.push({ id, url, name, priority, hosts: legs, online: online === true })
  }
  return routes
}

export function workspaceGrants(value: unknown): WorkspaceGrant[] {
  if (!Array.isArray(value)) return []
  return workspaceRoutes(value).flatMap((route) => {
    const token = value
      .slice(0, 7)
      .find((row) => row?.url === route.url && row?.id === route.id)?.token
    return typeof token === 'string' && token.length <= 2048 && /^kr1\.[\w-]+\.[\w-]+$/.test(token)
      ? [{ ...route, token }]
      : []
  })
}
