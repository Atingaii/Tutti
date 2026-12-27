import { create } from 'zustand'
import type { ComputerUpdate } from '@renderer/web/workspace/api'

interface UpdateNotice {
  id: string
  name: string
  info: ComputerUpdate
  online: boolean
  request(): Promise<void>
  dismiss(): void
}

interface ComputerList {
  currentId: string | null
  updates: Record<string, ComputerUpdate | undefined>
  impact(id: string): Promise<import('@renderer/web/workspace/session').UpdateImpact>
  update(id: string, confirmed?: number): Promise<void>
  current: string
  others: { id: string; name: string; status: 'online' | 'offline' | 'unknown'; href: string }[]
  add(): void
}

// The account belongs to the browser session. A connected computer may have its own
// Marketplace sign-in, which must never become the identity shown by the workspace.
export const useWorkspaceStore = create(() => ({
  email: '',
  displayName: '',
  avatarUrl: undefined as string | undefined,
  desktopLocal: false,
  desktopSignOut: null as (() => Promise<void>) | null,
  updateNotice: null as UpdateNotice | null,
  historyScope: null as { browser: string; primary: string } | null,
  managementTarget: null as HTMLDivElement | null,
  settingsOpen: false,
  computersOpen: false,
  computers: null as ComputerList | null,
}))

export function openWorkspaceSettings(): void {
  useWorkspaceStore.setState({ settingsOpen: true })
}
