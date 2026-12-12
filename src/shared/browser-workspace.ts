import {
  isOriginDecision,
  PANE_PAGE_SIZE_MODES,
  type BrowserOriginDecision,
  type BrowserState,
  type PanePageSizeMode,
} from './browser'
import type { ControlOutcome } from './control'

export type BrowserAction =
  | {
      kind:
        | 'show'
        | 'close'
        | 'new'
        | 'back'
        | 'forward'
        | 'reload'
        | 'stop'
        | 'take'
        | 'release'
        | 'hand'
        | 'capture'
    }
  | { kind: 'watch'; tab: string; after: number; version: number }
  | { kind: 'select' | 'remove' | 'revoke'; tab: string }
  | { kind: 'navigate'; url: string }
  | { kind: 'size'; mode: PanePageSizeMode }
  | { kind: 'resize'; tab: string; width: number; height: number }
  | { kind: 'origin'; id: number; decision: BrowserOriginDecision }
  | { kind: 'answer'; outcome: ControlOutcome }
  | { kind: 'text'; tab: string; text: string }
  | { kind: 'key'; tab: string; key: string; modifiers: number }
  | {
      kind: 'move' | 'down' | 'up'
      tab: string
      x: number
      y: number
      clicks: number
      buttons: number
    }
  | { kind: 'wheel'; tab: string; x: number; y: number; dx: number; dy: number }

export interface BrowserUpdate {
  state: BrowserState
  version: number
  frame?: { tab: string; seq: number; jpeg: string }
  capture?: string
}

export function workspacePageUrl(value: unknown): value is string {
  if (typeof value !== 'string' || value.length > 16384) return false
  try {
    const url = new URL(value)
    const name = url.hostname.replace(/\.$/, '')
    return (
      ['http:', 'https:'].includes(url.protocol) &&
      !url.username &&
      !url.password &&
      !/^(169\.254\.|0\.|metadata\.google\.internal$|\[(?:fe[89ab]|fd00:ec2:|::ffff:a9fe:))/.test(
        name,
      )
    )
  } catch {
    return false
  }
}
function integer(n: unknown, max = Number.MAX_SAFE_INTEGER): n is number {
  return typeof n === 'number' && Number.isSafeInteger(n) && n >= 0 && n <= max
}
export function validBrowserAction(raw: unknown): raw is BrowserAction {
  if (!raw || typeof raw !== 'object' || Array.isArray(raw)) return false
  const a = raw as Record<string, unknown>
  const tab = typeof a.tab === 'string' && a.tab.length > 0 && a.tab.length <= 64
  const point = (x: unknown) => typeof x === 'number' && x >= 0 && x <= 1
  const delta = (x: unknown) => typeof x === 'number' && Math.abs(x) <= 10000
  switch (a.kind) {
    case 'show':
    case 'close':
    case 'new':
    case 'back':
    case 'forward':
    case 'reload':
    case 'stop':
    case 'take':
    case 'release':
    case 'hand':
    case 'capture':
      return true
    case 'watch':
      return tab && integer(a.after) && integer(a.version)
    case 'select':
    case 'remove':
    case 'revoke':
      return tab
    case 'navigate':
      return workspacePageUrl(a.url)
    case 'size':
      return PANE_PAGE_SIZE_MODES.some((m) => m === a.mode)
    case 'resize':
      return (
        tab &&
        integer(a.width, 1920) &&
        a.width >= 240 &&
        integer(a.height, 1440) &&
        a.height >= 120
      )
    case 'origin':
      return integer(a.id) && isOriginDecision(a.decision)
    case 'answer':
      return a.outcome === 'done' || a.outcome === 'skipped'
    case 'text':
      return tab && typeof a.text === 'string' && a.text.length <= 65536
    case 'key':
      return (
        tab &&
        typeof a.key === 'string' &&
        a.key.length > 0 &&
        a.key.length <= 32 &&
        integer(a.modifiers, 15)
      )
    case 'move':
    case 'down':
    case 'up':
      return tab && point(a.x) && point(a.y) && integer(a.clicks, 3) && integer(a.buttons, 1)
    case 'wheel':
      return tab && point(a.x) && point(a.y) && delta(a.dx) && delta(a.dy)
    default:
      return false
  }
}
