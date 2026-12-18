import { ipRelayOrigin, type WorkspaceRoute } from '@shared/remote/workspace'

type NetworkWindow = Window & typeof globalThis

// A same-origin, script-free document gets a connect-src list from the account
// service. Only IP sockets need it. No wildcard network access for the app page.
interface Network {
  frame: HTMLIFrameElement
  addresses: Set<string>
  ready: Promise<NetworkWindow | null>
  active: number
}

export class RelayNetwork {
  private current?: Network
  private readonly buffers = new WeakMap<WebSocket, typeof ArrayBuffer>()

  bufferType(socket: WebSocket) {
    return this.buffers.get(socket)
  }

  private release(network: Network) {
    if (network !== this.current && !network.active) network.frame.remove()
  }

  update(routes: WorkspaceRoute[]) {
    if (window.tutti?.workspaceRequest) return
    const addresses = new Set(routes.filter((r) => ipRelayOrigin(r.url)).map((r) => r.url))
    const previous = this.current
    if (
      previous &&
      previous.addresses.size === addresses.size &&
      [...addresses].every((url) => previous.addresses.has(url))
    )
      return
    this.current = undefined
    if (previous) this.release(previous)
    if (!addresses.size) return
    const frame = document.createElement('iframe')
    frame.hidden = true
    frame.title = 'Tutti'
    frame.src = '/api/workspace/relay-network'
    const ready = new Promise<NetworkWindow | null>((resolve) => {
      const settle = (view: NetworkWindow | null) => {
        clearTimeout(timer)
        frame.onload = frame.onerror = null
        if (!view) {
          frame.remove()
          if (this.current?.frame === frame) this.current = undefined
        }
        resolve(view)
      }
      const timer = setTimeout(() => settle(null), 4500)
      frame.onload = () => {
        const valid = frame.contentDocument?.documentElement.hasAttribute('data-relay-network')
        settle(valid ? (frame.contentWindow as NetworkWindow) : null)
      }
      frame.onerror = () => settle(null)
    })
    this.current = { frame, addresses, ready, active: 0 }
    document.body.appendChild(frame)
  }

  async prepare(origin: string) {
    if (window.tutti?.workspaceRequest || !ipRelayOrigin(origin)) return
    // The primary is dialed separately. A slow policy frame must not disqualify the IP relay.
    const network = this.current
    if (!network?.addresses.has(origin) || !(await network.ready) || network !== this.current) {
      throw new Error('Relay policy unavailable')
    }
  }

  async ping(url: string, init: RequestInit) {
    const origin = new URL(url).origin
    if (!ipRelayOrigin(origin)) return fetch(url, init)
    const network = this.current
    const view = await network?.ready
    if (!view || !network?.addresses.has(origin) || network !== this.current)
      throw new Error('Relay unavailable')
    return view.fetch(url, init)
  }

  open(url: string, origin: string) {
    if (window.tutti?.workspaceRequest || !ipRelayOrigin(origin)) return new WebSocket(url)
    const network = this.current
    const view = network?.frame.contentWindow as NetworkWindow | null
    if (
      !network?.addresses.has(origin) ||
      !view?.document.documentElement.hasAttribute('data-relay-network')
    )
      throw new Error('Relay unavailable')
    const socket = new view.WebSocket(url)
    this.buffers.set(socket, view.ArrayBuffer)
    network.active++
    socket.addEventListener(
      'close',
      () => {
        network.active--
        this.release(network)
      },
      { once: true },
    )
    return socket
  }
}
