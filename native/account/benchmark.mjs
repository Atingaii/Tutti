import assert from 'node:assert/strict'
import { Buffer } from 'node:buffer'
import { fork } from 'node:child_process'
import { once } from 'node:events'
import { mkdtemp, rm } from 'node:fs/promises'
import { createServer } from 'node:http'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { performance, monitorEventLoopDelay } from 'node:perf_hooks'
import process from 'node:process'
import { DatabaseSync } from 'node:sqlite'
import { fileURLToPath } from 'node:url'
import {
  directory,
  market,
  origin,
  verifySecret,
  seed,
  listen,
  close,
  user,
  testWorker,
} from './fixture.mjs'

const { fetch, AbortSignal } = globalThis
const start = 1_000_000
const pageSize = 250
const pages = 4
const concurrency = 4
const hits = 32
const rounds = 7

async function serve(module, store, site, worker) {
  const { createAccountService } = await import(module)
  let time = start
  const config = worker
    ? { marketExecutable: worker }
    : {
        marketRequest: (url, options) => fetch(site + url.pathname + url.search, options),
      }
  const server = createAccountService({ origin, store, verifySecret, now: () => time, ...config })
  const base = await listen(server)
  const db = new DatabaseSync(store)
  seed(db, time)
  db.close()
  const lag = monitorEventLoopDelay({ resolution: 1 })
  lag.enable()
  let cpu
  process.on('message', async (action) => {
    if (action === 'close') {
      await close(server)
      process.disconnect()
      return
    }
    if (action === 'refresh') time += 60_000
    const used = process.cpuUsage(cpu)
    cpu = process.cpuUsage()
    process.send({ time, cpu: (used.user + used.system) / 1000, lag: lag.max / 1e6 })
    lag.reset()
  })
  process.send({ base })
}

async function measure() {
  const rows = Array.from({ length: pages * pageSize }, (_, i) => ({
    id: 'listing-' + i,
    name: 'Workspace theme ' + i,
    description: 'Colors and typography. '.repeat(8),
    kind: 'theme',
    version: '1.0.0',
    visibility: 'public',
    official: i % 2 === 0,
    handle: 'publisher',
    tags: ['theme', 'colors'],
    theme: { modes: ['light', 'dark'] },
    installs: i,
    locales: { en: { title: 'Theme ' + i }, 'zh-CN': { title: '主题 ' + i } },
    secret: 'omitted',
  }))
  const payloads = Array.from({ length: pages }, (_, page) =>
    Buffer.from(
      JSON.stringify({
        items: rows.slice(page * pageSize, (page + 1) * pageSize),
        next: page + 1 < pages ? String(page + 1) : null,
        total: rows.length,
      }),
    ),
  )
  const expected = rows.map((row) => ({
    slug: '',
    category: null,
    tags: row.tags,
    modes: row.theme.modes,
    installs: row.installs,
    updatedAt: '',
    locales: row.locales,
    id: row.id,
    name: row.name,
    description: row.description,
    kind: row.kind,
    version: row.version,
    official: row.official,
    handle: row.handle,
    visibility: 'public',
  }))
  let requests = 0
  const site = createServer((req, res) => {
    const page = requests++ % pages
    assert.equal(req.url, directory + (page ? '?cursor=' + page : ''))
    res.setHeader('content-type', 'application/json')
    res.end(payloads[page])
  })
  const dir = await mkdtemp(join(tmpdir(), 'tutti-market-bench-'))
  const servers = []
  try {
    const upstream = await listen(site)
    const binary = await testWorker(dir, site.address().port, process.argv[2])
    const module = fileURLToPath(
      new globalThis.URL('../../tools/workspace/account-service.mjs', import.meta.url),
    )
    const configs = [
      ['node', module],
      ['go', module, binary],
    ]
    if (process.argv[3]) configs.unshift(['baseline', process.argv[3]])
    for (const [name, entry, worker = ''] of configs) {
      const child = fork(
        fileURLToPath(import.meta.url),
        [entry, join(dir, name + '.sqlite'), upstream, worker],
        { env: {} },
      )
      const call = async (action) => {
        child.send(action)
        const [result] = await once(child, 'message')
        return result
      }
      servers.push({ name, child, call })
      const [{ base }] = await once(child, 'message')
      servers.at(-1).url = base + market
    }
    for (let i = 0; i <= rounds; i++) {
      for (const { name, url, call } of i % 2 ? servers.toReversed() : servers) {
        const { time } = await call('refresh')
        const correct = Buffer.from(
          JSON.stringify({ items: expected, checkedAt: time, stale: false }),
        )
        const read = async () => {
          const res = await fetch(url, {
            signal: AbortSignal.timeout(10_000),
            method: 'POST',
            headers: { origin, ...user(2), 'content-type': 'application/json' },
            body: '{}',
          })
          assert.equal(res.status, 200)
          assert.ok(
            correct.equals(Buffer.from(await res.arrayBuffer())),
            'unexpected snapshot bytes',
          )
        }
        const before = requests
        let startAt = performance.now()
        await read()
        const miss = performance.now() - startAt
        assert.equal(requests - before, pages)
        const refresh = await call('hits')
        const cpu = process.cpuUsage()
        startAt = performance.now()
        for (let n = 0; n < hits; n += concurrency) {
          await Promise.all(Array.from({ length: concurrency }, read))
        }
        const warm = performance.now() - startAt
        const driver = process.cpuUsage(cpu)
        const cached = await call('done')
        assert.equal(requests - before, pages)
        if (i)
          process.stdout.write(
            JSON.stringify({
              name,
              round: i,
              items: expected.length,
              bytes: correct.length,
              pages,
              hits,
              concurrency,
              refreshMs: miss,
              refreshNodeCpuMs: refresh.cpu,
              refreshLoopMaxMs: refresh.lag,
              hitsMs: warm,
              hitsNodeCpuMs: cached.cpu,
              hitsLoopMaxMs: cached.lag,
              hitsClientCpuMs: (driver.user + driver.system) / 1000,
              errors: 0,
            }) + '\n',
          )
      }
    }
  } finally {
    for (const { child } of servers) {
      if (child.connected) {
        child.send('close')
        await once(child, 'exit')
      }
    }
    await close(site)
    await rm(dir, { recursive: true, force: true })
  }
}

if (process.send) await serve(...process.argv.slice(2))
else await measure()
