import { browserDevice } from './device-name'

export const browser = browserDevice(navigator.userAgent)
export const client = { kind: 'web', version: __KETTU_VERSION__, platform: browser.platform }
