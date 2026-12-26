// Install the bridge before the renderer reads its locale and settings at module scope.
import { webBase } from '../base'
import { loadPlatformPrimitives } from '@shared/remote/primitives'
import type { WorkspaceSnapshot } from './api'
import { WorkspaceSession } from './session'

export { webBase }

export async function prepareWorkspace(
  snapshot: WorkspaceSnapshot,
  localeReady: Promise<void>,
  preload: () => void,
) {
  const session = new WorkspaceSession(snapshot, webBase.client)
  // Presence only needs HTTP requests, so overlap it with loading crypto primitives.
  const online = session.onlineMachines(snapshot.machines, { initial: true })
  // Avoid downloading the full workspace for account management or an offline computer.
  const params = new URLSearchParams(location.search)
  const target = params.get('computer')
  const canLaunch = (hosts: ReadonlySet<string>) =>
    !params.has('manage') &&
    !params.has('notice') &&
    (target === null ? hosts.size > 0 : hosts.has(target))
  void online
    .then((hosts) => {
      if (!canLaunch(hosts)) return
      preload()
      // A regional roster can answer presence without fetching a grant.
      // Keep the subsequent WebSocket dial off the module loading waterfall.
      void session.relayToken().catch(() => {})
    })
    .catch(() => {})
  await loadPlatformPrimitives()
  const device = session.deviceKey()
  // Either request may fail before React mounts. Keep the original promises so the workbench
  // still handles expired sessions, key conflicts and retries through its usual paths.
  void Promise.allSettled([online, device, localeReady]).then(([presence, key, language]) => {
    if (language.status !== 'fulfilled') return
    if (presence.status !== 'fulfilled' || key.status !== 'fulfilled') return
    if (!canLaunch(presence.value)) return
    // Only warm modules. The workbench still validates the target before opening the link.
    void Promise.allSettled([import('../launch'), import('../virtual-frames')])
  })
  return { session, online, device }
}

export type WorkspacePreparation = Awaited<ReturnType<typeof prepareWorkspace>>
