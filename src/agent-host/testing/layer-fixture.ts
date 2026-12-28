import assert from 'node:assert/strict'
import { execFile } from 'node:child_process'
import { lstat, mkdtemp, readdir, readFile, readlink, realpath, rm } from 'node:fs/promises'
import { tmpdir } from 'node:os'
import { isAbsolute, join } from 'node:path'
import { setTimeout as wait } from 'node:timers/promises'
import { promisify } from 'node:util'

function absent(error: NodeJS.ErrnoException) {
  if (error.code === 'ENOENT') return null
  throw error
}

async function closedWorkers(data: string) {
  // Each group starts with a fresh home. Check the worker log before deleting its only copy.
  const path = join(data, 'layerfs', 'home', 'log', 'worker-close.jsonl')
  const log = await readFile(path, 'utf8').catch(absent)
  if (!log?.endsWith('\n')) return
  const generations = new Set<string>()
  for (const line of log.trimEnd().split('\n')) {
    const row: Record<string, unknown> = JSON.parse(line)
    assert.equal(row.store, 'tutti')
    assert.equal(row.closed, true)
    assert.equal(row.wal_remaining, false)
    assert(typeof row.generation === 'string' && row.generation.length > 0)
    assert(!generations.has(row.generation), 'Repeated LayerFS worker generation')
    generations.add(row.generation)
  }
  return generations.size
}

async function emptyJournal(store: string) {
  const wal = await lstat(join(store, 'store.sqlite-wal')).catch(absent)
  assert(!wal || wal.isFile(), 'Invalid LayerFS journal')
  return !wal || wal.size === 0
}

async function checkStore(data: string) {
  // A close report describes one instant. Check the final files independently.
  const store = join(data, 'layerfs', 'home', 'store', 'tutti')
  assert(await emptyJournal(store), 'LayerFS journal remains after shutdown')
  const leases = await readdir(join(store, 'open')).catch(absent)
  assert(!leases?.length, 'LayerFS store is still held')
}

async function mounted(data: string) {
  const mounts = await readFile('/proc/self/mountinfo', 'utf8')
  const escaped = data.replace(
    /[ \t\n\\]/g,
    (c) => '\\' + c.charCodeAt(0).toString(8).padStart(3, '0'),
  )
  return mounts.includes(escaped + '/') || mounts.includes(' ' + escaped + ' ')
}

// Only the fresh directory allocated here can run maintenance. All timing and
// disk samples end before this cleanup. Never run it in a user's LayerFS home.
export async function createLayerFixture(prefix: string, mode: 'mounted' | 'files' = 'mounted') {
  assert(/^l[a-z]-$/.test(prefix))
  const data = await realpath(await mkdtemp(join(tmpdir(), prefix)))
  const root = join(data, 'layerfs')
  const views = join(root, 'views')
  const home = join(root, 'home')
  const store = join(home, 'store', 'tutti')
  const binary = process.env.TUTTI_TEST_LAYERFS_BIN
  async function cli(...args: string[]) {
    assert(binary && isAbsolute(binary))
    const { stdout } = await promisify(execFile)(binary, [...args, '--json', '--detail'], {
      cwd: root,
      env: {
        HOME: data,
        PATH: '/usr/bin:/bin',
        LAYERFS_ROOT: root,
        LAYERFS_CALLER: 'tutti-fixture',
      },
      timeout: 30_000,
    })
    return JSON.parse(stdout) as Record<string, unknown>
  }
  async function dispose() {
    if ((await readdir(views).catch(() => ['unknown'])).length || (await mounted(data))) return
    const stats = await lstat(data)
    assert(stats.isDirectory() && stats.uid === process.getuid?.() && !(stats.mode & 0o077))
    assert.equal(await realpath(store), store)
    assert((await lstat(join(store, 'store.sqlite'))).isFile())
    const current = await cli('home', 'get')
    assert(current.home === home && current.state === 'ready' && current.version === '2.0.1')
    const info = await cli('store', 'get', 'tutti')
    assert(info.store === 'tutti' && info.machine === 'linux-host' && info.engine === 'sqlite')
    const list = await cli('workspace', 'list')
    assert.deepEqual(list.items, [])
    assert.deepEqual(list.not_listed, [])
    assert.equal(list.next_cursor, null)
    const sandboxes = await cli('sandbox', 'list')
    assert.equal(sandboxes.next_cursor, null)
    if (mode === 'files') {
      // Direct file commits never mount a workspace or create a host sandbox.
      assert.deepEqual(sandboxes.items, [])
    } else {
      assert(Array.isArray(sandboxes.items) && sandboxes.items.length === 1)
      const host: Record<string, unknown> = sandboxes.items[0]
      assert(host.sandbox === 'host' && host.machine === 'linux-host' && host.state === 'ready')
      assert.equal(host.workspaces_not_listed, false)
      assert.deepEqual(host.workspaces, [])
    }
    // In 2.0.1 the cache reaper can win the idle drain and omit its JSON receipt.
    // Ask for a maintenance handoff while the worker still holds the store.
    const start = Date.now()
    while (!(await emptyJournal(store))) {
      assert(Date.now() - start < 10_000, 'LayerFS journal did not settle after unmount')
      await wait(100)
    }
    assert(!(await mounted(data)) && !(await readdir(views)).length)
    const workers = new Set<string>()
    await fixtureRunning(data, workers)
    assert(workers.size, 'Could not identify the isolated LayerFS store worker')
    const result = await cli('store', 'compact', 'tutti')
    assert.equal(result.store, 'tutti')
    return removeFixture(data, views, workers)
  }
  return { data, dispose }
}

async function fixtureRunning(data: string, workers: Set<string>) {
  const { stdout } = await promisify(execFile)('ps', [
    '-u',
    String(process.getuid?.()),
    '-ww',
    '-o',
    'pid=,comm=,args=',
  ])
  let running = false
  for (const line of stdout.split('\n')) {
    const match = /^\s*(\d+)\s+(\S+)\s+(.+)$/.exec(line)
    if (!match) continue
    const [, pid, name, args] = match
    if (workers.has(pid) || (/^layerfs(?:-daemon)?$/.test(name) && args.includes(data + '/'))) {
      running = true
    } else if (/^\/proc\/self\/exe worker --host(?:\s|$)/.test(args)) {
      // The CLI re-execs /proc/self/exe without the home in argv. Identify
      // this fixture's worker by its stderr, then wait even after it closes it.
      const stderr = await readlink(`/proc/${pid}/fd/2`).catch(absent)
      if (stderr === join(data, 'layerfs', 'home', 'log', 'worker.log')) {
        workers.add(pid)
        running = true
      }
    }
  }
  return running
}

export async function removeFixture(data: string, views: string, workers = new Set<string>()) {
  if ((await readdir(views).catch(() => ['unknown'])).length) return
  const started = Date.now()
  while (Date.now() - started < 160_000) {
    // The store worker can finish *after* the mount daemon exits. Wait for its
    // own acknowledgement before checking the last process and mount handles.
    const verified = await closedWorkers(data)
    if (!verified) {
      await wait(1000)
      continue
    }
    if (!(await fixtureRunning(data, workers))) {
      if ((await mounted(data)) || (await readdir(views)).length) return
      await checkStore(data)
      assert.equal(await closedWorkers(data), verified, 'LayerFS shutdown evidence changed')
      await rm(data, { recursive: true, force: true })
      return verified
    }
    await wait(1000)
  }
  throw new Error('Could not confirm a clean shutdown of the isolated LayerFS store and daemon.')
}
