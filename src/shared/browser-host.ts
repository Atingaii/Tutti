// Native Messaging host helper constants shared between main process and packaging scripts.

import type { Platform } from './platform'

export const BROWSER_HOST_NAME = 'kettu-browser-host'
export const NATIVE_MESSAGING_HOST_NAME = 'cn.sparkon.tutti.browser'

// Chrome derives the unpacked extension ID from the public key in its manifest.
export const DEV_BROWSER_EXTENSION_ID = 'ndanhjefcflcldnnlbieokoehnlkgmhm'

// Only our connector can open the native host by default.
export const OFFICIAL_BROWSER_EXTENSION_IDS: readonly string[] = [DEV_BROWSER_EXTENSION_ID]

export function browserHostFile(platform: Platform): string {
  return platform === 'win32' ? `${BROWSER_HOST_NAME}.exe` : BROWSER_HOST_NAME
}
