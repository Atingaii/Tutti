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
