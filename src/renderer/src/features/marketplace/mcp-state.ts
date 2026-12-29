// Adapted from https://github.com/KettuAI/Kettu/blob/v0.2.0/src/renderer/src/features/marketplace/installed-work.tsx
import type { McpCheck } from '@shared/mcp-discovery'
import type { MarketConnection, MarketServer } from '@shared/marketplace'
import { oauthFlow } from './model'

/** Where a server that signs in stands: `never` was not connected yet, or the user ended it. */
export function signInState(
  server: MarketServer,
  check: McpCheck | undefined,
  connection: MarketConnection | null | undefined,
): 'fine' | 'never' | 'expired' | 'asks' {
  const refused = check?.state === 'needs-sign-in' && connection?.state !== 'connected'
  const lost = oauthFlow(server.spec) !== null && connection && connection.state !== 'connected'
  if (!refused && !lost) return 'fine'
  if (connection?.state === 'disconnected') return 'never'
  return connection?.state === 'needs-reconnect' ? 'expired' : 'asks'
}

/** A disconnected library account says nothing about an agent's separate login. */
export function mcpState(
  server: MarketServer,
  check: McpCheck | undefined,
  connection: MarketConnection | null | undefined,
): McpCheck | { state: 'disconnected' } | undefined {
  if (check?.state === 'checking' || check?.state === 'error') return check
  switch (signInState(server, check, connection)) {
    case 'never':
      return { state: 'disconnected' }
    case 'expired':
    case 'asks':
      return { state: 'needs-sign-in' }
    case 'fine':
      return check?.state === 'needs-sign-in' ? undefined : check
  }
}
