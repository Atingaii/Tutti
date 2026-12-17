// What an artifact's page may load: its own origin, `data:`, `blob:` and a fixed list of CDNs. The
// policy goes out as a header, and main's request filter holds the same line on its own.

import type { ProxyConfig } from 'electron'
import {
  ARTIFACT_CDNS,
  ARTIFACT_CSP,
  ARTIFACT_PERMISSIONS_POLICY,
  ARTIFACT_STRICT_CSP,
  artifactCsp,
} from '@shared/artifact-policy'
import { connectSocketPath, RELAY_HOST_ID } from '@shared/remote/relay'
import {
  TUTTI_ORIGIN,
  WORKSPACE_RELAY_PATH,
  WORKSPACE_EDGE,
  publicRelayIPv4,
} from '@shared/remote/workspace'
import { ARTIFACT_SCHEME, artifactHost } from './origins'

export { ARTIFACT_CDNS, ARTIFACT_CSP, ARTIFACT_STRICT_CSP }

const CDN_HOSTS: ReadonlySet<string> = new Set(ARTIFACT_CDNS.map((origin) => new URL(origin).host))

/**
 * The proxy of the session the windows use. Main's request filter stops a page's requests to other
 * hosts, but WebRTC's connections never pass it: with WebRTC kept off UDP, they all come here, to a
 * port nothing listens on, which refuses them. The CDNs, loopback and the spellchecker's
 * dictionaries, which Linux downloads, go direct.
 */
export const WINDOW_PROXY: ProxyConfig = {
  mode: 'fixed_servers',
  proxyRules: 'http://127.0.0.1:9',
  proxyBypassRules: [...CDN_HOSTS, 'localhost', '127.0.0.1', '[::1]', '*.gvt1.com'].join(','),
}

const relayOrigin = TUTTI_ORIGIN.replace(/^https:/, 'wss:')

// Chromium proxy rules can select a scheme, host and port but not the page or path.
// Keep thumbnails on WINDOW_PROXY and narrow this exception in the window request filter.
export const APP_WINDOW_PROXY: ProxyConfig = {
  ...WINDOW_PROXY,
  proxyBypassRules:
    WINDOW_PROXY.proxyBypassRules + ',' + relayOrigin + ':443,wss://*.relay.sparkon.cn:443',
}

// Chromium treats socket exceptions separately from CSP. Derive the bypass
// list from the authenticated response in main, never an IPC-supplied address.
let workspaceIPs: ReadonlySet<string> = new Set()
let changingProxy: Promise<void> = Promise.resolve()
export function updateRelayProxy(session: Pick<Electron.Session, 'setProxy'>, addresses: string[]) {
  const next = new Set(addresses.filter(publicRelayIPv4))
  changingProxy = changingProxy
    .catch(() => {})
    .then(async () => {
      if (next.size === workspaceIPs.size && [...next].every((ip) => workspaceIPs.has(ip))) return
      await session.setProxy({
        ...APP_WINDOW_PROXY,
        proxyBypassRules: [
          APP_WINDOW_PROXY.proxyBypassRules,
          ...[...next].map((ip) => 'wss://' + ip + ':443'),
        ].join(','),
      })
      workspaceIPs = next
    })
  return changingProxy
}

interface SocketRequest {
  url: string
  resourceType: string
  frame?: { url: string } | null
  webContents?: { mainFrame: { url: string } }
}

export function refuseWorkspaceSocket(
  request: SocketRequest,
  cloudEnabled: boolean,
  isAppPage: (url: string) => boolean,
  permitted: ReadonlySet<string> = workspaceIPs,
): boolean {
  if (!request.url.startsWith('wss:')) return false
  const url = URL.parse(request.url)
  if (!url) return true
  const ip = publicRelayIPv4(url.hostname)
  if (ip && !permitted.has(url.hostname)) return true
  const edge = ip || url.hostname.endsWith('.relay.sparkon.cn')
  if (edge && !ip && !WORKSPACE_EDGE.test(url.origin.replace(/^wss:/, 'https:'))) return true
  if (!edge && url.origin !== relayOrigin) return url.pathname.startsWith('/v1/hosts/')
  const id = url.pathname.split('/').at(-2)
  if (
    !cloudEnabled ||
    request.resourceType !== 'webSocket' ||
    !id ||
    !RELAY_HOST_ID.test(id) ||
    request.url !== url.origin + (edge ? '' : WORKSPACE_RELAY_PATH) + connectSocketPath(id)
  )
    return true
  try {
    return (
      !request.frame ||
      request.frame !== request.webContents?.mainFrame ||
      !isAppPage(request.frame.url)
    )
  } catch {
    // The initiating frame may have gone away during navigation.
    return true
  }
}

/** The headers of every response on an artifact origin; `strict` keeps the CDNs out. */
export function artifactHeaders(strict = false): Record<string, string> {
  return {
    'Content-Type': 'text/html; charset=utf-8',
    'Content-Security-Policy': artifactCsp(strict),
    'Permissions-Policy': ARTIFACT_PERMISSIONS_POLICY,
    'Cross-Origin-Resource-Policy': 'same-origin',
    'X-Content-Type-Options': 'nosniff',
    'Referrer-Policy': 'no-referrer',
    'Cache-Control': 'no-store',
  }
}

/**
 * Whether a page on the artifact origin `host` may request `url`, whatever its policy says; a
 * `strict` one only its own origin, `data:` and `blob:`.
 */
export function mayRequest(host: string, url: string, strict = false): boolean {
  const parsed = URL.parse(url)
  if (!parsed) return false
  switch (parsed.protocol) {
    case 'data:':
    case 'blob:':
      return true
    case `${ARTIFACT_SCHEME}:`:
      return artifactHost(url) === host
    case 'https:':
      if (strict) return false
      // URL drops the default port, so a CDN on any other port has a host of its own.
      return CDN_HOSTS.has(parsed.host) && parsed.username === '' && parsed.password === ''
    default:
      return false
  }
}
