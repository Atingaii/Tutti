import type { SettingsPart } from '@shared/settings-catalog'

// Subpages retain their own ids for host subscriptions, search and saved links.
const parents: Partial<Record<SettingsPart, SettingsPart>> = {
  terminal: 'devtools',
  archived: 'storage',
  'project-config': 'permissions',
  'computer-use': 'permissions',
  'system-permissions': 'permissions',
  devices: 'permissions',
}

export function settingsParent(section: SettingsPart) {
  // The view store can be read outside a window. Only the desktop account
  // bridge nests these two pages under the computer list.
  if (section === 'devices' || section === 'remote') {
    const api = globalThis.window?.tutti
    if (api?.workspaceRequest && api.client !== 'web') return 'hosts'
  }
  return parents[section]
}
