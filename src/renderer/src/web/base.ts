// Install the browser bridge before any renderer module reads it at module scope.
import type { TuttiApi } from '@shared/ipc'
import { matchLocale } from '@shared/locale'
import { devicePlatform, isWorkspacePair } from './browser-env'
import { installStaleChunkReload, stripRefreshQueryParam } from './cache-refresh'
import { browserDevice } from './device-name'
import { WebSettings } from './settings'

export function storage(kind: 'localStorage' | 'sessionStorage'): Storage | null {
  try {
    return window[kind]
  } catch {
    return null
  }
}

stripRefreshQueryParam()
installStaleChunkReload()

const settings = new WebSettings(storage('localStorage'))
const browser = browserDevice(navigator.userAgent)
const client = { kind: 'web', version: __KETTU_VERSION__, platform: browser.platform }
const root = document.getElementById('root')!

window.tutti = window.kettu = {
  platform: devicePlatform(navigator),
  client: 'web',
  ...(__KETTU_HOSTED__ ? { hosted: true } : {}),
  ...(__KETTU_RELAY_BUILD__ || isWorkspacePair ? { relayPage: true } : {}),
  clientVersion: __KETTU_VERSION__,
  systemLocale: matchLocale(navigator.languages),
  settings: {
    get: async () => settings.get(),
    update: async (patch) => settings.update(patch),
    onChanged: (listener) => settings.onChanged(listener),
  },
} as TuttiApi

export const webBase = { settings, browser, client, root }
