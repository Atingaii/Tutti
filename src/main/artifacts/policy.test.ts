import { describe, expect, it } from 'vitest'
import {
  ARTIFACT_CDNS,
  ARTIFACT_CSP,
  ARTIFACT_STRICT_CSP,
  artifactHeaders,
  mayRequest,
  WINDOW_PROXY,
  APP_WINDOW_PROXY,
  refuseWorkspaceSocket,
} from './policy'

const HOST = '0123456789abcdef0123456789'

describe('mayRequest', () => {
  it.each([
    `kettu-artifact://${HOST}/`,
    `kettu-artifact://${HOST}/index.html?v=2`,
    'data:image/png;base64,AAAA',
    `blob:kettu-artifact://${HOST}/0b1c`,
    ...ARTIFACT_CDNS.map((origin) => `${origin}/lib.js`),
    'https://cdn.jsdelivr.net:443/npm/chart.js',
  ])('lets a page load %s', (url) => {
    expect(mayRequest(HOST, url)).toBe(true)
  })

  it.each([
    'kettu-artifact://ffffffffffffffffffffffffff/',
    'https://example.com/collect?d=secret',
    'http://cdn.jsdelivr.net/npm/x',
    'https://cdn.jsdelivr.net:8443/npm/x',
    'https://user:pass@cdn.jsdelivr.net/npm/x',
    'https://cdn.jsdelivr.net.example.com/x',
    'wss://cdn.jsdelivr.net/socket',
    'ws://127.0.0.1:5173/',
    'http://localhost:5173/src/main.tsx',
    'file:///etc/passwd',
    'devtools://devtools/bundled/inspector.html',
    'chrome://gpu',
    'about:blank',
    'not a url',
  ])('stops a page from loading %s', (url) => {
    expect(mayRequest(HOST, url)).toBe(false)
  })
})

describe('mayRequest for a strict artifact', () => {
  it('lets a page load only its own origin, data: and blob:', () => {
    expect(mayRequest(HOST, `kettu-artifact://${HOST}/_kettu/v1`, true)).toBe(true)
    expect(mayRequest(HOST, 'data:text/plain,a', true)).toBe(true)
    expect(mayRequest(HOST, `blob:kettu-artifact://${HOST}/0b1c`, true)).toBe(true)
    for (const origin of ARTIFACT_CDNS) expect(mayRequest(HOST, `${origin}/x.js`, true)).toBe(false)
    expect(mayRequest(HOST, 'kettu-artifact://ffffffffffffffffffffffffff/', true)).toBe(false)
  })
})

describe('the policy', () => {
  it('allows nothing by default and names the CDNs only where the design does', () => {
    const directives = new Map(
      ARTIFACT_CSP.split('; ').map((d) => [d.split(' ')[0], d.split(' ').slice(1)]),
    )
    expect(directives.get('default-src')).toEqual(["'none'"])
    expect(directives.get('frame-src')).toEqual(["'self'"])
    expect(directives.get('form-action')).toEqual(["'none'"])
    expect(directives.get('media-src')).toEqual(["'self'", 'data:', 'blob:'])
    for (const name of ['script-src', 'style-src', 'font-src', 'img-src', 'connect-src']) {
      expect(directives.get(name)).toEqual(expect.arrayContaining([...ARTIFACT_CDNS]))
    }
  })

  it('names no host but its own for an artifact that reads what is outside it', () => {
    const directives = new Map(
      ARTIFACT_STRICT_CSP.split('; ').map((d) => [d.split(' ')[0], d.split(' ').slice(1)]),
    )
    expect(ARTIFACT_STRICT_CSP).not.toMatch(/https?:/)
    expect(directives.get('default-src')).toEqual(["'none'"])
    expect(directives.get('connect-src')).toEqual(["'self'"])
    expect(directives.get('img-src')).toEqual(["'self'", 'data:', 'blob:'])
    expect(directives.get('form-action')).toEqual(["'none'"])
    expect(artifactHeaders(true)['Content-Security-Policy']).toBe(ARTIFACT_STRICT_CSP)
  })

  it('goes out with every header the design lists', () => {
    const headers = artifactHeaders()
    expect(headers['Content-Security-Policy']).toBe(ARTIFACT_CSP)
    expect(headers['Permissions-Policy']).toContain('camera=()')
    expect(headers['Permissions-Policy']).toContain('fullscreen=()')
    expect(headers).toMatchObject({
      'Content-Type': 'text/html; charset=utf-8',
      'Cross-Origin-Resource-Policy': 'same-origin',
      'X-Content-Type-Options': 'nosniff',
      'Referrer-Policy': 'no-referrer',
      'Cache-Control': 'no-store',
    })
  })
})

describe('WINDOW_PROXY', () => {
  it('lets the CDNs and loopback past the proxy that refuses everything else', () => {
    const bypass = WINDOW_PROXY.proxyBypassRules?.split(',') ?? []
    for (const origin of ARTIFACT_CDNS) expect(bypass).toContain(new URL(origin).host)
    expect(bypass).toEqual(expect.arrayContaining(['localhost', '127.0.0.1', '[::1]']))
    expect(bypass).not.toContain('*')
    expect(WINDOW_PROXY.proxyRules).toBe('http://127.0.0.1:9')
  })
})

describe('desktop workspace relay isolation', () => {
  const target =
    'wss://tutti.sparkon.cn/workspace/relay/v1/hosts/aaaaaaaaaaaaaaaaaaaaaaaaaa/connect'
  it('only adds the TLS socket endpoint to the app window proxy, never previews or thumbnails', () => {
    expect(APP_WINDOW_PROXY).toEqual({
      ...WINDOW_PROXY,
      proxyBypassRules:
        WINDOW_PROXY.proxyBypassRules + ',wss://tutti.sparkon.cn:443,wss://*.relay.sparkon.cn:443',
    })
    expect(WINDOW_PROXY.proxyBypassRules).not.toContain('tutti.sparkon.cn')
    expect(mayRequest(HOST, target)).toBe(false)
    expect(mayRequest(HOST, target, true)).toBe(false)
  })

  it('only accepts the exact device path from an enabled app main frame', () => {
    const frame = { url: 'file:///app/index.html' }
    const allowed = (url: string) => url === frame.url
    const request = {
      url: target,
      resourceType: 'webSocket',
      frame,
      webContents: { mainFrame: frame },
    }
    const edge = target.replace('tutti.sparkon.cn/workspace/relay', 'east.relay.sparkon.cn')
    const address = edge.replace('east.relay.sparkon.cn', '8.8.8.8')
    const permitted = new Set(['8.8.8.8'])
    expect(refuseWorkspaceSocket({ ...request, url: address }, true, allowed)).toBe(true)
    expect(refuseWorkspaceSocket({ ...request, url: address }, true, allowed, permitted)).toBe(
      false,
    )
    for (const url of [
      address + '?x',
      address.replace('8.8.8.8', '8.8.4.4'),
      address.replace('connect', 'accept'),
      address.replace('8.8.8.8', '127.0.0.1'),
    ]) {
      expect(refuseWorkspaceSocket({ ...request, url }, true, allowed, permitted)).toBe(true)
    }
    expect(refuseWorkspaceSocket({ ...request, url: edge }, true, allowed)).toBe(false)
    for (const url of [
      edge + '?debug',
      edge.replace('east', 'a.b'),
      edge.replace('/connect', '/accept'),
      edge.replace('east', 'user@east'),
      edge.replace('.cn/', '.cn:8443/'),
    ]) {
      expect(refuseWorkspaceSocket({ ...request, url }, true, allowed)).toBe(true)
    }
    expect(refuseWorkspaceSocket({ ...request, url: edge }, false, allowed)).toBe(true)
    expect(refuseWorkspaceSocket({ ...request, url: edge, frame: null }, true, allowed)).toBe(true)
    expect(refuseWorkspaceSocket(request, true, allowed)).toBe(false)
    expect(refuseWorkspaceSocket(request, false, allowed)).toBe(true)
    expect(refuseWorkspaceSocket(request, true, () => false)).toBe(true)
    for (const change of [
      { frame: null },
      { webContents: undefined },
      { frame: { ...frame } },
      { resourceType: 'xhr' },
      { url: target.replace('/connect', '/accept') },
      { url: target + '?x' },
      { url: target.replace('aaaa', 'AAAA') },
      { url: target.replace('wss://', 'wss://user@') },
      { url: target.replace('/workspace/relay', '') },
      { url: target.replace('/connect', '/connect/') },
    ])
      expect(refuseWorkspaceSocket({ ...request, ...change }, true, allowed)).toBe(true)
    expect(
      refuseWorkspaceSocket({ ...request, url: 'wss://localhost:5173/' }, false, allowed),
    ).toBe(false)
  })
})
