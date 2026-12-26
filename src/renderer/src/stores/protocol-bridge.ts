// Each host's protocol converter download, for the agent page's provider rows: started when a
// provider that needs conversion is turned on, then kept current by `protocolBridge.changed`.

import { create } from 'zustand'
import type { ProtocolBridgeStatus } from '@shared/protocol-bridge'
import { errorMessage, hostAt } from '@renderer/lib/host'

/** A host's key in the store: its id, or '' for this computer. */
const keyOf = (hostId: string | null): string => hostId ?? ''

const pending = new Map<string, symbol>()
const IDLE: ProtocolBridgeStatus = { state: 'idle' }

interface ProtocolBridgeStore {
  byHost: Record<string, ProtocolBridgeStatus>
  receive(hostId: string | null, status: ProtocolBridgeStatus): void
}

export const useProtocolBridgeStore = create<ProtocolBridgeStore>()((set) => ({
  byHost: {},
  receive(hostId, status) {
    const key = keyOf(hostId)
    if (status.state !== 'downloading') pending.delete(key)
    set((store) => ({ byHost: { ...store.byHost, [key]: status } }))
  },
}))

export function useProtocolBridgeStatus(hostId: string | null): ProtocolBridgeStatus {
  return useProtocolBridgeStore((store) => store.byHost[keyOf(hostId)] ?? IDLE)
}

/** Asks the host for its converter, which it downloads only when it does not have it yet. */
export function ensureProtocolBridge(hostId: string | null): void {
  const key = keyOf(hostId)
  if (pending.has(key)) return
  const request = Symbol()
  pending.set(key, request)
  const finish = (status: ProtocolBridgeStatus): void => {
    if (pending.get(key) !== request) return
    pending.delete(key)
    useProtocolBridgeStore.getState().receive(hostId, status)
  }
  void hostAt(hostId, 'protocolBridge.ensure', undefined).then(finish, (error: unknown) =>
    finish({ state: 'failed', code: 'unknown', message: errorMessage(error) }),
  )
}
