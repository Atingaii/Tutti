// The network checks can start before the settings and renderer modules arrive.
import { client } from '../client'
import { loadPlatformPrimitives } from '@shared/remote/primitives'
import type { WorkspaceSnapshot } from './api'
import { WorkspaceSession } from './session'

export async function prepareWorkspace(
  snapshot: WorkspaceSnapshot,
  localeReady: Promise<void>,
  preload: () => void,
) {
  const session = new WorkspaceSession(snapshot, client)
  // Presence only needs HTTP requests, so overlap it with loading crypto primitives.
  const { confirmed, online } = session.presence(snapshot.machines, { initial: true })
  // Avoid downloading the full workspace for account management or an offline computer.
  const params = new URLSearchParams(location.search)
  const target = params.get('computer')
  const canLaunch = (hosts: ReadonlySet<string>) =>
    !params.has('manage') &&
    !params.has('notice') &&
    (target === null ? hosts.size > 0 : hosts.has(target))
  // A preferred computer may already be confirmed by a regional relay. Keep the
  // full roster request running, but don't delay its modules behind other hosts.
  const available = canLaunch(confirmed) ? Promise.resolve(confirmed) : online
  // The full request can reject before the workbench takes it.
  if (available !== online) void online.catch(() => {})
  void available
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
  void Promise.allSettled([available, device, localeReady]).then(([presence, key, language]) => {
    if (language.status !== 'fulfilled') return
    if (presence.status !== 'fulfilled' || key.status !== 'fulfilled') return
    if (!canLaunch(presence.value)) return
    // Only warm modules. The workbench still validates the target before opening the link.
    void Promise.allSettled([import('../launch'), import('../virtual-frames')])
  })
  return { session, online, device, confirmed }
}

export type WorkspacePreparation = Awaited<ReturnType<typeof prepareWorkspace>>
