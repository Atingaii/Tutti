import { create } from 'zustand'
import type { TuttiRole } from '@shared/agent-host'
import { hostAt } from '@renderer/lib/host'
import { hostListLoader } from './refresh-host-list'

interface TuttiRolesStore {
  /** Each host's roles, by host id, '' for this computer. */
  byHost: Record<string, TuttiRole[]>
}

const NONE: TuttiRole[] = []

/** The roles that each host's plugins and its user's own folder hold. */
export const useKettuRolesStore = create<TuttiRolesStore>()(() => ({ byHost: {} }))

const keyOf = (hostId: string | null): string => hostId ?? ''

/** The host's roles, null being this computer; empty until they are read. */
export function useKettuRoles(hostId: string | null): TuttiRole[] {
  return useKettuRolesStore((s) => s.byHost[keyOf(hostId)] ?? NONE)
}

/**
 * Reads a host's roles again. A host that does not know the request, as an older one does, has
 * none to list.
 */
export const loadKettuRoles = hostListLoader(
  (hostId) =>
    hostAt(hostId, 'roles.list', undefined).then(
      ({ roles }) => roles,
      () => NONE,
    ),
  (key, roles) => useKettuRolesStore.setState((s) => ({ byHost: { ...s.byHost, [key]: roles } })),
)
