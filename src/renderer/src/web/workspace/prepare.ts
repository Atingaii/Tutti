// Install the bridge before the renderer reads its locale and settings at module scope.
import { webBase } from '../base'
import { loadPlatformPrimitives } from '@shared/remote/primitives'
import type { WorkspaceSnapshot } from './api'
import { WorkspaceSession } from './session'

export { webBase }

export async function prepareWorkspace(snapshot: WorkspaceSnapshot, localeReady: Promise<void>) {
  const session = new WorkspaceSession(snapshot, webBase.client)
  // Presence only needs HTTP requests, so overlap it with loading crypto primitives.
  const online = session.onlineMachines(snapshot.machines)
  await loadPlatformPrimitives()
  const device = session.deviceKey()
  // Either request may fail before React mounts. Keep the original promises so the workbench
  // still handles expired sessions, key conflicts and retries through its usual paths.
  void Promise.allSettled([online, device, localeReady]).then(([presence, key, language]) => {
    if (language.status !== 'fulfilled') return
    if (presence.status !== 'fulfilled' || key.status !== 'fulfilled') return
    const params = new URLSearchParams(location.search)
    if (params.has('manage') || params.has('notice')) return
    const target = params.get('computer')
    if (target !== null ? !presence.value.has(target) : !presence.value.size) return
    // Only warm modules. The workbench still validates the target before opening the link.
    void Promise.allSettled([import('../launch'), import('../virtual-frames')])
  })
  return { session, online, device }
}

export type WorkspacePreparation = Awaited<ReturnType<typeof prepareWorkspace>>
