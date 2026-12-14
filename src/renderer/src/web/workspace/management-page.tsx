import { createRoot } from 'react-dom/client'
import { readWorkspace, type WorkspaceSnapshot } from './api'
import { WORKSPACE_CHANNEL } from './access'
import { Admin } from './admin'
import { Portal } from './market'
import { copy } from './management'
import '@renderer/features/marketplace/redesign.css'
import './console.css'

function mount(root: HTMLElement, snapshot: WorkspaceSnapshot, admin: boolean) {
  if (!snapshot.admin) {
    location.replace('/?manage')
    return
  }
  document.title = (admin ? copy.admin : copy.marketTitle) + ' · Tutti'
  const channel =
    typeof BroadcastChannel === 'undefined' ? null : new BroadcastChannel(WORKSPACE_CHANNEL)
  let checking = false
  async function check() {
    if (checking || document.hidden || !navigator.onLine) return
    checking = true
    try {
      const next = await readWorkspace()
      if (!next?.admin || next.sessionId !== snapshot.sessionId) location.replace('/?manage')
    } catch {
      // Transient network errors are retried on focus. Each write checks the current session and role.
    } finally {
      checking = false
    }
  }
  const timer = setInterval(check, 30000)
  channel?.addEventListener('message', check)
  document.addEventListener('visibilitychange', check)
  window.addEventListener(
    'pagehide',
    () => {
      clearInterval(timer)
      channel?.close()
      document.removeEventListener('visibilitychange', check)
    },
    { once: true },
  )
  createRoot(root).render(admin ? <Admin snapshot={snapshot} /> : <Portal snapshot={snapshot} />)
}

export function showAdmin(root: HTMLElement, snapshot: WorkspaceSnapshot) {
  mount(root, snapshot, true)
}
export function showMarket(root: HTMLElement, snapshot: WorkspaceSnapshot) {
  mount(root, snapshot, false)
}
