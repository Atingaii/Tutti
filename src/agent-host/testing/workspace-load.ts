// Linux only. The opt-in test creates every input in its own disposable filesystem tree.
import { execFile } from 'node:child_process'
import { createHash } from 'node:crypto'
import { copyFile, mkdir, readFile, readdir, stat, writeFile } from 'node:fs/promises'
import { join } from 'node:path'
import { promisify } from 'node:util'
import assert from 'node:assert/strict'

const command = promisify(execFile)
const length = 2048
const width = 32
const src = (i: number) => `include/group-${Math.floor(i / width)}/data-${i}.h`
const sum = (bytes: string | Buffer) => createHash('sha256').update(bytes).digest('hex')
const clock = () => performance.now()
export const round = (n: number) => Math.round(n * 100) / 100
export const elapsed = (start: number) => round(clock() - start)

async function run(cwd: string, program: string, ...args: string[]) {
  const result = await command(program, args, {
    cwd,
    env: {
      PATH: process.env.PATH,
      HOME: process.env.HOME,
      LC_ALL: 'C',
      GIT_CONFIG_NOSYSTEM: '1',
      GIT_CONFIG_GLOBAL: '/dev/null',
      GIT_TERMINAL_PROMPT: '0',
      GIT_OPTIONAL_LOCKS: '0',
      GIT_AUTHOR_DATE: '2025-01-01T00:00:00Z',
      GIT_COMMITTER_DATE: '2025-01-01T00:00:00Z',
    },
    timeout: 120_000,
    maxBuffer: 4 * 1024 * 1024,
  })
  return result.stdout.trim()
}

export const git = (cwd: string, ...args: string[]) =>
  run(cwd, 'git', '-c', 'user.name=Fixture', '-c', 'user.email=bench@example.invalid', ...args)
export const setup = 'test -s libsample.o'
const dependency = (cwd: string) => run(cwd, 'cc', '-O1', '-c', 'libsample.c', '-o', 'libsample.o')

async function walk(cwd: string) {
  const hash = createHash('sha256')
  for (let i = 0; i < length; i += width) {
    const files = await Promise.all(
      Array.from({ length: width }, (_, j) => readFile(join(cwd, src(i + j)))),
    )
    for (const file of files) hash.update(file)
  }
  return hash.digest('hex')
}

function main(add: number) {
  return `#include <stdio.h>
#include "include/group-0/data-1.h"
extern int answer(int);
int main(void) { printf("%d\\n",answer(BENCH_1)+${add}); return 0; }
`
}

export async function makeSource(project: string, cached: boolean) {
  await mkdir(project)
  await git(project, 'init', '--template=', '--object-format=sha1', '-b', 'main')
  await writeFile(join(project, '.gitignore'), '*.o\ncheck\nlocal-*\n')
  await writeFile(join(project, 'main.c'), main(0))
  const funcs = Array.from({ length: 256 }, (_, i) => `int f_${i}(int a) {return ${i}+a;}`)
  await writeFile(
    join(project, 'libsample.c'),
    funcs.join('\n') + '\nint answer(int a) {return f_41(a);}\n',
  )
  for (let i = 0; i < length; i += width) {
    await mkdir(join(project, 'include', 'group-' + i / width), { recursive: true })
    await Promise.all(
      Array.from({ length: width }, (_, j) => {
        const n = i + j
        const words = Array.from({ length: 12 }, (_, k) => sum(`fixture:${n}:${k}`))
        return writeFile(
          join(project, src(n)),
          `#define BENCH_${n} ${n}\n/* ${words.join(' ')} */\n`,
        )
      }),
    )
  }
  // Eight independent, reproducible 1 MiB input assets, in addition to the header tree.
  const digest = createHash('sha256')
  for (let i = 0; i < 8; i++) {
    const bytes = createHash('shake256', { outputLength: 1024 * 1024 })
      .update('fixture-' + i)
      .digest()
    digest.update(bytes)
    await writeFile(join(project, 'asset-' + i + '.bin'), bytes)
  }
  await git(project, 'add', '.')
  await git(project, 'commit', '-m', 'baseline')
  const base = await git(project, 'rev-parse', 'HEAD')
  const start = clock()
  if (cached) await dependency(project)
  const cacheMs = cached ? elapsed(start) : 0
  const object = cached ? await readFile(join(project, 'libsample.o')) : null
  await writeFile(join(project, 'local-private'), 'Not a build input.\n')
  const objects = await disk(join(project, '.git', 'objects'))
  return {
    base,
    smallFiles: length,
    assets: digest.digest('hex'),
    headers: await walk(project),
    cacheMs,
    cacheHash: object ? sum(object) : null,
    cacheBytes: object?.length ?? 0,
    objects,
    allocated: await disk(project),
  }
}

export type Fixture = Awaited<ReturnType<typeof makeSource>>

export async function agentCommand(cwd: string, start: number) {
  const commandAt = elapsed(start)
  assert.equal(await run(cwd, 'pwd', '-P'), cwd)
  return { commandAt, pwdAt: elapsed(start) }
}

export async function develop(
  project: string,
  cwd: string,
  index: number,
  fixture: Fixture,
  worktree: boolean,
  start: number,
) {
  assert.equal(await run(cwd, 'pwd', '-P'), cwd)
  assert.equal(await git(cwd, 'rev-parse', 'HEAD'), fixture.base)
  if (cwd !== project) assert(!(await readdir(cwd)).includes('local-private'))
  const prepare = clock()
  if (!fixture.cacheHash) await dependency(cwd)
  else {
    if (!worktree && project !== cwd) {
      // Only this deliberately generated, checksum-pinned object is approved for the cache arm.
      await copyFile(join(project, 'libsample.o'), join(cwd, 'libsample.o'))
      await run(cwd, 'sh', '-c', setup)
    }
    assert.equal(sum(await readFile(join(cwd, 'libsample.o'))), fixture.cacheHash)
  }
  const prepareMs = elapsed(prepare),
    dependenciesAt = elapsed(start)
  const cold = clock(),
    digest = createHash('sha256')
  for (let i = 0; i < 8; i++) digest.update(await readFile(join(cwd, 'asset-' + i + '.bin')))
  assert.equal(digest.digest('hex'), fixture.assets)
  const coldReadMs = elapsed(cold)
  async function test(expected: number) {
    await run(cwd, 'cc', '-O1', 'main.c', 'libsample.o', '-o', 'check')
    assert.equal(await run(cwd, './check'), String(expected))
  }
  const compile = clock()
  await test(42)
  return {
    prepareMs,
    dependenciesAt,
    coldReadMs,
    compileMs: elapsed(compile),
    successAt: elapsed(start),
    index,
  }
}

export async function incremental(cwd: string, index: number, fixture: Fixture) {
  const scan = clock()
  assert.equal(await walk(cwd), fixture.headers)
  const scanMs = elapsed(scan)
  const build = clock()
  await writeFile(join(cwd, 'main.c'), main(index + 1))
  await run(cwd, 'cc', '-O1', 'main.c', 'libsample.o', '-o', 'check')
  await verifyBuild(cwd, index)
  return { scanMs, incrementalMs: elapsed(build) }
}
export async function verifyBuild(cwd: string, index: number) {
  assert.equal(await run(cwd, './check'), String(43 + index))
  assert.equal(await readFile(join(cwd, 'main.c'), 'utf8'), main(index + 1))
}

export async function disk(path: string, rescans?: string[]) {
  const scan = () =>
    run('/', 'du', '--one-file-system', '--summarize', '--block-size=1', '--', path)
  const output = await scan().catch(async (error: unknown) => {
    // A host state write can rename its temporary file between du's readdir and stat.
    // Discard that entire scan. Require the final file in the fixture's state dir.
    const { code, stderr } = error as { code?: number; stderr?: string }
    const prefix = `du: cannot access '${join(path, 'state')}/`
    if (!rescans || code !== 1 || !stderr?.startsWith(prefix)) throw error
    const file = /^([a-z][a-z0-9-]*\.json\.tmp)': No such file or directory$/.exec(
      stderr.trimEnd().slice(prefix.length),
    )?.[1]
    if (!file) throw error
    const target = await stat(join(path, 'state', file.slice(0, -4))).catch(() => null)
    if (!target?.isFile()) throw error
    rescans.push(file)
    return scan()
  })
  const bytes = Number(/^(\d+)\t/.exec(output)?.[1])
  assert(Number.isSafeInteger(bytes))
  return bytes
}
export async function pressure(root: string) {
  const cgroup = join(
    '/sys/fs/cgroup',
    (await readFile('/proc/self/cgroup', 'utf8')).trim().split('::').at(-1)!,
  )
  const get = (name: string) => readFile(join(cgroup, name), 'utf8')
  const [cpu, io, memory] = await Promise.all([
    get('cpu.stat'),
    get('io.stat').catch((error: NodeJS.ErrnoException) => {
      if (error.code === 'ENOENT' || error.code === 'EACCES') return null
      throw error
    }),
    get('memory.current'),
  ])
  const bytes = (direction: string) =>
    !io?.trim()
      ? null
      : [...io.matchAll(new RegExp(direction + 'bytes=([0-9]+)', 'g'))].reduce(
          (a, m) => a + Number(m[1]),
          0,
        )
  const usage = Number(cpu.match(/^usage_usec (\d+)/m)?.[1])
  assert(Number.isFinite(usage))
  return {
    cpu: usage,
    read: bytes('r'),
    write: bytes('w'),
    memory: Number(memory),
    cgroup,
    device: (await stat(root)).dev,
  }
}

// A dedicated test scope can lack the I/O controller. Show observed process counters separately.
// Pipes, reaped children and detached workers mean these are not physical device totals.
async function observed(cgroup: string) {
  const pids = (await readFile(join(cgroup, 'cgroup.procs'), 'utf8')).trim().split('\n')
  assert(pids.includes(String(process.pid)) && pids.length < 512)
  const rows = await Promise.all(
    pids.map(async (pid) => {
      assert(/^\d+$/.test(pid))
      try {
        const io = await readFile('/proc/' + pid + '/io', 'utf8')
        const field = (name: string) =>
          Number(io.match(new RegExp('^' + name + ': ([0-9]+)', 'm'))?.[1])
        const values = [field('rchar'), field('wchar'), field('read_bytes'), field('write_bytes')]
        return values.every(Number.isSafeInteger) ? values : null
      } catch {
        return null
      }
    }),
  )
  const worker = rows[pids.indexOf(String(process.pid))]
  assert(worker)
  return {
    count: pids.length,
    missing: rows.filter((row) => !row).length,
    worker,
    scope: rows.includes(null)
      ? null
      : [0, 1, 2, 3].map((i) => rows.reduce((sum, r) => sum + r![i], 0)),
  }
}

export async function sampleLoad(root: string) {
  const first = await pressure(root)
  const initial = await observed(first.cgroup)
  const current = async () => {
    const pids = (await readFile(join(first.cgroup, 'cgroup.procs'), 'utf8')).trim().split('\n')
    const rss = await Promise.all(
      pids.map(async (pid) => {
        if (!/^\d+$/.test(pid)) return 0
        const status = await readFile('/proc/' + pid + '/status', 'utf8').catch(() => '')
        return Number(status.match(/^VmRSS:\s+(\d+)/m)?.[1] ?? 0) * 1024
      }),
    )
    return {
      rss: rss.reduce((a, b) => a + b, 0),
      memory: Number(await readFile(join(first.cgroup, 'memory.current'), 'utf8')),
    }
  }
  const sample = await current()
  let peakRss = sample.rss,
    peakMemory = sample.memory,
    samples = 1
  const record = async () => {
    const now = await current()
    peakRss = Math.max(now.rss, peakRss)
    peakMemory = Math.max(now.memory, peakMemory)
    samples++
  }
  let pending: Promise<void> | undefined
  const timer = setInterval(() => {
    if (pending) return
    pending = record()
    // A failed sample belongs to this cohort. Surface it at stop instead of
    // reporting an unhandled rejection or letting it run into the next cohort.
    void pending.then(
      () => {
        pending = undefined
      },
      () => {},
    )
  }, 100)
  async function finish() {
    clearInterval(timer)
    const last = await pressure(root)
    await pending
    await record()
    const end = await observed(first.cgroup)
    const counters = (start: number[] | null, stop: number[] | null) => {
      const delta = (i: number) =>
        start && stop && stop[i] >= start[i] ? stop[i] - start[i] : null
      return { rchar: delta(0), wchar: delta(1), readBytes: delta(2), writeBytes: delta(3) }
    }
    return {
      cpuMs: round((last.cpu - first.cpu) / 1000),
      ioRead: last.read !== null && first.read !== null ? last.read - first.read : null,
      ioWrite: last.write !== null && first.write !== null ? last.write - first.write : null,
      observed: counters(initial.scope, end.scope),
      worker: counters(initial.worker, end.worker),
      ioCoverage: {
        before: initial.count,
        after: end.count,
        missingBefore: initial.missing,
        missingAfter: end.missing,
      },
      startRss: sample.rss,
      peakRss,
      startMemory: sample.memory,
      peakMemory,
      samples,
    }
  }
  let final: ReturnType<typeof finish> | undefined
  return () => (final ??= finish())
}
