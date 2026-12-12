import type { BrowserState } from '@shared/browser'
import type { BrowserAction, BrowserUpdate } from '@shared/browser-workspace'
import type { TuttiApi } from '@shared/ipc'
import { host, errorMessage } from '@renderer/lib/host'
import { i18n } from '@renderer/lib/i18n'
import { create } from 'zustand'

const stateListeners = new Set<(state: BrowserState) => void>()
const openListeners = new Set<(event: { sessionId: string }) => void>()
const versions = new Map<string, number>()
const addresses = new Map<string, string>()
export const useBrowserProblems = create<Record<string, string | undefined>>(() => ({}))
export function browserProblem(id: string, err: unknown) {
  const text = errorMessage(err)
  const message = /unknown.method|not supported|not available|does not offer/i.test(text)
    ? i18n.t('browser:workspace.update')
    : /Chromium not found/i.test(text)
      ? i18n.t('browser:workspace.install')
      : text
  useBrowserProblems.setState({ [id]: message })
}
function receive(id: string, result: BrowserUpdate) {
  if (result.state.sessionId !== id) return
  if ((versions.get(id) ?? 0) >= result.version) return
  versions.set(id, result.version)
  if (result.state.url) addresses.set(id, result.state.url)
  else addresses.delete(id)
  for (const listener of stateListeners) listener(result.state)
}
export async function browserCommand(sessionId: string, action: BrowserAction) {
  const result = await host('browser.workspace', { sessionId, action })
  if (action.kind !== 'watch') receive(sessionId, result)
  return result
}
export function displayBrowserUpdate(sessionId: string, result: BrowserUpdate) {
  receive(sessionId, result)
}
async function apply(id: string, action: BrowserAction) {
  try {
    useBrowserProblems.setState({ [id]: undefined })
    return await browserCommand(id, action)
  } catch (e) {
    browserProblem(id, e)
    return null
  }
}
export function workspaceTabsChanged(id: string, opened: boolean) {
  void apply(id, { kind: 'show' }).then((result) => {
    if (opened && result?.state.tabs.some((t) => t.by === 'agent'))
      for (const listener of openListeners) listener({ sessionId: id })
  })
}
export const workspaceBrowser = {
  allowedSites: () => host('browser.workspaceSites', {}),
  removeAllowedSite: async (projectPath, origin) => {
    await host('browser.workspaceSites', { remove: { projectPath, origin } })
  },
  show: async (id) => {
    await apply(id, { kind: 'show' })
  },
  hide: async () => {},
  close: async (id) => {
    await apply(id, { kind: 'close' })
    addresses.delete(id)
    versions.delete(id)
  },
  newTab: async (id) => (await apply(id, { kind: 'new' }))?.state.selected ?? null,
  selectTab: async (id, tab) => {
    await apply(id, { kind: 'select', tab })
  },
  closeTab: async (id, tab) => {
    await apply(id, { kind: 'remove', tab })
  },
  revokeTab: async (id, tab) => {
    await apply(id, { kind: 'revoke', tab })
  },
  navigate: async (id, url) => {
    await apply(id, { kind: 'navigate', url })
  },
  openLink: async (id, url) => {
    await apply(id, { kind: 'navigate', url })
    return 'builtin' as const
  },
  back: async (id) => {
    await apply(id, { kind: 'back' })
  },
  forward: async (id) => {
    await apply(id, { kind: 'forward' })
  },
  reload: async (id) => {
    await apply(id, { kind: 'reload' })
  },
  stop: async (id) => {
    await apply(id, { kind: 'stop' })
  },
  openExternal: async (id) => {
    const url = addresses.get(id)
    if (url && /^https?:\/\//i.test(url)) window.open(url, '_blank', 'noopener,noreferrer')
  },
  setPageSize: async (id, mode) => {
    await apply(id, { kind: 'size', mode })
  },
  capture: async (id) => {
    const image = (await apply(id, { kind: 'capture' }))?.capture
    return image ? Uint8Array.from(atob(image), (s) => s.charCodeAt(0)) : null
  },
  releaseTakeover: async (id) => {
    await apply(id, { kind: 'release' })
  },
  takeOver: async (id) => {
    await apply(id, { kind: 'take' })
  },
  handBack: async (id) => {
    await apply(id, { kind: 'hand' })
  },
  answerAsk: async (id, outcome) => {
    await apply(id, { kind: 'answer', outcome })
  },
  answerOrigin: async (id, requestId, decision) => {
    await apply(id, { kind: 'origin', id: requestId, decision })
  },
  onState: (listener) => {
    stateListeners.add(listener)
    return () => {
      stateListeners.delete(listener)
    }
  },
  onOpened: (listener) => {
    openListeners.add(listener)
    return () => {
      openListeners.delete(listener)
    }
  },
} satisfies Partial<TuttiApi['browser']>
