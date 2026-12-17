import type { AgentId } from '@shared/thread'

// A new instance can have the same id on two computers.
let pending: { hostId: string | null; agentId: AgentId } | null = null
export function requestLoginDialog(hostId: string | null, agentId: AgentId): void {
  pending = { hostId, agentId }
}
export function consumePendingLogin(hostId: string | null, agentId: AgentId): boolean {
  if (pending?.hostId !== hostId || pending.agentId !== agentId) return false
  pending = null
  return true
}
