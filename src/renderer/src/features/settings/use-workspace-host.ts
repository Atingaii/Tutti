import { useHostsStore } from '@renderer/stores/hosts'
import { useWebHostStore } from '@renderer/stores/web-host'

// The directory uses machine ids. The encrypted host bridge is indexed by public key id.
// Only the serving computer uses the null route, never a peer that has not connected yet.
export function useWorkspaceHost(machine: string | null) {
  const primary = useWebHostStore((s) => (machine === null ? s.host : null))
  const peer = useHostsStore((s) =>
    machine === null
      ? undefined
      : s.status?.hosts?.find((h) => h.clientId === machine && !h.removed),
  )
  return {
    host: primary ?? peer,
    route: machine === null ? null : peer?.id,
  }
}
