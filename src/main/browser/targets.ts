import {
  BROWSER_NO_WINDOW,
  type BrowserCurrentTarget,
  type SessionBrowserEngine,
  type ExternalBrowserTargetInfo,
} from '@shared/browser'
export function builtinBrowserTarget(online: boolean): BrowserCurrentTarget {
  return {
    id: 'builtin',
    engine: 'builtin',
    name: 'Tutti built-in browser',
    profileName: null,
    browserId: null,
    browserName: null,
    mode: 'builtin',
    online,
  }
}

export function formatBrowserTargetsText(data: {
  engine: SessionBrowserEngine
  defaultEngine: SessionBrowserEngine
  isolated: boolean
  currentTarget: BrowserCurrentTarget
  targets: readonly ExternalBrowserTargetInfo[]
}): string {
  const lines: string[] = [
    `Active engine: ${data.engine} (global default: ${data.defaultEngine})`,
    `Current target: ${data.currentTarget.name}` +
      (data.currentTarget.id ? ` [id: ${data.currentTarget.id}]` : '') +
      ` (${data.currentTarget.online ? 'online' : 'offline'})`,
  ]
  if (data.isolated) {
    lines.push(
      'Session policy: isolated Bot work session — locked to Tutti built-in browser; external desktop browser targets are unavailable.',
    )
    return lines.join('\n')
  }
  if (data.targets.length === 0) {
    lines.push('Connected external browser targets: none.')
    return lines.join('\n')
  }
  lines.push(`Connected external browser targets (${data.targets.length}):`)
  for (const t of data.targets) {
    const flags = [
      t.current ? 'current' : null,
      t.isDefault ? 'default external' : null,
      t.mode === 'extension' ? 'extension · Native Messaging' : 'autoconnect · Chrome direct',
      t.extensionVersion ? `ext v${t.extensionVersion}` : null,
      t.online ? 'online' : 'offline',
      `${t.activeTabs} active ${t.activeTabs === 1 ? 'tab' : 'tabs'}`,
    ].filter((part): part is string => part !== null)
    lines.push(`- ${t.name} [id: ${t.id}] (${flags.join(', ')})`)
  }
  return lines.join('\n')
}

/** Thrown when an operation requires a live desktop window to host browser views, but none exists. */
export class NoBrowserWindowError extends Error {
  constructor(message = BROWSER_NO_WINDOW) {
    super(message)
    this.name = 'NoBrowserWindowError'
  }
}
