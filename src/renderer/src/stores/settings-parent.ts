import { isWorkspaceDesktop } from '@renderer/lib/platform'
import type { SettingsPart } from '@shared/settings-catalog'

// Subpages retain their own ids for host subscriptions, search and saved links.
const parents: Partial<Record<SettingsPart, SettingsPart>> = {
  terminal: 'devtools',
  archived: 'storage',
  'project-config': 'permissions',
  'computer-use': 'permissions',
  'system-permissions': 'permissions',
  devices: isWorkspaceDesktop ? 'hosts' : 'permissions',
  ...(isWorkspaceDesktop ? { remote: 'hosts' as const } : {}),
}

export function settingsParent(section: SettingsPart) {
  return parents[section]
}
