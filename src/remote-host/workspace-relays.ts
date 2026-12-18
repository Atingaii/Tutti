import { RelayHost, type RelayHostOptions } from '@shared/remote/relay-host'
import { workspaceGrants } from '@shared/remote/workspace'

// Each edge has a separate control socket and a separate verification key. Neither the
// account bearer nor the main relay grant is available to these connections.
export class WorkspaceRelays {
  private readonly controls = new Map<string, RelayHost>()

  constructor(
    private readonly options: Pick<RelayHostOptions, 'id' | 'key' | 'openSocket' | 'log'> & {
      accepted(socket: WebSocket, id: string): void
    },
  ) {}

  legs(): Record<string, number> {
    const legs: Record<string, number> = {}
    for (const [id, host] of this.controls) {
      const leg = host.legs()[0]
      if (leg) legs[id] = Math.round(leg.hostRtt ?? 100)
    }
    return legs
  }

  update(value: unknown): void {
    const routes = workspaceGrants(value)
    for (const [id, host] of this.controls) {
      if (!routes.some((r) => r.id === id && r.url === host.options.main)) {
        host.stop()
        this.controls.delete(id)
      }
    }
    for (const { id, url, name, token } of routes) {
      let host = this.controls.get(id)
      if (!host) {
        host = new RelayHost({
          ...this.options,
          main: url,
          accepted: (socket) => this.options.accepted(socket, id),
          own: { id, url, name },
          // Presence comes from the authenticated roster. Do not expose device names to edges.
          fetchInfo: async () => null,
          changed: () => {},
          timings: { pingMs: 20000, pongMs: 6500 },
        })
        this.controls.set(id, host)
        host.start()
      }
      host.setToken(token)
    }
  }
}
