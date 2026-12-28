// Host benchmarks only. Collect each line of the plan in a separate resource-limited scope.
import assert from 'node:assert/strict'
import { readFile } from 'node:fs/promises'

const parallelism = [1, 2, 4, 8]
const recipes = ['source', 'cache']
const cases = parallelism.flatMap((n) => recipes.map((recipe) => `${n}/${recipe}`))
const rotations = ['ABC', 'BCA', 'CAB']

// A = previous Local/Worktree, B = current Local/Worktree, C = current LayerFS.
// Reverse every other block so each arm precedes each of the others equally often.
function schedule(block) {
  const pair = Math.floor((block - 1) / 2)
  const order = Array.from(rotations[pair % rotations.length])
  if (block % 2 === 0) order.reverse()
  const offset = (3 * (block - 1)) % cases.length
  const selection = [...cases.slice(offset), ...cases.slice(0, offset)]
  return order.map((arm, i) => {
    const groups = selection.map((item) => (arm === 'C' ? 'layerfs/' : 'worktree/') + item)
    if (arm !== 'C') groups.splice((block - 1) % (cases.length + 1), 0, 'local/1/source')
    return { block, order: i + 1, variant: arm === 'A' ? 'old' : 'new', cases: groups.join(',') }
  })
}

function batchSize(value) {
  const n = Number(value)
  assert(Number.isSafeInteger(n) && n >= 2 && n <= 200 && n % 2 === 0, 'Expected 2-200 even blocks')
  return n
}

function plan(n) {
  return Array.from({ length: n }, (_, i) => schedule(i + 1)).flat()
}

const id = ({ arm, count, cache }) => `${arm}/${count}/${cache ? 'cache' : 'source'}`

function nonnegative(...values) {
  assert(
    values.every((v) => Number.isFinite(v) && v >= 0),
    'Invalid timing or count',
  )
}

function verify(row) {
  const { group, fixture, toolVersions, results, commands } = row
  assert.equal(row.version, 3)
  assert(typeof group.cache === 'boolean' && parallelism.includes(group.count))
  assert(['layerfs', 'local', 'worktree'].includes(group.arm))
  if (group.arm === 'local') assert.equal(id(group), 'local/1/source')
  const layer = group.arm === 'layerfs'
  assert.equal(toolVersions.layerfs, layer ? '2.0.1' : null)
  if (row.diskRescans !== undefined || row.verifiedClosures !== undefined) {
    assert(Array.isArray(row.diskRescans) && row.diskRescans.length <= 10)
    for (const name of row.diskRescans) assert.match(name, /^[a-z][a-z0-9-]*\.json\.tmp$/)
    assert(Number.isSafeInteger(row.verifiedClosures))
    assert(layer ? row.verifiedClosures > 0 : row.verifiedClosures === 0)
  }
  assert(commands.git > 0 && commands.cc > 0)
  assert.equal(row.probes, layer ? 1 : 0)
  if (layer) assert(commands.layerfs > 0 && row.verifyMs > 0)
  else {
    assert.equal(commands.layerfs ?? 0, 0)
    assert.equal(row.verifyMs, 0)
  }
  assert.equal(fixture.smallFiles, 2048)
  assert.match(fixture.base, /^[a-f0-9]{40}$/)
  assert.match(fixture.assets, /^[a-f0-9]{64}$/)
  assert.match(fixture.headers, /^[a-f0-9]{64}$/)
  assert.equal(group.cache, !!fixture.cacheHash)
  assert.equal(group.cache, fixture.cacheBytes > 0)
  nonnegative(row.hostMs, row.verifyMs, fixture.cacheMs, fixture.allocated, row.blockSize)
  assert.deepEqual(
    results.map((x) => x.reuse),
    [false, true],
  )
  for (const r of results) {
    const { sessions, allocated, load, phases } = r
    assert.equal(sessions.length, group.count)
    nonnegative(r.success, r.updatedAt, r.pauseMs, r.restoreMs, load.cpuMs, load.samples)
    assert(r.success > 0 && r.success <= r.updatedAt)
    assert(load.samples > 0 && load.peakMemory >= load.startMemory && load.peakRss >= load.startRss)
    for (const value of [load.ioRead, load.ioWrite]) if (value !== null) nonnegative(value)
    for (const key of ['readBytes', 'writeBytes', 'rchar', 'wchar']) nonnegative(load.worker[key])
    assert.equal(allocated.after - allocated.before, r.disk)
    assert.equal(allocated.reopened - allocated.before, r.reopenedBytes)
    assert.equal(allocated.afterStore - allocated.store, r.store)
    assert.equal(allocated.afterObjects - allocated.objects, r.objects)
    assert.equal(r.objectFileBlocks.length, group.count)
    if (group.arm === 'worktree') assert.equal(allocated.workingTrees.length, group.count)
    const calls = (name) => phases.filter((p) => p.operation === name).length
    if (layer) {
      nonnegative(r.saveMs)
      assert.equal(calls('importSeed'), r.reuse ? 0 : 1)
      assert.equal(calls('fork'), group.count)
      assert.equal(calls('mount'), group.count * 2)
    } else {
      assert.equal(r.saveMs, null)
      assert.equal(calls('mount'), 0)
      assert.equal(r.store, 0)
    }
    for (const p of phases) nonnegative(p.begin, p.duration)
    for (const [i, s] of sessions.entries()) {
      assert.equal(s.index, i)
      nonnegative(
        s.createdAt,
        s.commandAt,
        s.pwdAt,
        s.readyAt,
        s.prepareMs,
        s.dependenciesAt,
        s.coldReadMs,
        s.compileMs,
        s.successAt,
        s.scanMs,
        s.incrementalMs,
      )
      assert(s.commandAt <= s.pwdAt && s.pwdAt <= s.readyAt && s.createdAt <= s.readyAt)
      assert(
        s.readyAt <= s.dependenciesAt &&
          s.dependenciesAt <= s.successAt &&
          s.successAt <= r.success,
      )
    }
  }
}

async function input(file) {
  const lines = (await readFile(file, 'utf8')).trim().split(/\r?\n/)
  const rows = lines.map((line) => JSON.parse(line.replace(/^TUTTI_WORKSPACE_MEASURE /, '')))
  const same = new Map()
  const check = (name, value) => {
    if (same.has(name)) assert.deepEqual(value, same.get(name), 'Inconsistent ' + name)
    else same.set(name, value)
  }
  for (const [i, row] of rows.entries()) {
    try {
      verify(row)
      const { fixture, toolVersions } = row
      check('host', [
        row.device,
        row.blockSize,
        row.filesystem,
        row.runtime,
        toolVersions.git,
        toolVersions.compiler,
      ])
      check('source', [fixture.base, fixture.headers, fixture.assets])
      if (row.group.cache) check('cache', [fixture.cacheHash, fixture.cacheBytes])
    } catch (error) {
      throw new Error(`Invalid sample on line ${i + 1} (${file})`, { cause: error })
    }
  }
  return rows
}

function assign(job, rows) {
  assert.deepEqual(
    rows.map((row) => id(row.group)),
    job.cases.split(','),
    'Group order or coverage mismatch',
  )
  return rows.map((row) => ({ ...row, block: job.block, order: job.order, variant: job.variant }))
}

function statistics(values) {
  const samples = values.filter((v) => v !== null).sort((a, b) => a - b)
  assert(samples.every(Number.isFinite))
  const n = samples.length
  if (!n) return { n: 0, median: null, p95: null }
  const mid = Math.floor(n / 2)
  return {
    n,
    median: n % 2 ? samples[mid] : (samples[mid - 1] + samples[mid]) / 2,
    p95: samples[Math.ceil(n * 0.95) - 1],
  }
}

function metrics(row, r) {
  const { fixture, group } = row
  const { sessions, allocated, load } = r
  const last = (field) => Math.max(...sessions.map((s) => s[field]))
  // Some operations overlap across sessions. Report a maximum duration, never sum them.
  const duration = (name) => {
    const hits = r.phases.filter((p) => p.operation === name && p.begin <= r.success)
    return hits.length ? Math.max(...hits.map((p) => p.duration)) : null
  }
  const setup = r.reuse ? 0 : fixture.cacheMs + row.verifyMs
  return {
    hostMs: r.reuse ? null : row.hostMs,
    verifyMs: !r.reuse && row.verifyMs ? row.verifyMs : null,
    cacheMs: !r.reuse && group.cache ? fixture.cacheMs : null,
    checkoutMs: duration('checkout'),
    importMs: duration('importSeed'),
    forkMs: duration('fork'),
    mountMs: duration('mount'),
    worktreeCreateMs: duration('create'),
    worktreePrepareMs: duration('prepare'),
    firstCommandAt: Math.min(...sessions.map((s) => s.commandAt)),
    lastPwdAt: last('pwdAt'),
    lastCreatedAt: last('createdAt'),
    lastReadyAt: last('readyAt'),
    lastDependenciesAt: last('dependenciesAt'),
    maxPrepareMs: last('prepareMs'),
    maxColdReadMs: last('coldReadMs'),
    maxCompileMs: last('compileMs'),
    firstSuccessAt: Math.min(...sessions.map((s) => s.successAt)),
    successMs: r.success,
    withSetupMs: r.success + setup,
    fromHostMs: r.success + setup + (r.reuse ? 0 : row.hostMs),
    sessionsPerSecond: (1000 * group.count) / r.success,
    maxScanMs: last('scanMs'),
    maxIncrementalMs: last('incrementalMs'),
    updatedAt: r.updatedAt,
    saveMs: r.saveMs,
    pauseMs: r.pauseMs,
    restoreMs: r.restoreMs,
    initBytes: r.reuse ? null : row.initBytes,
    probeBytes: r.reuse ? null : row.probeBytes,
    allocatedBytes: r.disk,
    allocatedWithProbeBytes: r.disk + (r.reuse ? 0 : row.probeBytes),
    pausedBytes: allocated.paused - allocated.before,
    reopenedBytes: r.reopenedBytes,
    objectsBytes: r.objects,
    storeBytes: r.store,
    worktreeBytes: allocated.workingTrees?.reduce((a, b) => a + b, 0) ?? null,
    cpuMs: load.cpuMs,
    peakRss: load.peakRss,
    peakMemory: load.peakMemory,
    rssIncrease: load.peakRss - load.startRss,
    peakIncrease: load.peakMemory - load.startMemory,
    samples: load.samples,
    ioRead: load.ioRead,
    ioWrite: load.ioWrite,
    workerRead: load.worker.readBytes,
    workerWrite: load.worker.writeBytes,
    workerRchar: load.worker.rchar,
    workerWchar: load.worker.wchar,
    missingProcessIo: load.ioCoverage.missingBefore + load.ioCoverage.missingAfter,
  }
}

function report(rows, n) {
  const grouped = new Map()
  let i = 0,
    sessions = 0
  for (const job of plan(n)) {
    const size = job.cases.split(',').length
    const values = rows.slice(i, i + size)
    assert.deepEqual(assign(job, values), values, 'Missing or out-of-order observations')
    i += size
    for (const row of values) {
      for (const round of row.results) {
        sessions += row.group.count
        const key = [row.variant, id(row.group), round.reuse ? 'reuse' : 'fresh'].join('/')
        if (!grouped.has(key)) grouped.set(key, [])
        grouped.get(key).push(metrics(row, round))
      }
    }
  }
  assert.equal(rows.length, i, 'Unexpected extra observations')
  assert(
    rows.every(
      (row) => (row.verifiedClosures === undefined) === (rows[0].verifiedClosures === undefined),
    ),
    'Cannot mix observations with and without worker shutdown data',
  )
  const summaries = {}
  for (const [key, data] of [...grouped].sort(([a], [b]) => a.localeCompare(b))) {
    assert.equal(data.length, n)
    summaries[key] = Object.fromEntries(
      Object.keys(data[0]).map((k) => [k, statistics(data.map((sample) => sample[k]))]),
    )
  }
  const { runtime, filesystem, blockSize, toolVersions, fixture } = rows.find(
    (r) => r.group.arm === 'layerfs' && r.group.cache,
  )
  return {
    blocks: n,
    groups: i,
    rounds: i * 2,
    sessions,
    diskRescans: rows.every((row) => row.diskRescans !== undefined)
      ? rows.reduce((sum, row) => sum + row.diskRescans.length, 0)
      : null,
    verifiedClosures: rows.every((row) => row.verifiedClosures !== undefined)
      ? rows.reduce((sum, row) => sum + row.verifiedClosures, 0)
      : null,
    runtime,
    filesystem,
    blockSize,
    toolVersions,
    fixture: {
      base: fixture.base,
      headers: fixture.headers,
      assets: fixture.assets,
      smallFiles: fixture.smallFiles,
      cacheHash: fixture.cacheHash,
      cacheBytes: fixture.cacheBytes,
    },
    summaries,
  }
}

const [command, ...args] = process.argv.slice(2)
const emit = (row) => process.stdout.write(JSON.stringify(row) + '\n')
switch (command) {
  case 'plan':
    plan(batchSize(args[0])).forEach(emit)
    break
  case 'check': {
    const rows = await input(args[0])
    emit({ groups: rows.map(({ group }) => id(group)), rounds: rows.length * 2 })
    break
  }
  case 'collect': {
    const [block, order, file] = args
    assert(
      Number.isSafeInteger(+block) && +block > 0 && +block <= 200 && [1, 2, 3].includes(+order),
    )
    const job = schedule(+block)[+order - 1]
    assign(job, await input(file)).forEach(emit)
    break
  }
  case 'report':
    emit(report(await input(args[0]), batchSize(args[1])))
    break
  default:
    throw new Error('Use plan N, check FILE, collect BLOCK ORDER FILE, or report FILE N')
}
