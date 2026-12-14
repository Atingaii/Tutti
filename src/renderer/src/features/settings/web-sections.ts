import { isHosted, isWorkspace } from '@renderer/lib/platform'
import type { SectionDef } from './model'

/**
 * What the web client's Settings leave out, by section and row: only what a browser cannot do.
 * The built-in browser runs in the desktop app, so only how links from agents open is left of
 * it; a page neither holds the app open nor starts at login, has no badge on a Dock or taskbar,
 * and the browser zooms it itself. Of the web clients, only the hosted one signs in to a Tutti
 * account.
 */
const LEFT_OUT: Partial<Record<SectionDef['id'], readonly string[] | 'all'>> = {
  sync: 'all',
  devices: 'all',
  'computer-use': 'all',
  browser: ['proxy', 'open-links-in', 'clear-data', 'allowed-sites'],
  ...(isHosted ? {} : { account: 'all' as const }),
  // The Linux workspace daemon cannot publish or manage artifact shares.
  ...(isWorkspace
    ? { remote: 'all' as const, sharing: 'all' as const, hosts: ['device-name', 'forget'] }
    : {}),
  // Tutti's cloud is switched on the computer itself.
  account: [
    ...(isHosted
      ? []
      : ['account', 'plan', 'devices', 'storage', 'points', 'subscription', 'account-footer']),
    'cloud',
    'other-connections',
  ],
  general: ['confirm-quit', 'background', 'open-at-login'],
  appearance: [
    'app-icon',
    'tray-icon',
    'tray-icon-style',
    'tray-icon-color',
    'zoom',
    'always-on-top',
    'toolbar-pin',
  ],
  notifications: ['badge'],
  permissions: ['allowed-sites'],
  advanced: ['browser-proxy'],
}

/**
 * The list's groups without what the web client leaves out; a section left without rows goes,
 * and so does a group left empty.
 */
export function webClusters(clusters: SectionDef[][], clientOnly = false): SectionDef[][] {
  const hidden = clientOnly
    ? {
        ...LEFT_OUT,
        conversation: [
          'auto-switch-account-on-limit',
          'auto-archive-finished-bot-work',
          'auto-archive-finished-sessions',
        ],
        appearance: [...(LEFT_OUT.appearance ?? []), 'effort-control'],
      }
    : LEFT_OUT
  return clusters
    .map((cluster) =>
      cluster.flatMap((section) => {
        const rows = hidden[section.id]
        if (!rows) return [section]
        if (rows === 'all') return []
        const kept = section.rows.filter((row) => !rows.includes(row.id))
        return kept.length > 0 ? [{ ...section, rows: kept }] : []
      }),
    )
    .filter((cluster) => cluster.length > 0)
}
