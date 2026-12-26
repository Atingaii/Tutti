import assert from 'node:assert/strict'
import { Buffer } from 'node:buffer'
import { fork } from 'node:child_process'
import { once } from 'node:events'
import { mkdtemp, readFile, rm, writeFile } from 'node:fs/promises'
import { tmpdir } from 'node:os'
import { join, resolve } from 'node:path'
import { performance } from 'node:perf_hooks'
import process from 'node:process'
import { DatabaseSync } from 'node:sqlite'
import { fileURLToPath } from 'node:url'
import {
  api,
  origin,
  verifySecret,
  user,
  seedRoster,
  token,
  id,
  listen,
  close,
} from './fixture.mjs'

const { fetch, URLSearchParams, AbortSignal } = globalThis
const cases = ['roster', 'conditional', 'workspace', 'verify']
const rounds = 7
const requests = 96
const concurrency = 4
const epoch = 1700000000000

async function serve(entry, store, installer, accountExecutable, size, mode) {
  const { createAccountService } = await import(entry)
  let time = epoch
  const server = createAccountService({
    store,
    origin,
    verifySecret,
    now: () => time,
    installer,
    accountExecutable: accountExecutable || undefined,
    ...(mode === 'original' && {
      release: async () => Number(/^revision='(\d+)'$/m.exec(await readFile(installer, 'utf8'))[1]),
    }),
  })
  const db = new DatabaseSync(store)
  seedRoster(db, time, Number(size))
  db.close()
  const base = await listen(server)
  let cpu
  process.on('message', async (action) => {
    if (action === 'close') {
      await close(server)
      process.disconnect()
      return
    }
    if (action === 'tick') time += 61000
    const { user, system } = process.cpuUsage(cpu)
    cpu = process.cpuUsage()
    process.send((user + system) / 1000)
  })
  process.send(base)
}

async function run() {
  const dir = await mkdtemp(join(tmpdir(), 'tutti-polls-'))
  const servers = []
  const size = Number(process.argv[4] ?? 40)
  assert.ok(Number.isInteger(size) && size > 0 && size <= 100)
  const installer = join(dir, 'install.sh')
  const service = fileURLToPath(
    new globalThis.URL('../../tools/workspace/account-service.mjs', import.meta.url),
  )
  const modes = [['node', service, '']]
  if (process.argv[2]) modes.push(['go', service, resolve(process.argv[2])])
  if (process.argv[3]) modes.unshift(['original', resolve(process.argv[3]), ''])
  try {
    await writeFile(installer, "revision='101'\n" + '#'.repeat(15000))
    for (const [name, entry, binary] of modes) {
      const child = fork(
        fileURLToPath(import.meta.url),
        [entry, join(dir, name + '.sqlite'), installer, binary, String(size), name],
        { env: {} },
      )
      const call = async (action) => {
        child.send(action)
        return (await once(child, 'message'))[0]
      }
      servers.push({ name, child, call })
      const [base] = await once(child, 'message')
      const get = (path, headers, body) =>
        fetch(base + path, {
          signal: AbortSignal.timeout(5000),
          method: body ? 'POST' : 'GET',
          headers,
          body,
        })
      const response = await get(
        '/api/oauth/token',
        {},
        new URLSearchParams({
          grant_type: 'refresh_token',
          client_id: 'kettu-daemon',
          refresh_token: 'kwr_' + token('2/refresh'),
        }),
      )
      assert.equal(response.status, 200)
      const auth = { authorization: 'Bearer ' + (await response.json()).access_token }
      servers.at(-1).get = get
      servers.at(-1).auth = auth
    }
    for (let round = 0; round <= rounds; round++) {
      const expected = new Map()
      for (const { name, call, get, auth } of round % 2 ? servers.toReversed() : servers) {
        await call('tick')
        const relay = await get(
          '/api/v1/relay/token',
          { ...auth, 'content-type': 'application/json' },
          '{}',
        )
        assert.equal(relay.status, 200)
        const verify = {
          authorization: 'Bearer ' + (await relay.json()).token,
          'x-relay-verify-secret': verifySecret,
        }
        const daemon = { ...auth, 'x-tutti-revision': '101' }
        const browser = { ...user(2), 'x-tutti-client': 'web', 'x-tutti-version': '0.1.131' }
        for (const kind of cases) {
          const [path, headers] =
            kind === 'verify'
              ? ['/internal/verify', verify]
              : kind === 'workspace'
                ? [api, browser]
                : [api + '/roster', { ...daemon }]
          const first = await get(path, headers)
          assert.equal(first.status, 200)
          const reference = Buffer.from(await first.arrayBuffer())
          if (expected.has(kind)) assert.deepEqual(reference, expected.get(kind))
          expected.set(kind, reference)
          const json = JSON.parse(reference)
          if (kind === 'verify') assert.equal(json.familyId, id(22))
          else {
            assert.equal(json.machines.length, size)
            if (kind === 'workspace') assert.equal(json.updates[id(22)].state, 'current')
            else assert.deepEqual(json.browsers, [{ id: id(12), key: token('2/browser') }])
          }
          const tag = first.headers.get('etag')
          if (kind === 'conditional' && name !== 'original') assert.ok(tag)
          const conditional = kind === 'conditional' && tag
          if (conditional) headers['if-none-match'] = tag
          let bytes = 0
          const read = async () => {
            const res = await get(path, headers)
            assert.equal(res.status, conditional ? 304 : 200)
            const body = Buffer.from(await res.arrayBuffer())
            if (conditional) {
              assert.equal(res.headers.get('etag'), tag)
              assert.equal(body.length, 0)
            } else assert.ok(body.equals(reference))
            bytes += Number(res.headers.get('content-length') ?? 0)
          }
          await call('start')
          const cpu = process.cpuUsage()
          const start = performance.now()
          for (let n = 0; n < requests; n += concurrency)
            await Promise.all(Array.from({ length: concurrency }, read))
          const elapsedMs = performance.now() - start
          const driver = process.cpuUsage(cpu)
          const nodeMs = await call('stop')
          if (round)
            process.stdout.write(
              JSON.stringify({
                round,
                name,
                kind,
                size,
                requests,
                concurrency,
                bytes,
                elapsedMs,
                nodeMs,
                clientMs: (driver.user + driver.system) / 1000,
                errors: 0,
              }) + '\n',
            )
        }
      }
    }
  } finally {
    for (const { child } of servers)
      if (child.connected) {
        child.send('close')
        await once(child, 'exit')
      }
    await rm(dir, { recursive: true, force: true })
  }
}

if (process.send) await serve(...process.argv.slice(2))
else await run()
