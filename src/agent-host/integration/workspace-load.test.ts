// Opt-in isolation and recovery acceptance. The same fixture runs against the previous Worktree host.
import assert from 'node:assert/strict'
import { execFile } from 'node:child_process'
import { promisify } from 'node:util'
import { randomUUID } from 'node:crypto'
import { tracingChannel } from 'node:diagnostics_channel'
import { access, mkdtemp, readdir, realpath, rm, statfs } from 'node:fs/promises'
import { tmpdir } from 'node:os'
import { basename, join } from 'node:path'
import { it, vi } from 'vitest'
import { DEFAULT_WORKTREE_SETTINGS } from '@shared/git'
import type { SessionSummary } from '@shared/agent-host'
import { AcpConnection } from '../acp/connection'
import { WorktreeManager } from '../worktrees/manager'
import { inProcessLauncher, loadFakeAgent, startTestHost, type TestHost } from '../testing/harness'
import { createLayerFixture } from '../testing/layer-fixture'
import {
  makeSource,
  agentCommand,
  develop,
  incremental,
  verifyBuild,
  disk,
  git,
  pressure,
  sampleLoad,
  elapsed,
  round,
  setup,
  type Fixture,
} from '../testing/workspace-load'

const cases = process.env.TUTTI_WORKSPACE_BENCH
type Arm = 'local' | 'worktree' | 'layerfs'
type Group = { arm: Arm; count: number; cache: boolean }
type Clock = { operation: string; begin: number; duration: number }

function observe() {
  const restores: (() => void)[] = []
  const ticks: Clock[] = []
  const commands = new Map<string, Awaited<ReturnType<typeof agentCommand>>>()
  let origin = performance.now()
  function time(prototype: object, operation: string) {
    const descriptor = Object.getOwnPropertyDescriptor(prototype, operation)
    if (!descriptor || typeof descriptor.value !== 'function')
      throw Error('Missing operation ' + operation)
    const original = descriptor.value
    Object.defineProperty(prototype, operation, {
      ...descriptor,
      value: function (this: object, ...args: unknown[]) {
        const begin = performance.now()
        const result = Reflect.apply(original, this, args) as Promise<unknown>
        return result.finally(() =>
          ticks.push({ operation, begin: round(begin - origin), duration: elapsed(begin) }),
        )
      },
    })
    restores.push(() => Object.defineProperty(prototype, operation, descriptor))
  }
  time(WorktreeManager.prototype, 'create')
  time(WorktreeManager.prototype, 'prepare')
  time(AcpConnection.prototype, 'prompt')
  return {
    ticks,
    commands,
    diskRescans: [] as string[],
    async firstCommand(cwd: string, text: string) {
      if (!text.includes('Run the fixture for item ') || commands.has(cwd)) return
      const sample = await agentCommand(cwd, origin)
      commands.set(cwd, sample)
    },
    layer(host: TestHost) {
      const runtime = host.host.layers.runtime
      time(Object.getPrototypeOf(runtime.git), 'checkout')
      for (const action of ['importSeed', 'fork', 'mount', 'save', 'unmount'])
        time(Object.getPrototypeOf(runtime.cli), action)
    },
    start() {
      ticks.length = 0
      commands.clear()
      origin = performance.now()
      return origin
    },
    finish() {
      for (const restore of restores.reverse()) restore()
    },
  }
}

function readGroup(value: string): Group {
  const match = /^(local|worktree|layerfs)\/(1|2|4|8)\/(source|cache)$/.exec(value)
  assert(match && !(match[1] === 'local' && (match[2] !== '1' || match[3] !== 'source')))
  return { arm: match[1] as Arm, count: Number(match[2]), cache: match[3] === 'cache' }
}
const exists = (path: string) =>
  access(path).then(
    () => true,
    () => false,
  )
function directory(summary: SessionSummary, arm: Arm) {
  if (arm === 'worktree') {
    assert(summary.worktree)
    return summary.worktree.cwd ?? summary.worktree.path
  }
  if (arm === 'layerfs') {
    assert.equal(summary.layerfs?.phase, 'ready')
    return summary.layerfs.cwd
  }
  return summary.projectPath
}

async function cohort(
  group: Group,
  instance: TestHost,
  fixture: Fixture,
  metric: ReturnType<typeof observe>,
  reuse: boolean,
) {
  const { arm, count } = group
  const project = instance.project,
    layer = arm === 'layerfs',
    worktree = arm === 'worktree'
  const active = () =>
    Promise.all([
      disk(instance.dir, metric.diskRescans),
      disk(join(project, '.git', 'objects')),
      layer ? disk(join(instance.dir, 'layerfs', 'home')) : 0,
    ])
  const [before, objects, store] = await active()
  const sample = await sampleLoad(instance.dir)
  const acp = vi.spyOn(AcpConnection.prototype, 'newSession')
  const clients = Array.from({ length: count }, () => instance.connect())
  const offset = reuse ? count : 0
  const start = metric.start()
  const launch = async (client: (typeof clients)[number], index: number) => {
    const message = `Run the fixture for item ${offset + index}`
    const params = {
      agentId: 'fake-agent' as const,
      projectPath: project,
      requestId: randomUUID(),
      prompt: [{ type: 'text' as const, text: message }],
    }
    const s = layer
      ? await client.request('sessions.createLayerfs', {
          ...params,
          intentId: randomUUID(),
          baseOid: fixture.base,
        })
      : await client.request('sessions.create', {
          ...params,
          ...(worktree ? { worktree: { branch: 'bench/' + (offset + index), base: 'main' } } : {}),
        })
    const createdAt = elapsed(start)
    const root = directory(s, arm)
    assert(root.startsWith(instance.dir + '/'))
    await client.open(s.id)
    await client.until(
      () =>
        client.entries(s.id).some((entry) => entry.kind === 'turn_end') &&
        client.summary(s.id)?.status === 'ready',
      120_000,
    )
    const readyAt = elapsed(start)
    assert.equal(client.entries(s.id).filter((e) => e.kind === 'user').length, 1)
    assert(
      acp.mock.calls.some(([cwd]) => cwd === root),
      'ACP opened the expected root',
    )
    assert.equal(layer, !!s.layerfs)
    assert.equal(worktree, !!s.worktree)
    const firstCommand = metric.commands.get(root)
    assert(firstCommand && firstCommand.pwdAt <= readyAt, 'Agent ran pwd before ending its turn')
    const metrics = await develop(project, root, index, fixture, worktree, start)
    return { s, client, root, initial: { createdAt, readyAt, ...firstCommand, ...metrics } }
  }
  try {
    const running = await Promise.allSettled(clients.map(launch))
    const success = elapsed(start)
    const failed = running.find((r) => r.status === 'rejected')
    if (failed) throw failed.reason
    const sessions = running.map((r) => {
      assert(r.status === 'fulfilled')
      return r.value
    })
    assert.equal(new Set(sessions.map((s) => s.root)).size, count)
    assert.equal(new Set(sessions.map((s) => s.s.id)).size, count)
    const first = await Promise.all(sessions.map(({ root }, i) => incremental(root, i, fixture)))
    const updatedAt = elapsed(start)
    const startedSave = performance.now()
    const secured = await Promise.all(
      sessions.map(async ({ client, s }) => {
        if (!layer) return null
        assert(s.layerfs?.checkpoint)
        return client.request('layerfs.save', {
          sessionId: s.id,
          generation: s.layerfs.generation,
          expectedCommit: s.layerfs.checkpoint,
          operationId: randomUUID(),
        })
      }),
    )
    const saveMs = elapsed(startedSave)
    const load = await sample()
    if (layer)
      assert(secured.every((state) => state && state.fsDirty === false && state.gitDirty === true))
    const [after, afterObjects, afterStore] = await active()
    const cacheDisk = await Promise.all(
      sessions.map(async ({ root }) => disk(join(root, 'libsample.o'))),
    )
    const pause = performance.now()
    await Promise.all(
      sessions.map(async ({ client, s }, i) => {
        if (!layer) return client.request('sessions.close', { sessionId: s.id })
        const held = await client.request('layerfs.suspend', {
          sessionId: s.id,
          generation: secured[i]!.generation,
          operationId: randomUUID(),
        })
        assert.equal(held.phase, 'suspended')
      }),
    )
    const pauseMs = elapsed(pause)
    const [paused, , pausedStore] = await active()
    const restore = performance.now()
    await Promise.all(
      sessions.map(async ({ client, s, root }, i) => {
        let opened = root
        if (layer) {
          const state = await client.request('layerfs.resume', {
            sessionId: s.id,
            generation: secured[i]!.generation,
            operationId: randomUUID(),
          })
          assert.equal(state.phase, 'ready')
          assert.equal(state.checkpoint, secured[i]?.checkpoint)
          opened = state.cwd
          assert.notEqual(opened, root)
        }
        await client.request('sessions.open', { sessionId: s.id })
        await verifyBuild(opened, i)
      }),
    )
    const restoreMs = elapsed(restore)
    const phases = [...metric.ticks]
    const [reopened, , reopenedStore] = await active()
    if (layer)
      await Promise.all(
        sessions.map(async ({ client, s }) => {
          const state = await client.request('layerfs.status', { sessionId: s.id })
          await client.request('layerfs.suspend', {
            sessionId: s.id,
            generation: state.generation,
            operationId: randomUUID(),
          })
        }),
      )
    if (arm !== 'local') {
      assert.equal(await git(project, 'rev-parse', 'HEAD'), fixture.base)
      assert.equal(await git(project, 'status', '--porcelain'), '')
    } else {
      await git(project, 'restore', 'main.c')
    }
    if (layer) {
      assert.equal(phases.filter((t) => t.operation === 'importSeed').length, reuse ? 0 : 1)
      assert.equal(phases.filter((t) => t.operation === 'fork').length, count)
      assert.deepEqual(await readdir(join(instance.dir, 'layerfs', 'views')), [])
    }
    return {
      reuse,
      success,
      updatedAt,
      saveMs: layer ? saveMs : null,
      pauseMs,
      restoreMs,
      sessions: sessions.map((r, i) => ({ ...r.initial, ...first[i] })),
      phases,
      disk: after - before,
      allocated: {
        before,
        after,
        paused,
        reopened,
        store,
        afterStore,
        pausedStore,
        reopenedStore,
        objects,
        afterObjects,
        workingTrees: worktree ? await Promise.all(sessions.map(({ root }) => disk(root))) : null,
      },
      reopenedBytes: reopened - before,
      // Visible file allocation is diagnostic only. The directory delta already includes the store.
      objectFileBlocks: cacheDisk,
      store: afterStore - store,
      objects: afterObjects - objects,
      load,
    }
  } finally {
    acp.mockRestore()
    for (const client of clients) client.disconnect()
    await sample()
  }
}

async function run(group: Group) {
  const { arm, cache } = group,
    layer = arm === 'layerfs'
  const isolated = layer ? await createLayerFixture('lb-') : undefined
  const root = isolated?.data ?? (await realpath(await mkdtemp(join(tmpdir(), 'lb-'))))
  const project = join(root, 'source')
  const measure = observe()
  const binary = process.env.TUTTI_TEST_LAYERFS_BIN
  const child = tracingChannel('child_process.spawn').start
  const programs = new Map<string, number>()
  const launched = (message: unknown) => {
    const p = (message as { process?: { spawnfile?: string } }).process?.spawnfile
    if (p) {
      const name = basename(p)
      programs.set(name, (programs.get(name) ?? 0) + 1)
    }
  }
  let instance: TestHost | undefined
  let record: Record<string, unknown> | undefined
  let verifiedClosures = 0
  try {
    vi.stubEnv('TUTTI_LAYERFS', layer ? '1' : '0')
    if (binary) vi.stubEnv('TUTTI_LAYERFS_BIN', binary)
    const fixture = await makeSource(project, cache)
    const hostBase = await disk(root)
    const module = await loadFakeAgent()
    const launcher = inProcessLauncher({
      createFakeAgent: (options) =>
        module.createFakeAgent({ ...options, onUserPrompt: measure.firstCommand }),
    })
    child.subscribe(launched)
    const init = performance.now()
    instance = await startTestHost({
      launcher,
      userDataPath: root,
      projectDir: project,
      onTerminalCall: () => ({ result: { kind: 'closed' } }),
    })
    const port = instance.connect()
    const capability =
      instance.host.layers && vi.spyOn(instance.host.layers.runtime, 'capabilities')
    let release: string | undefined
    await port.request('projects.add', { path: project })
    if (cache)
      await port.request('projects.setWorktreeSettings', {
        path: project,
        settings: {
          ...DEFAULT_WORKTREE_SETTINGS,
          copy: ['libsample.o'],
          setup,
          waitForSetup: true,
        },
      })
    const hostMs = elapsed(init)
    const initialized = await disk(root, measure.diskRescans)
    const validate = performance.now()
    if (layer) {
      assert(binary)
      const cap = await port.request('layerfs.capabilities', {
        protocol: 1,
        verify: true,
        projectPath: project,
      })
      assert(cap.enabled && cap.verified && cap.baseOid === fixture.base)
      release = cap.version
      assert.equal(release, '2.0.1')
      measure.layer(instance)
    }
    const verifyMs = layer ? elapsed(validate) : 0
    const validated = await disk(root, measure.diskRescans)
    const results = []
    for (const reuse of [false, true])
      results.push(await cohort(group, instance, fixture, measure, reuse))
    await instance.stop()
    instance = undefined
    const probes = capability?.mock.calls.length ?? 0
    capability?.mockRestore()
    assert((programs.get('cc') ?? 0) > 0 && (programs.get('git') ?? 0) > 0)
    if (!layer) {
      assert(!(await exists(join(root, 'layerfs'))))
      assert(!(await exists(join(root, 'state', 'layerfs-sessions.v1.json'))))
      assert.equal(programs.get('layerfs') ?? 0, 0)
      assert.equal(probes, 0)
      if (binary) assert.equal(programs.get(basename(binary)) ?? 0, 0)
    } else assert((programs.get('layerfs') ?? 0) > 0)
    const metadata = await pressure(root)
    const device = await statfs(root)
    assert.equal(metadata.device, (await pressure(project)).device)
    record = {
      version: 3,
      probes,
      diskRescans: measure.diskRescans,
      initBytes: initialized - hostBase,
      probeBytes: validated - initialized,
      group,
      device: metadata.device,
      filesystem: device.type,
      blockSize: device.bsize,
      runtime: process.versions.node,
      toolVersions: {
        git: await git(project, '--version'),
        compiler: (await promisify(execFile)('cc', ['--version'])).stdout.split('\n')[0],
        layerfs: release ?? null,
      },
      fixture,
      hostMs,
      verifyMs,
      commands: Object.fromEntries(programs),
      results,
    }
  } finally {
    child.unsubscribe(launched)
    await instance?.stop()
    vi.unstubAllEnvs()
    measure.finish()
    if (isolated) {
      const count = await isolated.dispose()
      if (record) {
        assert(count, 'LayerFS fixture still has active mounts or no clean shutdown record')
        verifiedClosures = count
      }
    } else await rm(root, { recursive: true, force: true })
  }
  process.stdout.write(
    'TUTTI_WORKSPACE_MEASURE ' + JSON.stringify({ ...record, verifiedClosures }) + '\n',
  )
}

it.runIf(!!cases)(
  'keeps concurrent first turns, ACP directories and saved builds independent',
  async () => {
    assert(process.platform === 'linux' && process.getuid?.() !== 0)
    const groups = cases!.split(',').map(readGroup)
    assert(groups.length <= 16)
    const fs = await statfs(tmpdir())
    assert(fs.bavail * fs.bsize > 10 * 1024 ** 3)
    // Finish the daemon and the process observer before timing the next group.
    for (const group of groups) await run(group)
  },
  3_600_000,
)
