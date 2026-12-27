import { deflateRawSync } from 'node:zlib'
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import { Channel, MAX_MESSAGE, type ChannelMessage } from './channel'
import { HandshakeDropped } from './device-channel'
import { generateKeyPair, Handshake } from './noise'
import { hello, HostLink, type LinkState, type Opened } from './link'
import { PROBE_TIMEOUT_MS } from './paths'
import { RESPONSE_STREAM_FEATURE, type Welcome } from './protocol'
import type { Transport } from './transport'

const tick = (): Promise<void> => new Promise((resolve) => setImmediate(resolve))

function makeWelcome(): Welcome {
  return {
    type: 'welcome',
    protocol: 2,
    host: { name: 'Remote', platform: 'linux', version: '1.0.0-test' },
    features: [],
    role: 'owner',
    device: { id: 'a'.repeat(32), name: 'Browser' },
    terminal: false,
    addresses: [],
  }
}

describe('HostLink stop lifecycle (#5987)', () => {
  it('settles reads still waiting for the initial connection on permanent stop', async () => {
    const link = new HostLink({
      hostKey: (await generateKeyPair()).publicKey,
      key: await generateKeyPair(),
      hello: hello({ kind: 'web', version: '1', platform: 'linux' }),
      dial: async () => {
        throw new Error('no connection')
      },
    })
    let ended: string | undefined
    void link.request('projects.list', undefined).catch((error) => {
      ended = error.code
    })
    link.stop()
    await tick()
    expect(ended).toBe('host_restarted')
  })

  it('closes and rejects a late Noise handshake completion after stop()', async () => {
    const hostKey = await generateKeyPair()
    const deviceKey = await generateKeyPair()
    const responderHandshake = await Handshake.create({
      role: 'responder',
      pattern: 'IK',
      staticKey: hostKey,
      accept: () => true,
    })

    let handshakeMsg1Arrived!: () => void
    const gotMsg1 = new Promise<void>((resolve) => {
      handshakeMsg1Arrived = resolve
    })
    let releaseHandshakeReply!: () => void
    const handshakeGate = new Promise<void>((resolve) => {
      releaseHandshakeReply = resolve
    })

    let transportCloseCalls = 0
    let deviceOnMessage: ((data: Uint8Array) => void) | null = null
    let deviceOnClose: (() => void) | null = null
    let responderChannel: Channel | null = null
    const hostReceivedMessages: unknown[] = []

    // Deliberately defer the Noise responder reply and keep the gate releasable even after close,
    // verifying HostLink does not accept a late handshake or welcome after stop().
    const deviceTransport: Transport = {
      send(frame) {
        if (!responderChannel) {
          void (async () => {
            await responderHandshake.readMessage(frame)
            const reply = await responderHandshake.writeMessage()
            const ciphers = await responderHandshake.split()
            responderChannel = new Channel(ciphers, {
              write: (out) => deviceOnMessage?.(out),
              message: (msg) => {
                if (msg.kind === 'json') {
                  hostReceivedMessages.push(msg.value)
                  if ((msg.value as { type?: string })?.type === 'hello') {
                    void responderChannel?.send({ kind: 'json', value: makeWelcome() })
                  }
                }
              },
              end: () => {},
            })
            handshakeMsg1Arrived()
            await handshakeGate
            // Deliver the late handshake response even though stop() already ran.
            deviceOnMessage?.(reply)
          })()
          return
        }
        void responderChannel.receive(frame)
      },
      onMessage(listener) {
        deviceOnMessage = listener
      },
      onClose(listener) {
        deviceOnClose = listener
      },
      close() {
        transportCloseCalls++
        // Do not fire onClose here so we test the worst-case transport whose handshake resolves late.
      },
      buffered: () => 0,
      drained: async () => {},
      pause: () => {},
      resume: () => {},
    }

    const states: LinkState['kind'][] = []
    const routes: (string | null)[] = []
    const link = new HostLink({
      dial: async () => deviceTransport,
      hostKey: hostKey.publicKey,
      key: deviceKey,
      hello: hello({ kind: 'web', version: '1.0.0-test', platform: 'linux' }),
      onRoute: (route) => routes.push(route?.key ?? null),
    })
    link.onState((state) => states.push(state.kind))

    link.start()
    await gotMsg1
    expect(link.state.kind).toBe('connecting')

    link.stop()
    const closesRightAfterStop = transportCloseCalls
    expect(closesRightAfterStop).toBeGreaterThanOrEqual(1)

    releaseHandshakeReply()

    // The late handshake must be closed immediately, never sending hello or establishing a session.
    await expect.poll(() => transportCloseCalls).toBeGreaterThan(closesRightAfterStop)
    await tick()
    expect(hostReceivedMessages).toEqual([])
    expect(link.state.kind).toBe('connecting')
    expect(link.currentRoute).toBeNull()
    expect(states).toEqual(['connecting'])
    expect(routes).toEqual([])
    expect(deviceOnClose).toBeTruthy()
  })

  it('closes and rejects a late welcome arriving after stop() during awaitWelcome', async () => {
    const hostKey = await generateKeyPair()
    const deviceKey = await generateKeyPair()
    const responderHandshake = await Handshake.create({
      role: 'responder',
      pattern: 'IK',
      staticKey: hostKey,
      accept: () => true,
    })

    let helloArrived!: () => void
    const gotHello = new Promise<void>((resolve) => {
      helloArrived = resolve
    })
    let transportCloseCalls = 0
    let deviceOnMessage: ((data: Uint8Array) => void) | null = null
    let responderChannel: Channel | null = null

    const deviceTransport: Transport = {
      send(frame) {
        if (!responderChannel) {
          void (async () => {
            await responderHandshake.readMessage(frame)
            const reply = await responderHandshake.writeMessage()
            const ciphers = await responderHandshake.split()
            responderChannel = new Channel(ciphers, {
              write: (out) => deviceOnMessage?.(out),
              message: (msg) => {
                if (msg.kind === 'json' && (msg.value as { type?: string })?.type === 'hello') {
                  helloArrived()
                }
              },
              end: () => {},
            })
            deviceOnMessage?.(reply)
          })()
          return
        }
        void responderChannel.receive(frame)
      },
      onMessage(listener) {
        deviceOnMessage = listener
      },
      onClose() {},
      close() {
        transportCloseCalls++
      },
      buffered: () => 0,
      drained: async () => {},
      pause: () => {},
      resume: () => {},
    }

    const link = new HostLink({
      dial: async () => deviceTransport,
      hostKey: hostKey.publicKey,
      key: deviceKey,
      hello: hello({ kind: 'web', version: '1.0.0-test', platform: 'linux' }),
    })

    link.start()
    await gotHello
    expect(link.state.kind).toBe('connecting')

    link.stop()
    expect(transportCloseCalls).toBeGreaterThanOrEqual(1)

    // Deliver a late welcome after stop().
    await responderChannel!.send({ kind: 'json', value: makeWelcome() })
    await tick()
    await tick()

    expect(link.state.kind).toBe('connecting')
    expect(link.currentRoute).toBeNull()
  })

  it('disposes an adopted channel if stop() is called before start()', async () => {
    const hostKey = await generateKeyPair()
    const deviceKey = await generateKeyPair()
    let channelClosed = 0
    const opened: Opened = {
      channel: {
        handshakeHash: new Uint8Array(32),
        handshakeMs: 1,
        onMessage: () => {},
        onBytes: () => {},
        closed: new Promise<void>(() => {}),
        send: async () => {},
        sendBytes: async () => {},
        buffered: () => 0,
        drained: async () => {},
        close: () => {
          channelClosed++
        },
      },
      transport: {
        send: () => {},
        onMessage: () => {},
        onClose: () => {},
        close: () => {},
        buffered: () => 0,
        drained: async () => {},
        pause: () => {},
        resume: () => {},
      },
    }

    const link = new HostLink({
      dial: async () => {
        throw new Error('Should not dial')
      },
      hostKey: hostKey.publicKey,
      key: deviceKey,
      hello: hello({ kind: 'web', version: '1.0.0-test', platform: 'linux' }),
      adopt: { opened, welcome: makeWelcome(), later: [] },
    })

    link.stop()
    link.start()
    await tick()

    expect(channelClosed).toBe(1)
    expect(link.state.kind).toBe('connecting')
    expect(link.currentRoute).toBeNull()
  })
})

describe('HostLink dial deadlines', () => {
  const stalledTransport = (): Transport => ({
    send: vi.fn(),
    buffered: () => 0,
    drained: async () => {},
    pause: () => {},
    resume: () => {},
    onMessage: () => {},
    onClose: () => {},
    close: vi.fn(),
  })

  it('retries after a stalled dial and closes its late transport', async () => {
    const stalled = Promise.withResolvers<Transport>()
    const dial = vi
      .fn<(signal?: AbortSignal) => Promise<Transport>>()
      .mockImplementationOnce(() => stalled.promise)
      .mockRejectedValue(new Error('Offline'))
    const link = new HostLink({
      hostKey: (await generateKeyPair()).publicKey,
      key: await generateKeyPair(),
      hello: hello({ kind: 'web', version: '1', platform: 'linux' }),
      retryDelay: () => 20,
      dial,
    })

    vi.useFakeTimers()
    try {
      link.start()
      await vi.advanceTimersByTimeAsync(15_000)
      expect(dial).toHaveBeenCalledTimes(1)
      expect(dial.mock.calls[0]?.[0]?.aborted).toBe(true)
      await vi.advanceTimersByTimeAsync(20)
      expect(dial).toHaveBeenCalledTimes(2)
      const transport = stalledTransport()
      stalled.resolve(transport)
      await vi.advanceTimersByTimeAsync(0)
      expect(transport.close).toHaveBeenCalledOnce()
      expect(transport.send).not.toHaveBeenCalled()
    } finally {
      link.stop()
      vi.useRealTimers()
    }
  })

  it('finishes a route comparison within the probe deadline when a dial stalls', async () => {
    const stalled = Promise.withResolvers<Transport>()
    const dial = vi.fn(() => stalled.promise)
    const leave = vi.fn()
    const current = { key: 'current', relay: true, dial: async () => stalledTransport() }
    const link = new HostLink({
      hostKey: (await generateKeyPair()).publicKey,
      key: await generateKeyPair(),
      hello: hello({ kind: 'web', version: '1', platform: 'linux' }),
      dial: current.dial,
      routes: () => [current, { key: 'candidate', relay: true, dial }],
      adopt: {
        opened: {
          transport: stalledTransport(),
          channel: {
            handshakeHash: new Uint8Array(32),
            handshakeMs: 1,
            onMessage: () => {},
            onBytes: () => {},
            closed: new Promise<void>(() => {}),
            send: async () => {},
            sendBytes: async () => {},
            buffered: () => 0,
            drained: async () => {},
            close: () => {},
          },
        },
        welcome: { ...makeWelcome(), resume: 'fixture' },
        later: [],
        route: current,
      },
    })

    vi.useFakeTimers()
    try {
      link.start()
      link.drained(current.key, leave)
      expect(dial).toHaveBeenCalledOnce()
      await vi.advanceTimersByTimeAsync(PROBE_TIMEOUT_MS)
      expect(leave).toHaveBeenCalledOnce()
      const transport = stalledTransport()
      stalled.resolve(transport)
      await vi.advanceTimersByTimeAsync(0)
      expect(transport.close).toHaveBeenCalledOnce()
      expect(transport.send).not.toHaveBeenCalled()
    } finally {
      link.stop()
      vi.useRealTimers()
    }
  })
})

describe('Workspace relay tiers', () => {
  it.each([true, false])(
    'does not infer a roster change from transport drops (managed %s)',
    async (managed) => {
      let attempts = 0
      const link = new HostLink({
        hostKey: (await generateKeyPair()).publicKey,
        key: await generateKeyPair(),
        hello: hello({ kind: 'web', version: '1.0.0-test', platform: 'linux' }),
        managedRoster: managed,
        retryDelay: () => 60_000,
        dial: async () => {
          attempts++
          throw new HandshakeDropped()
        },
      })
      try {
        link.start()
        await tick()
        link.wake()
        await tick()
        link.wake()
        await tick()
        expect(attempts).toBe(managed ? 3 : 2)
        expect(link.state.kind).toBe(managed ? 'connecting' : 'stopped')
      } finally {
        link.stop()
      }
    },
  )

  it('retries a joined workspace whose transport never answers or signals close', async () => {
    const host = await generateKeyPair()
    const key = await generateKeyPair()
    let sent!: () => void
    const wrote = new Promise<void>((resolve) => (sent = resolve))
    let attempts = 0
    let closed = false
    const link = new HostLink({
      hostKey: host.publicKey,
      key,
      hello: hello({ kind: 'web', version: '1', platform: 'linux' }),
      managedRoster: true,
      dial: async () => {
        if (++attempts > 1) throw new Error('down')
        return {
          send: () => sent(),
          onMessage: () => {},
          onClose: () => {},
          close: () => {
            closed = true
          },
          buffered: () => 0,
          drained: async () => {},
          pause: () => {},
          resume: () => {},
        }
      },
    })
    vi.useFakeTimers({ toFake: ['setTimeout', 'clearTimeout'] })
    try {
      link.start()
      await wrote
      await vi.advanceTimersByTimeAsync(9900)
      expect(closed).toBe(true)
      expect(attempts).toBeGreaterThan(1)
      expect(link.state.kind).not.toBe('stopped')
    } finally {
      link.stop()
      vi.useRealTimers()
    }
  })

  it.each(['waiting', 'hidden', 'removed'] as const)(
    'limits a stalled managed relay to one extra attempt, sharing its deadline (%s)',
    async (state) => {
      const sent = Promise.withResolvers<void>()
      const lost: string[] = []
      const attempts: number[] = []
      const closed = new Set<number>()
      let visible = true
      let authorized = true
      const dial = async (signal?: AbortSignal): Promise<Transport> => {
        const id = attempts.push(attempts.length + 1)
        if (id > 1) {
          return new Promise((_, reject) => {
            signal?.addEventListener('abort', () => {
              closed.add(id)
              reject(new Error('dial cancelled'))
            })
          })
        }
        return {
          send: () => sent.resolve(),
          buffered: () => 0,
          drained: async () => {},
          pause: () => {},
          resume: () => {},
          onMessage: () => {},
          onClose: () => {},
          close: () => void closed.add(id),
        }
      }
      const link = new HostLink({
        key: await generateKeyPair(),
        hostKey: (await generateKeyPair()).publicKey,
        hello: hello({ kind: 'web', version: '1', platform: 'linux' }),
        managedRoster: true,
        visible: () => visible,
        dial,
        routes: () => (authorized ? [{ key: 'fixed', tier: -1, relay: true, dial }] : []),
        retryDelay: () => 60_000,
        onRouteFailed: ({ key }) => lost.push(key),
      })
      vi.useFakeTimers({ toFake: ['Date', 'setTimeout', 'clearTimeout'] })
      try {
        link.start()
        await sent.promise
        await vi.advanceTimersByTimeAsync(1000)
        expect(attempts).toEqual([1])
        visible = state !== 'hidden'
        authorized = state !== 'removed'
        await vi.advanceTimersByTimeAsync(1500)
        expect(attempts).toEqual(state === 'waiting' ? [1, 2] : [1])
        expect(closed.size).toBe(0)
        await vi.advanceTimersByTimeAsync(4600)
        expect(closed).toEqual(new Set(attempts))
        expect(lost).toEqual(['fixed'])
      } finally {
        link.stop()
        vi.useRealTimers()
      }
    },
  )

  it('keeps a valid handshake on catalog additions, but drops it on removal', async () => {
    let closes = 0
    let list = ['a']
    const dial = (signal?: AbortSignal) =>
      new Promise<Transport>((_, reject) => {
        signal?.addEventListener(
          'abort',
          () => {
            closes++
            reject(new Error('aborted'))
          },
          { once: true },
        )
      })
    const link = new HostLink({
      hostKey: (await generateKeyPair()).publicKey,
      key: await generateKeyPair(),
      hello: hello({ kind: 'web', version: 'test', platform: 'linux' }),
      managedRoster: true,
      dial,
      routes: () => list.map((key) => ({ key, tier: 0, relay: true, dial })),
    })
    try {
      link.start()
      list = ['a', 'b']
      link.recheckRoutes()
      await tick()
      expect(closes).toBe(0)
      list = ['b']
      link.recheckRoutes()
      await tick()
      expect(closes).toBe(1)
    } finally {
      link.stop()
    }
  })

  it('cancels an unfinished dial when its last authorized route disappears', async () => {
    let authorized = true
    let cancelled = false
    const dial = (signal?: AbortSignal) =>
      new Promise<Transport>((_, reject) => {
        signal?.addEventListener('abort', () => {
          cancelled = true
          reject(new Error('aborted'))
        })
      })
    const link = new HostLink({
      hostKey: (await generateKeyPair()).publicKey,
      key: await generateKeyPair(),
      hello: hello({ kind: 'web', version: '1.0.0-test', platform: 'linux' }),
      dial,
      routes: () => (authorized ? [{ key: 'fixed', relay: true, tier: -1, dial }] : []),
    })
    try {
      link.start()
      authorized = false
      link.recheckRoutes()
      await tick()
      expect(cancelled).toBe(true)
    } finally {
      link.stop()
    }
  })

  it('gives the preferred tier a head start and skips it immediately on refusal', async () => {
    const hostKey = await generateKeyPair()
    const attempts: string[] = []
    let fail!: () => void
    const gate = new Promise<never>((_, reject) => {
      fail = () => reject(new Error('refused'))
    })
    const link = new HostLink({
      hostKey: hostKey.publicKey,
      key: await generateKeyPair(),
      hello: hello({ kind: 'web', version: '1.0.0-test', platform: 'linux' }),
      dial: async () => {
        throw new Error('unexpected')
      },
      routes: () =>
        [50, 10].map((tier) => ({
          key: String(tier),
          relay: true,
          tier,
          dial: async () => {
            attempts.push(String(tier))
            if (tier === 10) return gate
            throw new Error('offline')
          },
        })),
    })
    try {
      link.start()
      await tick()
      expect(attempts).toEqual(['10'])
      fail()
      await tick()
      expect(attempts).toEqual(['10', '50'])
    } finally {
      link.stop()
    }
  })
})

describe('HostLink request delivery through a reconnect', () => {
  beforeEach(() => void vi.useFakeTimers({ toFake: ['Date'] }))
  afterEach(() => void vi.useRealTimers())

  /** A host that keeps its session through drops and reads `read` requests of it. */
  async function connected(silentFirst = false) {
    const helloOn: number[] = []
    const closedDials = new Set<number>()
    const held = Promise.withResolvers<void>()
    const release = Promise.withResolvers<void>()
    let dials = 0
    const hostKey = await generateKeyPair()
    const key = await generateKeyPair()
    let requests: { id: number; method: string; params: unknown }[] = []
    let reply!: (message: ChannelMessage) => Promise<void>
    const setReply = (channel: Channel) => {
      reply = (message) => channel.send(message)
    }
    let features: string[] = []
    const cancelled: number[] = []
    let read = 0
    let drop = (): void => {}
    let open: Promise<void> = Promise.resolve()
    const retries: number[] = []
    const dial = async (): Promise<Transport> => {
      const id = ++dials
      await open
      const handshake = await Handshake.create({
        role: 'responder',
        pattern: 'IK',
        staticKey: hostKey,
        accept: () => true,
      })
      let toDevice: (data: Uint8Array) => void = () => {}
      let closed: () => void = () => {}
      let channel: Channel | null = null
      drop = () => closed()
      return {
        send(frame) {
          if (channel) return void channel.receive(frame)
          void (async () => {
            await handshake.readMessage(frame)
            const reply = await handshake.writeMessage()
            channel = new Channel(await handshake.split(), {
              write: (out) => toDevice(out),
              message: (message) => {
                if (message.kind !== 'json') return
                const value = message.value as {
                  type: string
                  resume?: unknown
                  features?: string[]
                  stream: number
                } & (typeof requests)[0]
                if (value.type === 'request') requests.push(value)
                if (value.type === 'stream.cancel') cancelled.push(value.stream)
                if (value.type !== 'hello') return
                helloOn.push(id)
                features = value.features ?? []
                const resumed = value.resume ? { resumed: { request: read } } : {}
                const welcome = { ...makeWelcome(), resume: 'token', ...resumed }
                void channel?.send({ kind: 'json', value: welcome })
              },
              end: () => {},
            })
            if (silentFirst && id === 1) {
              held.resolve()
              await release.promise
            } else setReply(channel)
            toDevice(reply)
          })()
        },
        onMessage: (listener) => void (toDevice = listener),
        onClose: (listener) => void (closed = listener),
        close: () => void closedDials.add(id),
        buffered: () => 0,
        drained: async () => {},
        pause: () => {},
        resume: () => {},
      }
    }
    const link = new HostLink({
      dial,
      ...(silentFirst
        ? {
            managedRoster: true,
            routes: () => [{ key: 'only', relay: true, tier: 0, dial }],
          }
        : {}),
      hostKey: hostKey.publicKey,
      key,
      hello: hello({ kind: 'web', version: '1.0.0-test', platform: 'linux' }),
      retryDelay: (failures) => {
        retries.push(failures)
        return 0
      },
    })
    if (silentFirst) vi.useFakeTimers({ toFake: ['Date', 'setTimeout', 'clearTimeout'] })
    link.start()
    if (silentFirst) {
      await held.promise
      await vi.advanceTimersByTimeAsync(1_900)
      vi.useRealTimers()
    }
    await expect.poll(() => link.state.kind).toBe('connected')
    const type = (data: string) => {
      const answer = link.request('terminals.input', { id: 't1', data })
      answer.catch(() => {})
      return answer
    }
    return {
      link,
      releaseFirst: release.resolve,
      helloOn,
      closedDials,
      retries,
      type,
      features: () => features,
      cancelled,
      requestId: () => requests.at(-1)?.id,
      json: (value: unknown) => reply({ kind: 'json', value }),
      bytes: (stream: number, data: Uint8Array) => reply({ kind: 'bytes', stream, data }),
      methods: () => requests.map(({ method }) => method),
      typed: () => requests.map(({ params }) => (params as { data: string }).data),
      /** The connection goes, the host having read `count` requests; returns what lets it back. */
      away: async (count: number) => {
        read = count
        requests = []
        let back = (): void => {}
        open = new Promise((resolve) => (back = resolve))
        drop()
        await expect.poll(() => link.state.kind).toBe('reconnecting')
        return async () => {
          back()
          await expect.poll(() => link.state.kind).toBe('connected')
          // Goes last, so all that went before it is there.
          void link.request('terminals.input', { id: 'end', data: 'end' }).catch(() => {})
        }
      },
    }
  }

  it('sends a single hello and write after the second managed handshake wins', async () => {
    const host = await connected(true)
    try {
      expect(host.closedDials).toEqual(new Set([1]))
      host.releaseFirst()
      void host.type('one')
      await expect.poll(host.typed).toEqual(['one'])
      await tick()
      expect(host.helloOn).toEqual([2])
      expect(host.typed()).toEqual(['one'])
      expect(host.retries).toEqual([])
    } finally {
      host.releaseFirst()
      host.link.stop()
    }
  })

  it.each([true, false])(
    'resumes the same response stream across a drop (deflated: %s)',
    async (compressed) => {
      const host = await connected()
      const { link, bytes, json, away } = host
      try {
        expect(host.features()).toContain(RESPONSE_STREAM_FEATURE)
        const result = { payload: 'reply'.repeat(20000) }
        const body = new TextEncoder().encode(JSON.stringify(result))
        const data = compressed ? deflateRawSync(body) : body
        const answer = link.request('market.community', {})
        answer.catch(() => {})
        await expect.poll(host.requestId).toBe(1)
        await json({
          type: 'response.stream',
          id: 1,
          stream: 2,
          size: data.length,
          ...(compressed ? { encoding: 'deflate' } : {}),
        })
        await bytes(2, data.subarray(0, 32))
        let heard = false
        link.onDeviceEvent(() => {
          heard = true
        })
        await json({ type: 'event', event: { type: 'device.test' } })
        await expect.poll(() => heard).toBe(true)
        const back = await away(1)
        await back()
        await bytes(2, data.subarray(32))
        await json({ type: 'stream.end', stream: 2 })
        await expect(answer).resolves.toEqual(result)
        expect(host.methods()).not.toContain('market.community')
      } finally {
        link.stop()
      }
    },
  )

  it('fails only the invalid streamed answer on malformed headers, cancellation or byte counts', async () => {
    const { link, json, bytes, requestId, cancelled } = await connected()
    try {
      const payload = new TextEncoder().encode('true')
      let id = 0
      for (const header of [
        { size: MAX_MESSAGE + 1 },
        { size: 4, encoding: 'unknown' },
        { size: 5 },
        { size: 3 },
        { size: 4, encoding: 'deflate' },
      ]) {
        const answer = link.request('market.community', {})
        const failed = expect(answer).rejects.toMatchObject({ code: 'internal' })
        const stream = 2 * ++id
        await expect.poll(requestId).toBe(id)
        await json({ type: 'response.stream', id, stream, ...header })
        await bytes(stream, payload)
        await json({ type: 'stream.end', stream })
        await failed
      }
      const controller = new AbortController()
      const answer = link.request('market.community', {}, controller.signal)
      const failed = expect(answer).rejects.toBeDefined()
      await expect.poll(requestId).toBe(++id)
      await json({ type: 'response.stream', id, stream: 20, size: 4 })
      controller.abort()
      await failed
      await expect.poll(() => cancelled).toContain(20)
      const last = link.request('settings.get', {})
      await expect.poll(requestId).toBe(++id)
      await json({ type: 'response', id, result: 'ok' })
      await expect(last).resolves.toBe('ok')
    } finally {
      link.stop()
    }
  })

  it('reports a field download that ends before the advertised byte count', async () => {
    const { link, json, bytes, requestId } = await connected()
    try {
      const answer = link.request('artifacts.file', {})
      const result = answer.catch((error: unknown) => error)
      await expect.poll(requestId).toBe(1)
      await json({ type: 'response', id: 1, result: { bytes: { $stream: 2, size: 4 } } })
      await bytes(2, Uint8Array.of(1, 2))
      await json({ type: 'stream.end', stream: 2 })
      expect(await result).toMatchObject({ code: 'internal' })

      const next = link.request('file.archive', { paths: ['example'] })
      await expect.poll(requestId).toBe(2)
      await json({ type: 'response', id: 2, result: { bytes: { $stream: 4 } } })
      await bytes(4, Uint8Array.of(3, 4))
      await json({ type: 'stream.end', stream: 4 })
      await expect(next).resolves.toEqual({ bytes: Uint8Array.of(3, 4).buffer })
    } finally {
      link.stop()
    }
  })

  it('releases a field download after the host stops sending bytes', async () => {
    const { link, json, requestId, cancelled } = await connected()
    try {
      let error: unknown
      void link.request('artifacts.file', {}).catch((reason: unknown) => {
        error = reason
      })
      await expect.poll(requestId).toBe(1)
      vi.useRealTimers()
      vi.useFakeTimers({ toFake: ['Date', 'setTimeout', 'clearTimeout'] })
      const registered = Promise.withResolvers<void>()
      link.onDeviceEvent(() => registered.resolve())
      await json({ type: 'response', id: 1, result: { bytes: { $stream: 2, size: 2 } } })
      await json({ type: 'event', event: { type: 'device.test' } })
      await registered.promise
      await vi.advanceTimersByTimeAsync(120_000)
      expect(error).toMatchObject({ code: 'timeout' })
      vi.useRealTimers()
      await expect.poll(() => cancelled).toEqual([2])
    } finally {
      link.stop()
    }
  })

  it('sends it after a short drop', async () => {
    const { link, type, typed, away } = await connected()
    const back = await away(0)
    void type('ls\r')
    vi.advanceTimersByTime(1_000)
    await back()
    await expect.poll(typed).toEqual(['ls\r', 'end'])
    link.stop()
  })

  it('sends input from a connected listener only once when resuming', async () => {
    const { link, type, typed, away } = await connected()
    try {
      const back = await away(0)
      link.onState((state) => {
        if (state.kind === 'connected') void type('pwd\r')
      })
      await back()
      await expect.poll(typed).toEqual(['pwd\r', 'end'])
    } finally {
      link.stop()
    }
  })

  it('backs off across short-lived connections until one stays up', async () => {
    const { link, away, retries } = await connected()
    try {
      const reconnect = async () => {
        const back = await away(0)
        await back()
      }
      await reconnect()
      await reconnect()
      vi.advanceTimersByTime(60_000)
      await reconnect()
      expect(retries).toEqual([1, 2, 1])
    } finally {
      link.stop()
    }
  })

  it('rejects settings edits during a gap before they can reach a resumed session', async () => {
    const { link, away, methods } = await connected()
    try {
      const back = await away(0)
      const edits = Promise.allSettled([
        link.request('settings.update', { patch: { remote: { discoverable: true } } }),
        link.request('workflows.setSettings', { suggest: true }),
      ])
      await back()
      await expect.poll(methods).toEqual(['terminals.input'])
      expect(await edits).toMatchObject([
        { status: 'rejected', reason: { code: 'unavailable' } },
        { status: 'rejected', reason: { code: 'unavailable' } },
      ])
    } finally {
      link.stop()
    }
  })

  it('never sends it late, whether it had gone unread or not at all', async () => {
    const { link, type, typed, away } = await connected()
    const unread = type('echo ')
    await expect.poll(typed).toEqual(['echo '])
    const back = await away(0)
    const waiting = type('old\r')
    vi.advanceTimersByTime(3_000)
    void type('rm notes\r')
    await back()
    await expect.poll(typed).toEqual(['end'])
    await expect(unread).rejects.toMatchObject({ code: 'unavailable' })
    await expect(waiting).rejects.toMatchObject({ code: 'unavailable' })
    link.stop()
  })
})
