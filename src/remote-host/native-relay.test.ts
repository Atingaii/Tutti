import { once } from 'node:events'
import { mkdtemp, rm, writeFile } from 'node:fs/promises'
import type { AddressInfo } from 'node:net'
import os from 'node:os'
import path from 'node:path'
import { WebSocketServer } from 'ws'
import { afterEach, describe, expect, it } from 'vitest'
import { ControlPool, requiresNodeTransport } from './native-relay'

const cleanup: (() => Promise<unknown> | void)[] = []
afterEach(async () => {
  for (const remove of cleanup.splice(0).reverse()) await remove()
})

async function setup(script?: string) {
  const dir = await mkdtemp(path.join(os.tmpdir(), 'tutti-control-'))
  cleanup.push(() => rm(dir, { recursive: true, force: true }))
  const file = path.join(dir, 'native')
  if (script) await writeFile(file, '#!' + process.execPath + '\n' + script, { mode: 0o700 })
  const server = new WebSocketServer({ host: '127.0.0.1', port: 0 })
  let connections = 0
  server.on('connection', (socket) => {
    connections++
    socket.on('message', (value) => socket.send(String(value)))
  })
  await once(server, 'listening')
  const url = 'ws://127.0.0.1:' + (server.address() as AddressInfo).port
  cleanup.push(async () => {
    for (const client of server.clients) client.terminate()
    await new Promise<void>((resolve) => server.close(() => resolve()))
  })
  const pool = new ControlPool(file)
  cleanup.push(() => pool.stop())
  return { pool, url, connections: () => connections }
}

describe.runIf(process.platform === 'linux')('managed control channel', () => {
  it('uses the control worker with the installed service defaults and no proxy', () => {
    const service = { NODE_USE_ENV_PROXY: '1', NODE_USE_SYSTEM_CA: '1' }
    expect(requiresNodeTransport(service)).toBe(false)
    expect(requiresNodeTransport({ ...service, NO_PROXY: 'localhost', https_proxy: '' })).toBe(
      false,
    )
  })

  it('preserves Node proxy and trust settings for every managed control socket', () => {
    for (const name of [
      'HTTP_PROXY',
      'HTTPS_PROXY',
      'ALL_PROXY',
      'http_proxy',
      'https_proxy',
      'all_proxy',
    ]) {
      const proxy = { [name]: 'http://proxy.test:3128' }
      expect(requiresNodeTransport({ NODE_USE_ENV_PROXY: '1', ...proxy })).toBe(true)
      expect(requiresNodeTransport(proxy)).toBe(true)
    }
    expect(requiresNodeTransport({ NODE_EXTRA_CA_CERTS: '/certs/custom.pem' })).toBe(true)
    expect(requiresNodeTransport({ SSL_CERT_DIR: '/certs' })).toBe(true)
  })

  it.each([undefined, 'console.log("invalid")'])(
    'falls back only before a connection is opened (%s)',
    async (script) => {
      const { pool, url, connections } = await setup(script)
      const socket = pool.open(url)
      const reply = new Promise((resolve) =>
        socket.addEventListener('message', (event) => resolve(event.data)),
      )
      socket.addEventListener('open', () => socket.send('hello'))
      expect(await reply).toBe('hello')
      expect(connections()).toBe(1)
      socket.close(1000)
    },
  )

  it('does not replay data on a new socket when a running worker exits', async () => {
    const { pool, url, connections } = await setup(`
      process.stdin.once('data',chunk=>{
        const {id}=JSON.parse(chunk)
        console.log(JSON.stringify({id,kind:'open'}))
        process.stdin.once('data',()=>process.exit(1))
      })
    `)
    const first = pool.open(url)
    first.addEventListener('open', () => first.send('once'))
    const code = await new Promise((resolve) =>
      first.addEventListener('close', (event) => resolve(event.code)),
    )
    expect(code).toBe(1006)
    expect(connections()).toBe(0)
    const next = pool.open(url)
    await new Promise<void>((resolve) => next.addEventListener('open', () => resolve()))
    expect(connections()).toBe(1)
    next.close(1000)
  })

  it('retires the socket on refusal and never tries a second transport', async () => {
    const { pool, url, connections } = await setup(`
      process.stdin.once('data',chunk=>{
        const {id}=JSON.parse(chunk)
        console.log(JSON.stringify({id,kind:'open'}))
        console.log(JSON.stringify({id,kind:'closed',code:4401}))
        console.log(JSON.stringify({id,kind:'message',data:'stale'}))
      })
    `)
    const first = pool.open(url)
    let delivered = 0
    first.addEventListener('message', () => delivered++)
    const code = await new Promise((resolve) =>
      first.addEventListener('close', (event) => resolve(event.code)),
    )
    expect(code).toBe(4401)
    expect(delivered).toBe(0)
    expect(connections()).toBe(0)
  })
})
