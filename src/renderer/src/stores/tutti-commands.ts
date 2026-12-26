import { create } from 'zustand'
import type { TuttiCommand } from '@shared/agent-host'
import { hostAt } from '@renderer/lib/host'
import { hostListLoader } from './refresh-host-list'

interface KettuCommandsStore {
  /** Each host's commands of Tutti's, by host id, '' for this computer. */
  byHost: Record<string, TuttiCommand[]>
}

const NONE: TuttiCommand[] = []

/** The commands of Tutti's that each host's plugins and its user's own folder hold. */
export const useKettuCommandsStore = create<KettuCommandsStore>()(() => ({ byHost: {} }))

const keyOf = (hostId: string | null): string => hostId ?? ''

/** The host's commands, null being this computer; empty until they are read. */
export function useKettuCommands(hostId: string | null): TuttiCommand[] {
  return useKettuCommandsStore((s) => s.byHost[keyOf(hostId)] ?? NONE)
}

/**
 * Reads a host's commands again. A host that does not know the request, as an older one does, has
 * none to list.
 */
export const loadKettuCommands = hostListLoader(
  (hostId) =>
    hostAt(hostId, 'commands.list', undefined).then(
      ({ commands }) => commands,
      () => NONE,
    ),
  (key, commands) =>
    useKettuCommandsStore.setState((s) => ({ byHost: { ...s.byHost, [key]: commands } })),
)
