import { DATA_LANE_FEATURE } from '@shared/remote/data-lane'
import type { Welcome } from '@shared/remote/protocol'
import type { WebDataLane } from '@shared/remote/web-data-lane'
import { afterEach, describe, expect, it, vi } from 'vitest'
import type { HostLink, LinkState } from '@shared/remote/link'
import { DEFAULT_SETTINGS } from '@shared/settings'
import type { WebSettings } from './settings'

const rewatchAll = vi.fn()
const rewatchGit = vi.fn()

vi.mock('@renderer/stores/threads', () => ({ rewatchAll }))
vi.mock('@renderer/stores/git', () => ({ rewatchGit }))

function stubBrowserGlobals() {
  vi.stubGlobal('__KETTU_HOSTED__', false)
  vi.stubGlobal('__KETTU_ACCOUNT_URL__', '')
  vi.stubGlobal('__KETTU_RELAY_URL__', '')
  vi.stubGlobal('__KETTU_REGION_KEYS__', '')
  vi.stubGlobal('navigator', {
    platform: 'MacIntel',
    userAgent: 'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) Chrome/131.0.0.0',
    languages: ['en-US'],
  })
  vi.stubGlobal('document', {
    visibilityState: 'visible',
    title: 'Tutti',
    hasFocus: () => true,
    addEventListener: vi.fn(),
    removeEventListener: vi.fn(),
  })
  vi.stubGlobal('window', {
    addEventListener: vi.fn(),
    removeEventListener: vi.fn(),
    focus: vi.fn(),
    location: { href: 'https://app.kettu.sh/', protocol: 'https:' },
  })
}

function createFakeLink(requestImpl: (method: string, params?: unknown) => Promise<unknown>) {
  const messageListeners = new Set<(message: Record<string, unknown>) => void>()
  const stateListeners = new Set<(state: LinkState) => void>()
  const stopped = new AbortController()
  const request = vi.fn(requestImpl)
  let currentState: LinkState = { kind: 'connecting' }
  const link = {
    get state() {
      return currentState
    },
    request,
    onStop: (fn: () => void) => stopped.signal.addEventListener('abort', fn),
    send: vi.fn(),
    wake: vi.fn(),
    onState: (listener: (state: LinkState) => void) => {
      stateListeners.add(listener)
      return () => stateListeners.delete(listener)
    },
    onMessage: (listener: (message: Record<string, unknown>) => void) => {
      messageListeners.add(listener)
      return () => messageListeners.delete(listener)
    },
    onAdminEvent: () => () => {},
    onHostEvent: () => () => {},
    onTerminalEvent: () => () => {},
    onDeviceEvent: () => () => {},
    onRemoteDesktopEvent: () => () => {},
  } as unknown as HostLink

  return {
    link,
    request,
    setState(next: LinkState) {
      currentState = next
      for (const listener of stateListeners) listener(next)
    },
    stop: () => stopped.abort(),
    emitMessage: (message: Record<string, unknown>) => {
      for (const listener of messageListeners) listener(message)
    },
  }
}

const fakeSettings = {
  get: vi.fn(async () => DEFAULT_SETTINGS),
  current: vi.fn(() => DEFAULT_SETTINGS),
  update: vi.fn(async () => DEFAULT_SETTINGS),
  onChanged: () => () => {},
  takeHost: vi.fn(),
} as unknown as WebSettings

describe('webApi avatars and resync recovery', () => {
  afterEach(() => {
    vi.clearAllMocks()
    vi.unstubAllGlobals()
    vi.resetModules()
  })

  it('loads GitHub/Gravatar avatars through host admin when supported and degrades cleanly on older hosts', async () => {
    stubBrowserGlobals()
    const { useWebHostStore } = await import('@renderer/stores/web-host')
    useWebHostStore.setState({ info: null, host: null })
    const { webApi } = await import('./api')

    const avatarUrl = 'https://avatars.githubusercontent.com/u/1?v=4'
    const dataUrl = 'data:image/png;base64,iVBORw0KGgo='
    const supported = createFakeLink(async (method, params) => {
      if (method === 'host.info') return { avatars: true, diagnostics: false }
      if (method === 'avatars.load') {
        expect(params).toEqual({ url: avatarUrl })
        return dataUrl
      }
      return null
    })

    const api = webApi(supported.link, fakeSettings, {
      id: 'host-1',
      address: null,
      known: { name: 'Mac', deviceName: 'Chrome' },
      forget: async () => {},
      storage: null,
    })

    await expect(api.avatars.load(avatarUrl)).resolves.toBe(dataUrl)
    expect(supported.request).toHaveBeenCalledWith('host.info', undefined)
    expect(supported.request).toHaveBeenCalledWith('avatars.load', { url: avatarUrl })

    // Older hosts without info.avatars skip the avatars.load RPC and return null.
    useWebHostStore.setState({ info: null, host: null })
    const legacy = createFakeLink(async (method) => {
      if (method === 'host.info') return { diagnostics: false }
      throw new Error(`unexpected ${method}`)
    })
    const legacyApi = webApi(legacy.link, fakeSettings, {
      id: 'host-legacy',
      address: null,
      known: { name: 'Old Mac', deviceName: 'Chrome' },
      forget: async () => {},
      storage: null,
    })

    await expect(legacyApi.avatars.load(avatarUrl)).resolves.toBeNull()
    expect(legacy.request).toHaveBeenCalledTimes(1)
    expect(legacy.request).toHaveBeenCalledWith('host.info', undefined)
  })

  it('rewatches both threads and git state when the host sends resync', async () => {
    stubBrowserGlobals()
    const { webApi } = await import('./api')
    const fake = createFakeLink(async () => null)

    webApi(fake.link, fakeSettings, {
      id: 'host-1',
      address: null,
      known: { name: 'Mac', deviceName: 'Chrome' },
      forget: async () => {},
      storage: null,
    })

    fake.emitMessage({ type: 'resync' })
    await vi.waitFor(() => {
      expect(rewatchAll).toHaveBeenCalledTimes(1)
      expect(rewatchGit).toHaveBeenCalledWith(null)
    })
  })

  it('bridges remote pairing and own-relay RPCs and pairing events over HostAdmin', async () => {
    stubBrowserGlobals()
    const { webApi } = await import('./api')
    const adminListeners = new Set<(event: unknown) => void>()
    const request = vi.fn(async (method: string, params?: unknown) => {
      if (method === 'remote.pair') return 77
      if (method === 'remote.useOwnRelay') {
        expect(params).toEqual({
          url: 'https://relay.example.com',
          key: 'krk_0123456789abcdef',
          pin: null,
        })
        return { ok: true, url: 'https://relay.example.com', pin: null, version: '0.1.6' }
      }
      return null
    })
    const link = {
      state: { kind: 'connecting' } as LinkState,
      request,
      send: vi.fn(),
      wake: vi.fn(),
      onState: () => () => {},
      onMessage: () => () => {},
      onAdminEvent: (listener: (event: unknown) => void) => {
        adminListeners.add(listener)
        return () => adminListeners.delete(listener)
      },
      onHostEvent: () => () => {},
      onTerminalEvent: () => () => {},
      onDeviceEvent: () => () => {},
    } as unknown as HostLink

    const api = webApi(link, fakeSettings, {
      id: 'host-daemon',
      address: null,
      known: { name: 'Synology NAS', deviceName: 'Chrome' },
      forget: async () => {},
      storage: null,
    })

    const received: unknown[] = []
    const off = api.remote.onPairing((event) => received.push(event))
    await expect(api.remote.pair()).resolves.toBe(77)
    for (const listener of adminListeners) {
      listener({
        type: 'remote.pairing',
        event: {
          codeId: 77,
          pairing: { state: 'waiting', link: 'https://kettu.sh/pair#77', expiresAt: 10_000 },
        },
      })
    }
    expect(received).toEqual([
      {
        codeId: 77,
        pairing: { state: 'waiting', link: 'https://kettu.sh/pair#77', expiresAt: 10_000 },
      },
    ])
    off()

    await api.remote.answerPairing(77, true, 'iPhone')
    expect(request).toHaveBeenCalledWith('remote.answerPairing', {
      codeId: 77,
      add: true,
      name: 'iPhone',
    })
    await api.remote.answerPairing(77, true, 'iPhone', 'attempt-77')
    expect(request).toHaveBeenCalledWith('remote.answerPairing', {
      codeId: 77,
      add: true,
      name: 'iPhone',
      attempt: 'attempt-77',
    })
    await api.remote.closePairing(77)
    expect(request).toHaveBeenCalledWith('remote.closePairing', { codeId: 77 })

    await expect(
      api.remote.useOwnRelay({
        url: 'https://relay.example.com',
        key: 'krk_0123456789abcdef',
        pin: null,
      }),
    ).resolves.toEqual({ ok: true, url: 'https://relay.example.com', pin: null, version: '0.1.6' })
  })

  it('keeps identical document paths and versions isolated to their authenticated link', async () => {
    stubBrowserGlobals()
    const { hostRead } = await import('./host-read')
    const { blobOf } = await import('@renderer/lib/media-blobs')
    const params = { projectPath: '/project', path: 'paper.pdf' }
    const make = (byte: number) =>
      createFakeLink(async (method, input) => {
        const media = {
          name: params.path,
          kind: 'document',
          mimeType: 'application/pdf',
          size: 1,
          version: 'v1',
        }
        if (method === 'files.read') return { kind: 'media', path: params.path, media }
        if (method !== 'media.read') throw new Error('unexpected method')
        const length = (input as { length?: number }).length ?? 1
        return {
          kind: 'granted',
          media,
          offset: 0,
          length,
          bytes: new Uint8Array([byte]).slice(0, length).buffer,
        }
      })
    const a = make(1)
    const b = make(2)
    async function read(link: HostLink) {
      const file = (await hostRead(link, 'files.read', params)) as { grant: { url: string } }
      expect(file).toMatchObject({
        kind: 'media',
        grant: { kind: 'document', mimeType: 'application/pdf' },
      })
      return file.grant.url
    }
    const first = await read(a.link)
    const second = await read(b.link)
    expect(first).not.toBe(second)
    expect(await read(a.link)).toBe(first)
    expect(new Uint8Array(await blobOf(first)!.arrayBuffer())).toEqual(new Uint8Array([1]))
    expect(new Uint8Array(await blobOf(second)!.arrayBuffer())).toEqual(new Uint8Array([2]))
    b.stop()
    expect(blobOf(first)).toBeDefined()
    expect(blobOf(second)).toBeUndefined()
    a.stop()
  })

  it('binds worker ranges and file downloads to the issuing host and expires them on removal', async () => {
    stubBrowserGlobals()
    const { mediaRequest, startMediaWorker } = await import('./media')
    const { webApi } = await import('./api')
    const { mediaToken } = await import('./media-ranges')
    const primary = createFakeLink(async () => {
      throw new Error('wrong computer')
    })
    const media = { name: 'same.pdf', kind: 'document', mimeType: 'application/pdf', size: 10 }
    const peer = createFakeLink(async (_method, input) => {
      const { offset = 0, length } = input as { offset?: number; length: number }
      return {
        media,
        name: media.name,
        size: media.size,
        kind: 'granted',
        offset,
        length,
        bytes: new ArrayBuffer(length),
      }
    })
    const api = webApi(primary.link, fakeSettings, {
      id: 'primary',
      address: null,
      known: { name: 'Main', deviceName: 'Browser' },
      storage: null,
      forget: async () => {},
      peerLink: (id) => {
        if (id === 'peer') return peer.link
        throw new Error('offline')
      },
    })
    const listeners = new EventTarget()
    vi.stubGlobal('navigator', {
      serviceWorker: Object.assign(listeners, {
        startMessages: vi.fn(),
        register: vi.fn(),
        controller: {},
      }),
    })
    vi.stubGlobal('window', { isSecureContext: true, setTimeout: vi.fn() })
    const frame = { src: '' }
    vi.stubGlobal('document', { createElement: () => frame, body: { append: vi.fn() } })
    startMediaWorker('/worker.js')
    const read = (url: string) =>
      new Promise((resolve) => {
        const token = mediaToken(new URL(url, 'https://workspace.test').pathname)
        const message = Object.assign(new Event('message'), {
          data: { type: 'kettu-media', token, offset: 3, length: 2 },
          ports: [{ postMessage: resolve, close: vi.fn() }],
        })
        listeners.dispatchEvent(message)
      })
    const params = { projectPath: '/project', path: media.name }
    const result = (await mediaRequest(peer.link, 'media.open', params)) as {
      grant: { url: string }
    }
    await expect(read(result.grant.url)).resolves.toMatchObject({
      kind: 'granted',
      offset: 3,
      length: 2,
    })
    await expect(api.remote.downloadFile({ hostId: 'offline', ...params })).rejects.toThrow(
      'offline',
    )
    await expect(
      api.remote.downloadArchive({ hostId: 'offline', paths: [media.name] }),
    ).rejects.toThrow('offline')
    await api.remote.downloadFile({ hostId: 'peer', ...params })
    await expect(read(frame.src)).resolves.toMatchObject({ kind: 'granted', offset: 3, length: 2 })
    expect(peer.request.mock.calls.map((c) => c[0])).toEqual([
      'media.read',
      'media.read',
      'file.read',
      'file.read',
    ])
    peer.stop()
    await expect(read(result.grant.url)).resolves.toEqual({ kind: 'not_found' })
    await expect(read(frame.src)).resolves.toEqual({ kind: 'not_found' })
    expect(primary.request).not.toHaveBeenCalled()
  })

  it('does not send an aborted peer read to a media handler or reuse a denied grant', async () => {
    stubBrowserGlobals()
    const { hostRead } = await import('./host-read')
    const params = { projectPath: '/project', path: 'file.docx' }
    const peer = createFakeLink(async (method) => {
      if (method === 'files.read') return { kind: 'media', path: params.path, media: { size: 48 } }
      if (method === 'media.read') return { kind: 'forbidden' }
      throw new Error('unexpected method')
    })
    const abort = new AbortController()
    abort.abort()
    await expect(hostRead(peer.link, 'files.read', params, abort.signal)).rejects.toThrow()
    expect(peer.request).not.toHaveBeenCalled()
    await expect(hostRead(peer.link, 'files.read', params)).resolves.toEqual({
      kind: 'binary',
      path: params.path,
      size: 48,
    })
    await expect(hostRead(peer.link, 'media.open', params)).resolves.toEqual({ kind: 'forbidden' })
  })

  it('upgrades bots.workspaceRead mediaFile descriptors in web mediaRequest via media.read', async () => {
    stubBrowserGlobals()
    const createdUrls: string[] = []
    const createUrlSpy = vi
      .spyOn(URL, 'createObjectURL')
      .mockImplementation((obj: Blob | MediaSource) => {
        const size = obj instanceof Blob ? obj.size : 0
        const url = `blob:https://app.kettu.sh/${createdUrls.length}-${size}`
        createdUrls.push(url)
        return url
      })
    const revokeUrlSpy = vi.spyOn(URL, 'revokeObjectURL').mockImplementation(() => {})
    try {
      const { mediaRequest } = await import('./media')
      const pngBytes = new Uint8Array([0x89, 0x50, 0x4e, 0x47]).buffer
      const { link, request } = createFakeLink(async (method, params) => {
        if (method === 'bots.workspaceRead') {
          const { path } = params as { path: string }
          if (path === 'inbox/shot.png') {
            return {
              path,
              content: '',
              truncated: false,
              size: pngBytes.byteLength,
              binary: true,
              workspacePath: '/Users/alice/bots/bot-123456/workspace',
              mediaFile: {
                name: 'shot.png',
                kind: 'image',
                mimeType: 'image/png',
                size: pngBytes.byteLength,
                width: 100,
                height: 80,
              },
            }
          }
          return {
            path,
            content: '',
            truncated: false,
            size: 16,
            binary: true,
            workspacePath: '/Users/alice/bots/bot-123456/workspace',
            mediaFile: {
              name: 'missing.png',
              kind: 'image',
              mimeType: 'image/png',
              size: 16,
            },
          }
        }
        if (method === 'media.read') {
          const { path, length } = params as { path: string; length?: number }
          if (path === 'inbox/missing.png') return { kind: 'not_found' }
          return {
            kind: 'granted',
            media: {
              name: 'shot.png',
              kind: 'image',
              mimeType: 'image/png',
              size: pngBytes.byteLength,
              width: 100,
              height: 80,
            },
            offset: 0,
            length: length === 0 ? 0 : pngBytes.byteLength,
            bytes: length === 0 ? new ArrayBuffer(0) : pngBytes,
          }
        }
        throw new Error(`unexpected ${method}`)
      })

      const upgraded = await mediaRequest(link, 'bots.workspaceRead', {
        botId: 'bot-123456',
        path: 'inbox/shot.png',
      })
      expect(upgraded).toMatchObject({
        path: 'inbox/shot.png',
        binary: true,
        workspacePath: '/Users/alice/bots/bot-123456/workspace',
        media: {
          kind: 'image',
          mimeType: 'image/png',
          size: pngBytes.byteLength,
          width: 100,
          height: 80,
          url: createdUrls[0],
        },
      })
      expect(request).toHaveBeenCalledWith('media.read', {
        projectPath: '/Users/alice/bots/bot-123456/workspace',
        path: 'inbox/shot.png',
        length: 0,
      })

      const degraded = await mediaRequest(link, 'bots.workspaceRead', {
        botId: 'bot-123456',
        path: 'inbox/missing.png',
      })
      expect(degraded).toEqual({
        path: 'inbox/missing.png',
        content: '',
        truncated: false,
        size: 16,
        binary: true,
        workspacePath: '/Users/alice/bots/bot-123456/workspace',
      })
    } finally {
      createUrlSpy.mockRestore()
      revokeUrlSpy.mockRestore()
    }
  })

  it('updates remote status immediately after renameDevice and prevents stale status overwrites (#4978)', async () => {
    stubBrowserGlobals()
    const { webApi } = await import('./api')
    const adminListeners = new Set<(event: unknown) => void>()
    const deviceId = '0123456789abcdef0123456789abcdef'
    const baseStatus = (name: string) => ({
      state: 'on' as const,
      hostName: 'Daemon',
      systemName: 'daemon-box',
      devices: [
        {
          id: deviceId,
          publicKey: 'A'.repeat(43) + '=',
          name,
          kind: 'desktop',
          platform: 'macOS 26.1',
          model: 'MacBook Pro',
          addedAt: 1,
          lastConnectedAt: 2,
          account: 'acc_1',
        },
      ],
      online: [deviceId],
      plainTextKey: true,
      direct: { state: 'off' as const },
      relay: { state: 'off' as const },
    })

    let resolveStatus: ((value: ReturnType<typeof baseStatus>) => void) | null = null
    let statusCalls = 0
    const request = vi.fn(async (method: string) => {
      if (method === 'remote.status') {
        statusCalls += 1
        if (statusCalls === 1) return baseStatus('Old Name')
        return await new Promise<ReturnType<typeof baseStatus>>((resolve) => {
          resolveStatus = resolve
        })
      }
      if (method === 'remote.renameDevice') return null
      return null
    })
    const link = {
      state: { kind: 'connecting' } as LinkState,
      request,
      send: vi.fn(),
      wake: vi.fn(),
      onState: () => () => {},
      onMessage: () => () => {},
      onAdminEvent: (listener: (event: unknown) => void) => {
        adminListeners.add(listener)
        return () => adminListeners.delete(listener)
      },
      onHostEvent: () => () => {},
      onTerminalEvent: () => () => {},
      onDeviceEvent: () => () => {},
    } as unknown as HostLink

    const api = webApi(link, fakeSettings, {
      id: 'host-daemon',
      address: null,
      known: { name: 'Daemon', deviceName: 'Old Name' },
      forget: async () => {},
      storage: null,
    })

    const observed: string[] = []
    api.remote.onChanged((status) => {
      observed.push(status.devices[0]?.name ?? '')
    })

    await api.remote.status()
    await expect(api.remote.renameDevice(deviceId, '  New Name  ')).resolves.toBeNull()
    // Immediate optimistic update before remote.status or remote.changed arrives.
    expect(observed).toEqual(['New Name'])

    // Even if an older daemon's remote.status still returns the pre-flush name, keep 'New Name'.
    resolveStatus!(baseStatus('Old Name'))
    await Promise.resolve()
    await Promise.resolve()
    expect(observed.at(-1)).toBe('New Name')

    // A later rename's remote.changed event must not be overwritten by an earlier in-flight status read.
    await expect(api.remote.renameDevice(deviceId, 'Third Name')).resolves.toBeNull()
    for (const listener of adminListeners) {
      listener({ type: 'remote.changed', status: baseStatus('Fourth Name') })
    }
    resolveStatus!(baseStatus('Third Name'))
    await Promise.resolve()
    await Promise.resolve()
    expect(observed.at(-1)).toBe('Fourth Name')
  })
})

describe('workspace navigation request boundary', () => {
  const origin = 'https://workspace.test'

  async function install(workspace = true) {
    const worker = Object.assign(new EventTarget(), { location: { origin } })
    const read = vi.fn<typeof fetch>()
    vi.stubGlobal('self', worker)
    vi.stubGlobal('__KETTU_WORKSPACE__', workspace)
    vi.stubGlobal('navigator', { onLine: true })
    vi.stubGlobal('fetch', read)
    await import('./media-worker')

    function send(overrides: Partial<Request> = {}) {
      const request = {
        url: origin + '/',
        method: 'GET',
        mode: 'navigate',
        destination: 'document',
        signal: new AbortController().signal,
        headers: new Headers(),
        ...overrides,
      }
      let response: Promise<Response> | undefined
      worker.dispatchEvent(
        Object.assign(new Event('fetch'), {
          request,
          respondWith(value: Promise<Response>) {
            response = value
          },
        }),
      )
      return { request, response }
    }
    return { read, send }
  }

  afterEach(() => {
    vi.useRealTimers()
    vi.unstubAllGlobals()
    vi.resetModules()
  })

  it('retries only the unchanged top-level workspace read after a transport failure', async () => {
    const { read, send } = await install()
    for (const options of [
      { url: origin + '/login' },
      { url: origin + '/?notice=example' },
      { url: origin + '/api/workspace' },
      { url: 'https://other.test/' },
      { method: 'POST' },
      { method: 'HEAD' },
      { destination: 'iframe' },
      { mode: 'cors' },
      { headers: new Headers({ Range: 'bytes=0-1' }) },
      { headers: new Headers({ Authorization: 'fixture' }) },
    ] satisfies Partial<Request>[]) {
      expect(send(options).response).toBeUndefined()
    }
    expect(read).not.toHaveBeenCalled()
    vi.useFakeTimers()
    const result = new Response('ok')
    read.mockRejectedValueOnce(new TypeError('network')).mockResolvedValueOnce(result)
    const { request, response } = send()
    await vi.runAllTimersAsync()
    expect(await response).toBe(result)
    expect(read.mock.calls.map(([argument]) => argument === request)).toEqual([true, true])
  })

  it('leaves other web clients alone', async () => {
    const { read, send } = await install(false)
    expect(send().response).toBeUndefined()
    expect(read).not.toHaveBeenCalled()
  })

  it('honors HTTP failures and cancellation without replaying the navigation', async () => {
    const { read, send } = await install()
    const denied = new Response(null, { status: 403 })
    read.mockResolvedValueOnce(denied)
    expect(await send().response).toBe(denied)
    const controller = new AbortController()
    read.mockRejectedValueOnce(new TypeError('network'))
    const { response } = send({ signal: controller.signal })
    controller.abort()
    await expect(response).rejects.toThrow()
    expect(read).toHaveBeenCalledTimes(2)
  })
})

describe('browser remote desktop isolation', () => {
  afterEach(() => {
    vi.clearAllMocks()
    vi.unstubAllGlobals()
    vi.resetModules()
  })

  it('guards Remote Desktop Data Lane unavailable fallback by DATA_LANE_FEATURE and reports accurate routes', async () => {
    stubBrowserGlobals()
    const { PortRequestError } = await import('@shared/port-rpc')
    const { webApi } = await import('./api')

    const makeWelcome = (features: string[]): Welcome => ({
      type: 'welcome',
      protocol: 3,
      host: { name: 'Mac', platform: 'darwin', version: '0.1.85' },
      features,
      role: 'owner',
      device: { id: 'dev-1', name: 'Browser' },
      terminal: false,
      addresses: [],
    })

    // 1. Modern host with DATA_LANE_FEATURE returning unavailable must emit error, not fallback-rpc.
    const modernFake = createFakeLink(async () => null)
    modernFake.setState({ kind: 'connected', welcome: makeWelcome([DATA_LANE_FEATURE]) })
    const modernLane = {
      routeKind: null,
      directRouteKind: 'lan-direct',
      openStream: vi.fn(async () => {
        throw new PortRequestError({ code: 'unavailable', message: 'Host data lane closed' })
      }),
    } as unknown as WebDataLane
    const modernApi = webApi(modernFake.link, fakeSettings, {
      id: 'host-1',
      address: null,
      known: { name: 'Mac', deviceName: 'Chrome' },
      forget: async () => {},
      storage: null,
      dataLane: modernLane,
    })
    const modernMessages: unknown[] = []
    modernApi.remoteDesktop.openBinaryViewer!(null).onMessage((msg) => modernMessages.push(msg))
    await vi.waitFor(() => {
      expect(modernMessages).toEqual([
        { type: 'phase', phase: 'connecting' },
        { type: 'error', error: { code: 'unavailable', message: 'Host data lane closed' } },
      ])
    })

    // 2. Disconnected link returning unavailable must emit error, not fallback-rpc.
    const offlineFake = createFakeLink(async () => null)
    offlineFake.setState({ kind: 'reconnecting', reason: null, kept: false })
    const offlineLane = {
      routeKind: null,
      directRouteKind: 'own-relay',
      openStream: vi.fn(async () => {
        throw new PortRequestError({ code: 'unavailable', message: 'Web data lane closed' })
      }),
    } as unknown as WebDataLane
    const offlineApi = webApi(offlineFake.link, fakeSettings, {
      id: 'host-1',
      address: null,
      known: { name: 'Mac', deviceName: 'Chrome' },
      forget: async () => {},
      storage: null,
      dataLane: offlineLane,
    })
    const offlineMessages: unknown[] = []
    offlineApi.remoteDesktop.openBinaryViewer!(null).onMessage((msg) => offlineMessages.push(msg))
    await vi.waitFor(() => {
      expect(offlineMessages).toEqual([
        { type: 'phase', phase: 'connecting' },
        { type: 'error', error: { code: 'unavailable', message: 'Web data lane closed' } },
      ])
    })

    // 3. Connected legacy host without DATA_LANE_FEATURE falls back with configured directRouteKind.
    for (const directRouteKind of ['lan-direct', 'own-relay', 'direct'] as const) {
      const legacyFake = createFakeLink(async () => null)
      legacyFake.setState({ kind: 'connected', welcome: makeWelcome([]) })
      const legacyLane = {
        routeKind: null,
        directRouteKind,
        openStream: vi.fn(),
      } as unknown as WebDataLane
      const legacyApi = webApi(legacyFake.link, fakeSettings, {
        id: 'host-legacy',
        address: null,
        known: { name: 'Old Mac', deviceName: 'Chrome' },
        forget: async () => {},
        storage: null,
        dataLane: legacyLane,
      })
      const legacyMessages: unknown[] = []
      legacyApi.remoteDesktop.openBinaryViewer!(null).onMessage((msg) => legacyMessages.push(msg))
      await vi.waitFor(() => {
        expect(legacyMessages).toEqual([{ type: 'fallback-rpc', routeKind: directRouteKind }])
      })
      expect(legacyLane.openStream).not.toHaveBeenCalled()
    }

    // 4. Late-connected legacy host on unavailable catch falls back with accurate directRouteKind.
    const lateFake = createFakeLink(async () => null)
    lateFake.setState({ kind: 'connecting' })
    const lateLane = {
      routeKind: null,
      directRouteKind: 'own-relay',
      openStream: vi.fn(async () => {
        lateFake.setState({ kind: 'connected', welcome: makeWelcome([]) })
        throw new PortRequestError({
          code: 'unavailable',
          message: 'Host does not support binary data lanes',
        })
      }),
    } as unknown as WebDataLane
    const lateApi = webApi(lateFake.link, fakeSettings, {
      id: 'host-legacy',
      address: null,
      known: { name: 'Old Mac', deviceName: 'Chrome' },
      forget: async () => {},
      storage: null,
      dataLane: lateLane,
    })
    const lateMessages: unknown[] = []
    lateApi.remoteDesktop.openBinaryViewer!(null).onMessage((msg) => lateMessages.push(msg))
    await vi.waitFor(() => {
      expect(lateMessages).toEqual([
        { type: 'phase', phase: 'connecting' },
        { type: 'fallback-rpc', routeKind: 'own-relay' },
      ])
    })

    // 5. Hosted official-relay-only page never falls back to RPC.
    const hostedFake = createFakeLink(async () => null)
    hostedFake.setState({ kind: 'connected', welcome: makeWelcome([]) })
    const hostedLane = {
      routeKind: null,
      directRouteKind: null,
      openStream: vi.fn(async () => {
        throw new PortRequestError({ code: 'unavailable', message: 'P2P unavailable' })
      }),
    } as unknown as WebDataLane
    const hostedApi = webApi(hostedFake.link, fakeSettings, {
      id: 'host-legacy',
      address: null,
      known: { name: 'Old Mac', deviceName: 'Chrome' },
      forget: async () => {},
      storage: null,
      dataLane: hostedLane,
      officialRelayOnly: true,
    })
    const hostedMessages: unknown[] = []
    hostedApi.remoteDesktop.openBinaryViewer!(null).onMessage((msg) => hostedMessages.push(msg))
    await vi.waitFor(() => {
      expect(hostedMessages).toEqual([
        { type: 'phase', phase: 'p2p' },
        { type: 'error', error: { code: 'unavailable', message: 'P2P unavailable' } },
      ])
    })
  })

  it('denies setup and screen RPCs over hosted links and never borrows the primary viewer for a missing peer', async () => {
    stubBrowserGlobals()
    const { webApi } = await import('./api')
    const { WebDataLane } = await import('@shared/remote/web-data-lane')
    const primary = createFakeLink(async () => null)
    const dataLane = new WebDataLane({ link: primary.link, direct: null })
    const api = webApi(primary.link, fakeSettings, {
      id: 'primary',
      address: null,
      known: { name: 'Primary', deviceName: 'Browser' },
      storage: null,
      forget: async () => {},
      officialRelayOnly: true,
      dataLane,
    })
    await expect(
      api.remoteDesktop.request('remoteDesktop.requestPermission', {
        permission: 'screenRecording',
      }),
    ).rejects.toThrow()
    await expect(api.remoteDesktop.request('remoteDesktop.open', {})).rejects.toMatchObject({
      code: 'restricted',
    })
    expect(() => api.remoteDesktop.openBinaryViewer!('unpaired')).toThrow()
    expect(primary.request).not.toHaveBeenCalled()
    dataLane.close()
  })

  it('never dials a shared workspace relay when a screen stream cannot use WebRTC', async () => {
    const { WebDataLane } = await import('@shared/remote/web-data-lane')
    const { REMOTE_DESKTOP_PLUGIN_ID } = await import('@shared/native-plugins')
    const { REMOTE_DESKTOP_CONTROL_CHANNEL } = await import('@shared/remote-desktop')
    const dataDial = vi.fn(async () => {
      throw new Error('unexpected shared relay dial')
    })
    const link = {
      dataDial,
      state: { kind: 'connected', welcome: { features: ['p2p-data'] } },
      dataCredentials: { hello: { role: 'data' } },
      openP2pDataTransport: vi.fn(async () => {
        throw new Error('P2P unavailable')
      }),
    } as unknown as HostLink
    for (const lane of [new WebDataLane({ link, direct: null }), new WebDataLane({ link })]) {
      await expect(
        lane.openStream({
          kind: 'plugin',
          pluginId: REMOTE_DESKTOP_PLUGIN_ID,
          channel: REMOTE_DESKTOP_CONTROL_CHANNEL,
        }),
      ).rejects.toMatchObject({ code: 'restricted' })
      expect(dataDial).not.toHaveBeenCalled()
      lane.close()
    }
  })
})
