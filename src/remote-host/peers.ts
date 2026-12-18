// Adapted from https://github.com/KettuAI/Kettu/blob/v0.1.83/src/remote-host/peers.ts
import {
  runtimePeers,
  type PeerSystem,
  type RtcPeerConnection,
  type RtcConfig,
} from '@shared/remote/p2p'
import type { LogFn } from '../agent-host/storage'

let native: Promise<PeerSystem | null> | undefined

// Probe before advertising the feature. Old runtimes and unsupported libc versions
// still have the authenticated workspace relay.
export function loadWorkspacePeers(log: LogFn): Promise<PeerSystem | null> {
  native ??= (async () => {
    const builtIn = runtimePeers()
    if (builtIn) return builtIn
    try {
      const { RTCPeerConnection } = (await import('node-datachannel/polyfill')) as unknown as {
        RTCPeerConnection: new (options: RtcConfig) => RtcPeerConnection
      }
      const probe = new RTCPeerConnection({ iceServers: [] })
      probe.close()
      return {
        stun: () => ['stun:stun.cloudflare.com:3478'],
        create: (config) => new RTCPeerConnection(config),
      } satisfies PeerSystem
    } catch {
      log('warn', 'WebRTC runtime unavailable. File transfers will use the relay.')
      return null
    }
  })()
  return native
}
