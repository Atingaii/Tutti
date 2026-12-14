import { createRoot } from 'react-dom/client'
import type { WorkspaceSnapshot } from './api'
import { Admin } from './admin'
import { Portal } from './market'
import { copy } from './management'

export function showAdmin(root: HTMLElement, snapshot: WorkspaceSnapshot) {
  document.title = copy.admin + ' · Tutti'
  createRoot(root).render(<Admin snapshot={snapshot} />)
}

export function showMarket(root: HTMLElement, snapshot: WorkspaceSnapshot) {
  document.title = copy.market
  createRoot(root).render(<Portal snapshot={snapshot} />)
}
