import { callControl } from './control'

/** Return the running service PID only after both hosts report no work at risk. */
export async function idleWorkspaceService(socket: string): Promise<number | null> {
  const status = await callControl(socket, 'status', undefined, 5000)
  if (
    !status.service ||
    status.stopping ||
    status.hosts.agent.state !== 'ready' ||
    status.hosts.remote.state !== 'ready' ||
    !['idle', 'ready'].includes(status.hosts.terminal.state) ||
    status.relay?.state !== 'on' ||
    !status.relay.relays.some((relay) => relay.connection.state === 'connected')
  ) {
    return null
  }
  // Older services return empty lists after two seconds without a reply.
  const work = await callControl(socket, 'busy.get', {}, 1750)
  if (work.incomplete || work.sessions.length || work.terminals.length) return null
  return status.pid
}
