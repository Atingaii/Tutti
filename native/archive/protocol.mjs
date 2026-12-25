import { Buffer } from 'node:buffer'
import { join } from 'node:path'
import { performance } from 'node:perf_hooks'
import { starts } from './reader.mjs'
import { hello, HostLink } from '@shared/remote/link'
import { generateKeyPair } from '@shared/remote/noise'
import { ActivityLog } from '../../src/remote-host/activity'
import { HostClient } from '../../src/remote-host/client'
import { DataLaneRouter } from '../../src/remote-host/data-lane'
import { DeviceStore } from '../../src/remote-host/devices'
import {
  HostFileTransferService,
  pullRemoteArchiveToPath,
  pullRemoteFileToPath,
  pushLocalFileToRemote,
} from '../../src/remote-host/file-transfer'
import { HostStore } from '../../src/remote-host/hosts'
import { installNodeRemoteRuntime } from '../../src/remote-host/node-channel'
import { PairingCodes } from '../../src/remote-host/pairing'
import { RemoteServer } from '../../src/remote-host/server'
import { memoryPorts, memoryTransports } from '../../src/remote-host/testing/memory'
import { collectZipEntries, streamZipEntries } from '../../src/remote-host/zip-stream'

const encoded = (key) => Buffer.from(key.publicKey).toString('base64')
const noop = () => {}

export async function connect(dir, projectPath, name) {
  installNodeRemoteRuntime()
  const host = { name: 'Host', platform: 'linux', version: '1.0.0' }
  const addresses = [{ host: '127.0.0.1', port: 47823 }]
  const devices = await DeviceStore.load(dir, noop)
  const activity = await ActivityLog.load(dir, noop)
  const hosts = await HostStore.load(join(dir, 'client'), noop)
  const hostKey = await generateKeyPair()
  const desktopKey = await generateKeyPair()
  const webKey = await generateKeyPair()
  for (const [key, kind] of [
    [desktopKey, 'desktop'],
    [webKey, 'web'],
  ]) {
    await devices.add({
      publicKey: encoded(key),
      name: kind,
      kind,
      platform: 'linux',
      model: 'test',
    })
  }
  const pairing = new PairingCodes({
    hostKey: hostKey.publicKey,
    addresses: () => addresses,
    send: noop,
  })
  const router = new DataLaneRouter()
  new HostFileTransferService({
    getInboxConfig: () => ({ dir, requireConfirm: false, minFreeBytes: 0 }),
  }).register(router)
  const server = new RemoteServer({
    staticKey: hostKey,
    devices,
    activity,
    pairing,
    host,
    uploads: join(dir, 'uploads'),
    openAgentPort: async () => memoryPorts()[0],
    dataLaneRouter: router,
    changed: noop,
    log: noop,
  })
  let frames = 0
  const dial = async () => {
    const [a, b] = memoryTransports()
    for (const transport of [a, b]) {
      const send = transport.send
      transport.send = (message) => {
        frames++
        send(message)
      }
    }
    server.accept(b, 'direct')
    return a
  }
  const { id } = await hosts.add({
    ...host,
    publicKey: encoded(hostKey),
    addresses,
    deviceName: 'desktop',
  })
  const desktop = new HostClient({
    key: desktopKey,
    hosts,
    client: { kind: 'desktop', version: host.version, platform: 'linux' },
    name: () => 'desktop',
    changed: noop,
    pairing: noop,
    log: noop,
    networkCheckMs: null,
    connect: dial,
  })
  const open = desktop.openDataStream.bind(desktop)
  const web = new HostLink({
    hostKey: hostKey.publicKey,
    key: webKey,
    hello: hello({ kind: 'web', version: host.version, platform: 'linux' }),
    dial,
  })
  web.start()
  const paths = ['sample']
  const destPath = join(dir, 'output')
  const entries = await collectZipEntries([
    { fsPath: join(projectPath, 'sample'), archiveName: 'sample' },
  ])
  return {
    entries,
    dir,
    destPath,
    open,
    id,
    web,
    frames: () => frames,
    starts: () => starts,
    async close() {
      web.stop()
      await desktop.stop()
      await server.stop('stopping')
    },
    stream: streamZipEntries,
    cancelDownload: (controller) =>
      pullRemoteArchiveToPath(
        open,
        id,
        { projectPath, paths, destPath },
        {
          signal: controller.signal,
          onProgress: (p) => {
            if (p.bytesReceived > 1024) controller.abort()
          },
        },
      ),
    cases: {
      zip: async () => Buffer.concat(await Array.fromAsync(streamZipEntries(entries))),
      webZip: async () => web.request('file.archive', { projectPath, paths }),
      desktopZip: async () => pullRemoteArchiveToPath(open, id, { projectPath, paths, destPath }),
      desktopFile: async () =>
        pullRemoteFileToPath(open, id, { projectPath, path: name, destPath }),
      desktopPush: async () => {
        const start = performance.now()
        let beforeOpenMs
        const result = await pushLocalFileToRemote(
          (...args) => {
            beforeOpenMs = performance.now() - start
            return open(...args)
          },
          id,
          {
            localPath: join(projectPath, name),
            targetDir: dir,
            filename: 'output',
            overwrite: 'replace',
          },
        )
        return { ...result, beforeOpenMs }
      },
    },
  }
}
