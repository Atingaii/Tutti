import { mkdtemp, rm } from 'node:fs/promises'
import os from 'node:os'
import path from 'node:path'
import { afterEach, describe, expect, it } from 'vitest'
import { REMOTE_DESKTOP_PLUGIN_ID } from '@shared/native-plugins'
import { REMOTE_DESKTOP_VIDEO_CHANNEL } from '@shared/remote-desktop'
import { FakeRelays } from '@shared/remote/fake-relay'
import { generateKeyPair } from '@shared/remote/noise'
import { importRelayKey, newRelaySeed, relayHostId, TOKEN_GRACE_MS } from '@shared/remote/relay'
import { RelayHost } from '@shared/remote/relay-host'
import { workspaceRelayAddress } from '@shared/remote/workspace'
import { webSocketTransport } from '@shared/remote/websocket-transport'
import { ActivityLog } from './activity'
import { DataLaneRouter } from './data-lane'
import { DeviceStore } from './devices'
import { PairingCodes } from './pairing'
import { RemoteServer } from './server'
import { HostClient } from './client'
import { HostStore } from './hosts'
import { memoryPorts } from './testing/memory'
import { WorkspaceRelays } from './workspace-relays'

const main = 'https://workspace.test'
const edge = 'https://east.relay.sparkon.cn'
const id = '01234567-89ab-cdef-0123-456789abcdef'
const cleanup: (() => void | Promise<void>)[] = []
afterEach(async () => {
  for (const stop of cleanup.splice(0).reverse()) await stop()
})

function ticket(kind = 'edge', family = 'local', expires = Date.now() + 90_000) {
  const e = expires - TOKEN_GRACE_MS
  const claims = { k: kind, a: 'test', f: family, i: e - 90_000, e }
  return 'kr1.' + Buffer.from(JSON.stringify(claims)).toString('base64url') + '.signature'
}

async function fixture(preference = 'auto', withKey = true) {
  const relays = new FakeRelays()
  const primary = ticket('workspace')
  const token = ticket()
  for (const grant of [primary, token, 'sibling']) relays.accounts.set(grant, 'test')
  const key = await importRelayKey(await newRelaySeed())
  const sibling = await importRelayKey(await newRelaySeed())
  const relayId = await relayHostId(sibling.publicKey)
  const staticKey = await generateKeyPair()
  const hostKey = Buffer.from(staticKey.publicKey)
  const peer = { id: 'other', relayId, hostKey: hostKey.toString('base64url') }
  const route = {
    id,
    url: edge,
    name: 'East',
    priority: 1,
    online: true,
    hosts: { [relayId]: 4 },
    token,
  }
  const relay = { id: relayId, urls: [main] }
  const hosts = HostStore.workspace()
  const host = (await hosts.add(
    {
      publicKey: hostKey.toString('base64'),
      name: 'Sibling',
      account: 'test',
      clientId: peer.id,
      platform: 'linux',
      version: 'unknown',
      addresses: [],
      deviceName: 'Tutti',
      relay,
      relayRoute: 'official',
    },
    'workspace',
  ))!
  const local = await relayHostId(key.publicKey)
  const available: string[][] = []
  const edges = new WorkspaceRelays({
    key: withKey ? key : null,
    binding: { origin: main, accountId: 'test', familyId: 'local', relayId: local },
    primaryRtt: () => 200,
    available: (ids) => available.push([...ids]),
    openSocket: relays.openSocket,
    accepted: (socket) => socket.close(),
    log: () => {},
  })
  cleanup.push(() => edges.update([]))
  const update = (routes: unknown = [route], members = [peer], until = Date.now() + 20_000) =>
    edges.update(routes, { [relayId]: 170 }, members, until)
  update()
  let server: RemoteServer | undefined
  const controls = new RelayHost({
    main,
    id: relayId,
    key: sibling,
    openSocket: relays.openSocket,
    accepted: (socket, url) => {
      if (!server) return
      void webSocketTransport(socket, true).then((transport) => {
        if (url === main) setTimeout(() => server?.accept(transport, 'main-relay'), 210)
        else server?.accept(transport, 'official-relay', id)
      })
    },
    fetchInfo: relays.fetchInfo,
    changed: () => {},
    log: () => {},
  })
  controls.setPlan([
    { id: 'main', url: main },
    { id, url: edge },
  ])
  controls.start()
  controls.setToken('sibling')
  cleanup.push(() => controls.stop())
  await expect
    .poll(() => controls.legs().length === 2 && (!withKey || edges.legs()[id] !== undefined))
    .toBe(true)
  const primaryUrls: string[] = []
  const unauthorized: string[] = []
  const client = new HostClient({
    key: await generateKeyPair(),
    hosts,
    client: { kind: 'daemon', version: '1.0.0', platform: 'linux' },
    name: () => 'Local',
    account: () => 'test',
    changed: () => {},
    pairing: () => {},
    log: () => {},
    relay: {
      main,
      token: () => primary,
      workspace: () => edges,
      openSocket: (url) => {
        primaryUrls.push(workspaceRelayAddress(main, url))
        return relays.openSocket(url)
      },
      unauthorized: (value) => unauthorized.push(value),
    },
    relayPreference: preference,
    timeoutMs: 1_200,
    compareAfterMs: 50,
    networkCheckMs: null,
  })
  cleanup.push(() => client.stop())
  const open = async () => {
    const connect = client.relayRoute(relay, null, host.id)
    if (typeof connect !== 'function') throw new Error('No managed route')
    const joined = await connect(new AbortController().signal)
    joined.transport.close()
    return joined.relay
  }
  return {
    attach(sibling: RemoteServer) {
      server = sibling
    },
    staticKey,
    available,
    relays,
    primary,
    token,
    peer,
    relay,
    route,
    host,
    client,
    edges,
    primaryUrls,
    unauthorized,
    open,
    update,
  }
}

describe('managed host relay grants', () => {
  it('uses the faster authenticated sibling leg and keeps both control registrations', async () => {
    const f = await fixture()
    expect(await f.open()).toBe(edge)
    expect(f.relays.relay(edge).deviceTokens).toEqual([f.token])
    expect(f.primaryUrls).toEqual([])
    expect(f.relays.relay(edge).hosts.size).toBe(2)
    expect(f.relays.relay(main).hosts.size).toBe(1)
  })
})

describe('managed host failover', () => {
  it('refuses port services before dialing even with a legacy primary-only roster', async () => {
    const f = await fixture()
    f.update([])
    const addresses = [{ host: '192.0.2.1', port: 47821 }]
    expect(f.client.setAddresses(f.host.id, addresses)).toBe(false)
    expect(f.client.options.hosts.update(f.host.id, { addresses })?.addresses).toEqual([])
    await expect(
      f.client.openDataStream(f.host.id, { kind: 'core', service: 'forward' }),
    ).rejects.toMatchObject({ code: 'forbidden' })
    await expect(
      f.client.openDataStreamWithLane(f.host.id, { kind: 'core', service: 'ports' }),
    ).rejects.toMatchObject({ code: 'forbidden' })
    expect(f.primaryUrls).toEqual([])
    expect(f.relays.relay(edge).deviceTokens).toEqual([])
  })

  it('rechecks the grant during socket setup and never sends it after withdrawal', async () => {
    const f = await fixture()
    const pending = f.open()
    f.update([])
    expect(await pending).toBe(main)
    expect(f.relays.relay(edge).deviceTokens).toEqual([])
    expect(f.relays.relay(main).deviceTokens).toEqual([f.primary])
    expect(f.primaryUrls).toEqual([
      'wss://workspace.test/workspace/relay/v1/hosts/' + f.peer.relayId + '/connect',
    ])
  })

  it('does not reuse an old route after id, URL, sibling, membership or lease changes', async () => {
    const f = await fixture()
    const previous = f.client.regionRoutes(f.relay, f.host.id).find((path) => path.url === edge)!
    for (const route of [
      { ...f.route, id: 'f'.repeat(36) },
      { ...f.route, url: 'https://west.relay.sparkon.cn' },
      { ...f.route, hosts: { ['a'.repeat(26)]: 1 } },
      { ...f.route, token: f.primary },
      { ...f.route, token: ticket('edge', 'unrelated') },
      { ...f.route, token: ticket('edge', 'local', Date.now() - 1) },
    ]) {
      f.update([route])
      await expect(previous.route(new AbortController().signal)).rejects.toThrow()
    }
    for (const member of [
      { ...f.peer, id: 'replacement' },
      { ...f.peer, hostKey: Buffer.alloc(32, 1).toString('base64url') },
      { ...f.peer, relayId: 'b'.repeat(26) },
    ]) {
      f.update([f.route], [member])
      await expect(previous.route(new AbortController().signal)).rejects.toThrow()
    }
    f.update([f.route], [f.peer], Date.now() - 1)
    await expect(previous.route(new AbortController().signal)).rejects.toThrow()
    expect(f.relays.relay(edge).deviceTokens).toEqual([])
    expect(f.relays.relay(main).deviceTokens).toEqual([])
  })

  it('checks a changed fixed choice or removed host before sending a grant', async () => {
    const f = await fixture()
    const pending = f.open()
    f.client.setRelayPreference('fixed:main')
    expect(await pending).toBe(main)
    expect(f.relays.relay(edge).deviceTokens).toEqual([])
    const next = f.open()
    f.client.options.hosts.update(f.host.id, { removed: true })
    await expect(next).rejects.toThrow()
    expect(f.relays.relay(main).deviceTokens).toEqual([f.primary])
  })

  it('keeps authentication errors scoped to their issuing relay', async () => {
    const f = await fixture()
    for (const url of [edge, main]) {
      const server = f.relays.relay(url)
      server.mode = 'silent'
      const pending = f.open()
      const socket = server.sockets.at(-1)!
      await Promise.resolve()
      expect(socket.url).toContain('/connect')
      socket.closed(4401)
      if (url === edge) {
        expect(await pending).toBe(main)
        expect(f.unauthorized).toEqual([])
      } else {
        await expect(pending).rejects.toThrow()
        expect(f.unauthorized).toEqual([f.primary])
      }
      server.mode = 'up'
      f.client.setRelayPreference('fixed:main')
    }
  })

  it('reports new sibling legs without retriggering on polling or grant renewal', async () => {
    const f = await fixture()
    f.update()
    const token = ticket('edge', 'local', Date.now() + 74_000)
    f.relays.accounts.set(token, 'test')
    f.update([{ ...f.route, penaltyMs: 33, bulk: true, token }])
    expect(f.available).toEqual([[f.peer.relayId]])
    expect(f.client.relayRegions(f.host.id)?.find((region) => region.url === edge)).toMatchObject({
      penaltyMs: 33,
      bulk: true,
    })
    f.update([{ ...f.route, hosts: {} }])
    f.update()
    expect(f.available).toEqual([[f.peer.relayId], [f.peer.relayId]])
  })

  it('uses a renewed grant for the same endpoint while the socket opens', async () => {
    const f = await fixture()
    const renewed = ticket('edge', 'local', Date.now() + 82_000)
    f.relays.accounts.set(renewed, 'test')
    const pending = f.open()
    f.update([{ ...f.route, token: renewed }])
    expect(await pending).toBe(edge)
    expect(f.relays.relay(edge).deviceTokens).toEqual([renewed])
  })

  it('falls back from a silent edge, closes the loser and cools it down for this peer', async () => {
    const f = await fixture()
    f.relays.relay(edge).mode = 'silent'
    expect(await f.open()).toBe(main)
    expect(
      f.relays
        .relay(edge)
        .sockets.filter((s) => s.url.endsWith('/connect'))
        .map((s) => s.readyState),
    ).toEqual([3])
    f.relays.relay(edge).mode = 'up'
    expect(await f.open()).toBe(main)
    expect(f.relays.relay(main).deviceTokens).toEqual([f.primary, f.primary])
    expect(f.relays.relay(edge).deviceTokens).toEqual([])
  })

  it('honors fixed choices without substituting a different relay', async () => {
    const f = await fixture('official:main')
    expect(await f.open()).toBe(main)
    f.client.setRelayPreference('fixed:' + id)
    expect(await f.open()).toBe(edge)
    f.update([])
    await expect(f.open()).rejects.toThrow()
    expect(f.relays.relay(main).deviceTokens).toEqual([f.primary])
  })

  it('resumes a cold primary connection on a faster edge and preserves data lane restrictions', async () => {
    const f = await fixture()
    const dir = await mkdtemp(path.join(os.tmpdir(), 'tutti-workspace-relays-'))
    cleanup.push(() => rm(dir, { recursive: true, force: true }))
    const devices = DeviceStore.workspace()
    await devices.add(
      {
        publicKey: Buffer.from(f.client.options.key.publicKey).toString('base64'),
        name: 'Local',
        kind: 'daemon',
        account: 'test',
        platform: 'linux',
        model: '',
      },
      'workspace',
    )
    const dataLaneRouter = new DataLaneRouter()
    dataLaneRouter.registerCore('sync', (req) => {
      const stream = req.accept()
      stream.onData((chunk) => {
        stream.consume(chunk.byteLength)
        void stream.write(chunk)
      })
      stream.onEnd(() => void stream.end())
    })
    const server = new RemoteServer({
      staticKey: f.staticKey,
      devices,
      workspaceAccess: () => true,
      account: () => 'test',
      activity: await ActivityLog.load(dir, () => {}),
      pairing: new PairingCodes({
        hostKey: f.staticKey.publicKey,
        addresses: () => [],
        send: () => {},
      }),
      host: { name: 'Sibling', platform: 'linux', version: '1.0.0' },
      uploads: path.join(dir, 'uploads'),
      openAgentPort: async () => memoryPorts()[0],
      dataLaneRouter,
      changed: () => {},
      log: () => {},
    })
    f.attach(server)
    cleanup.push(() => server.stop('stopping'))
    const target = { kind: 'core', service: 'sync' } as const
    f.update([])
    await expect(
      f.client.openDataStream(f.host.id, target, {}, { relayPolicy: 'no-main' }),
    ).rejects.toMatchObject({ code: 'restricted' })
    f.update([{ ...f.route, bulk: true }])
    f.client.start()
    await expect
      .poll(() => f.client.hostRouteInfo(f.host.id), { timeout: 3000 })
      .toMatchObject({
        online: true,
        onOfficialRelay: true,
        routeKind: 'official-relay',
      })
    expect(server.workspaceRoutes()).toEqual({ [id]: 1 })
    const lane = await f.client.openDataStreamWithLane(
      f.host.id,
      target,
      {},
      { relayPolicy: 'no-main' },
    )
    expect(lane.lane).toMatchObject({
      viaOfficialRelay: true,
      viaMainRelay: false,
      rateLimited: false,
    })
    await expect(
      f.client.openDataStream(f.host.id, {
        kind: 'plugin',
        pluginId: REMOTE_DESKTOP_PLUGIN_ID,
        channel: REMOTE_DESKTOP_VIDEO_CHANNEL,
      }),
    ).rejects.toMatchObject({ code: 'restricted' })
    const reply = new Promise<Uint8Array>((resolve) => lane.stream.onData(resolve))
    await lane.stream.write(Uint8Array.of(1, 3, 1))
    expect(Array.from(await reply)).toEqual([1, 3, 1])
    await lane.stream.end()
    expect(f.relays.relay(edge).deviceTokens).toEqual([f.token, f.token])
    expect(f.relays.relay(main).deviceTokens).toEqual([f.primary])
  })

  it('keeps primary joins scoped to the roster even without a local relay signing key', async () => {
    const f = await fixture('auto', false)
    expect(await f.open()).toBe(main)
    f.client.setRelayPreference('fixed:' + id)
    await expect(f.open()).rejects.toThrow()
    expect(f.relays.relay(edge).hosts.size).toBe(1)
    expect(f.relays.relay(main).deviceTokens).toEqual([f.primary])
  })

  it('supports old primary-only rosters and refuses other credentials', async () => {
    const f = await fixture()
    f.update([{ ...f.route, hosts: undefined, online: undefined }])
    expect(await f.open()).toBe(main)
    f.update([{ ...f.route, token: f.primary }])
    expect(await f.open()).toBe(main)
    expect(f.relays.relay(edge).deviceTokens).toEqual([])
    expect(f.relays.relay(main).deviceTokens).toEqual([f.primary, f.primary])
  })
})
