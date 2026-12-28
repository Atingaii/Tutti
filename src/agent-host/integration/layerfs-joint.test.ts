import { execFile } from 'node:child_process'
import { randomUUID } from 'node:crypto'
import { appendFile, mkdir, readFile, writeFile } from 'node:fs/promises'
import { join } from 'node:path'
import { promisify } from 'node:util'
import { expect, it } from 'vitest'
import { createExec } from '../git/exec'
import { LayerRuntime } from '../layerfs/environment'
import { JointFiles, type WriteTrace } from '../layerfs/experiment'
import { layerEnv } from '../layerfs/seed'
import { createLayerFixture } from '../testing/layer-fixture'

const binary = process.env.TUTTI_TEST_LAYERFS_BIN

it.runIf(binary)(
  'attributes guarded file commits and checks simultaneous LayerFS writers against pinned snapshots',
  async () => {
    const { data, dispose } = await createLayerFixture('lj-', 'files')
    const env = layerEnv({ ...process.env, HOME: data })
    const runtime = new LayerRuntime(data, () => ({ ...env, TUTTI_LAYERFS_BIN: binary }))
    const runner = createExec(() => env)
    const project = 'tutti/experiment-' + randomUUID().replaceAll('-', '')
    const evidence = join(data, 'intents.jsonl')
    const checks: Array<{ commit: string; passed: boolean }> = []
    const writer = (branch: string, who: 'a' | 'b') =>
      new JointFiles(
        binary!,
        runtime.root,
        runner.exec,
        project,
        branch,
        'writer-' + who,
        (event) => appendFile(evidence, JSON.stringify(event) + '\n', { mode: 0o600 }),
      )
    const head = (branch: string) => runtime.cli.head(project, branch)
    const api = '/api.txt',
      use = '/use.txt',
      other = '/client.txt',
      story = '/story.txt'
    const v0 = 'export const parse = text => text.length\n'
    const v1 =
      'export const parse = data => { if (!(data instanceof Uint8Array)) throw Error("bytes required"); return data.length }\n'
    const oldCall =
      'import {parse} from "./api.mjs"\nif (parse("a") !== 1) throw Error("bad result")\n'
    const fixed = oldCall.replace('"a"', 'new Uint8Array([97])')
    const paragraphs = 'alpha\n\nmiddle\n\nomega\n'
    const edits = (path: string, text: string) => [{ path, text }]
    const committed = (result: Awaited<ReturnType<JointFiles['write']>>) => {
      expect(result.state).toBe('committed')
      if (result.state !== 'committed') throw new Error('Expected a durable commit')
      return result.commit
    }
    try {
      await runtime.ensure(true)
      const seed = join(data, 'seed')
      await mkdir(seed)
      for (const [path, text] of [
        [api, v0],
        [other, '// starter\n'],
        [story, paragraphs],
      ] as const)
        await writeFile(join(seed, path), text, { flag: 'wx' })
      const c0 = await runtime.cli.importSeed(project, seed)
      const fork = (name: string, source = 'main', commit = c0) =>
        runtime.cli.fork(project, name, source, commit)
      await fork('joint')
      const a = writer('joint', 'a'),
        b = writer('joint', 'b')
      const old = await b.read([api, other], c0)
      const c1 = committed(await a.write(await a.read([api]), edits(api, v1)))
      expect(await b.write(old, edits(api, 'stale\n'))).toMatchObject({
        state: 'conflict',
        base: c0,
        current: c1,
        candidate: edits(api, 'stale\n'),
      })
      expect(await head('joint')).toBe(c1)
      const reread = await b.read([api, use])
      expect(reread.commit).toBe(c1)
      expect(reread.files.get(api)).toBe(v1)
      const c2 = committed(await b.write(reread, edits(use, fixed)))
      await fork('retry', 'joint', c1)
      expect(await head('retry')).toBe(c1)
      expect(await head('joint')).toBe(c2)
      expect((await writer('retry', 'a').read([use])).files.get(use)).toBeNull()
      expect(await b.write(await b.read([use]), edits(use, fixed))).toMatchObject({
        state: 'unchanged',
        current: c2,
      })
      expect(await head('joint')).toBe(c2)

      // An unchanged target tells us nothing about the interface it consumes.
      const dependency = committed(await b.write(old, edits(other, oldCall)))
      async function validate(id: string, commit: string, call: string) {
        await fork(id, 'joint', commit)
        const test = await writer(id, 'b').read([api, other])
        expect(test.commit).toBe(commit)
        expect(test.files.get(api)).toBe(v1)
        expect(test.files.get(other)).toBe(call)
        const cwd = join(data, id)
        await mkdir(cwd)
        await writeFile(join(cwd, 'api.mjs'), test.files.get(api)!)
        await writeFile(join(cwd, 'client.mjs'), test.files.get(other)!)
        const passed = await promisify(execFile)(process.execPath, ['client.mjs'], {
          cwd,
          env,
          timeout: 8000,
        }).then(
          () => true,
          (error: unknown) => {
            expect((error as Error).message).toContain('bytes required')
            return false
          },
        )
        checks.push({ commit: test.commit, passed })
        return passed
      }
      expect(await validate('before', dependency, oldCall)).toBe(false)
      const read = await b.read([api, other])
      expect(read.files.get(api)).toBe(v1)
      const corrected = committed(await b.write(read, edits(other, fixed)))
      expect(await validate('after', corrected, fixed)).toBe(true)
      expect(await b.write(old, [...edits(api, v0), ...edits(other, oldCall)])).toMatchObject({
        state: 'conflict',
        current: corrected,
      })
      expect(await head('joint')).toBe(corrected)
      const atomic = await a.read([api, other])
      const batch = committed(
        await a.write(atomic, [
          ...edits(api, v1 + '// revision\n'),
          ...edits(other, fixed + '// revision\n'),
        ]),
      )
      const both = await b.read([api, other], batch)
      expect(both.files.get(api)).toBe(v1 + '// revision\n')
      expect(both.files.get(other)).toBe(fixed + '// revision\n')
      const atomicRefused = await b.write(atomic, [
        ...edits(api, 'failed\n'),
        ...edits(other, 'failed\n'),
      ])
      expect(atomicRefused).toMatchObject({ state: 'conflict', current: batch })
      expect(await head('joint')).toBe(batch)

      async function race(name: string, left: string, right: string, one: string, two: string) {
        await fork(name)
        const x = writer(name, 'a'),
          y = writer(name, 'b')
        const [fromX, fromY] = await Promise.all([x.read([left]), y.read([right])])
        expect(fromX.commit).toBe(c0)
        expect(fromY.commit).toBe(c0)
        const start = Promise.withResolvers<void>()
        let ready = 0
        function barrier() {
          if (++ready === 2) start.resolve()
          return start.promise
        }
        const [first, second] = await Promise.all([
          x.write(fromX, edits(left, one), barrier),
          y.write(fromY, edits(right, two), barrier),
        ])
        const results = [first, second]
        const successes = results.filter((r) => r.state === 'committed')
        const conflicts = results.filter((r) => r.state === 'conflict')
        expect(successes.length + conflicts.length).toBe(2)
        const current = await x.read([...new Set([left, right])])
        const initial = successes.find((r) => r.parent === c0)
        expect(initial).toBeDefined()
        expect(successes.some((r) => r.commit === current.commit)).toBe(true)
        if (successes.length === 2)
          expect(successes.find((r) => r.parent !== c0)?.parent).toBe(initial!.commit)
        if (left !== right) {
          expect(successes).toHaveLength(2)
          expect(current.files.get(left)).toBe(one)
          expect(current.files.get(right)).toBe(two)
        } else if (name === 'paragraphs') {
          const expected = paragraphs.replace('alpha', 'ALPHA').replace('omega', 'OMEGA')
          if (conflicts.length) {
            expect(current.files.get(left)).toBe(first.state === 'committed' ? one : two)
            const fresh = await (first.state === 'conflict' ? x : y).read([left])
            committed(
              await (first.state === 'conflict' ? x : y).write(fresh, edits(left, expected)),
            )
          }
          expect((await x.read([left])).files.get(left)).toBe(expected)
        } else {
          expect(conflicts).toHaveLength(1)
          expect(current.files.get(left)).toBe(first.state === 'committed' ? one : two)
          expect(conflicts[0]!.candidate[0]!.text).toBe(first.state === 'committed' ? two : one)
        }
      }
      await race('different', api, other, v1, fixed)
      await race(
        'paragraphs',
        story,
        story,
        paragraphs.replace('alpha', 'ALPHA'),
        paragraphs.replace('omega', 'OMEGA'),
      )
      await race('line', api, api, 'first\n', 'second\n')
      await race('new-file', use, use, 'one\n', 'two\n')
      const traces: WriteTrace[] = (await readFile(evidence, 'utf8'))
        .trim()
        .split('\n')
        .map((line) => JSON.parse(line))
      for (const start of traces.filter((row) => row.state === 'pending')) {
        const rows = traces.filter((row) => row.id === start.id)
        expect(rows).toHaveLength(2)
        expect(rows[1]!.state).not.toBe('unknown')
      }
      expect(traces.filter((r) => r.state === 'unchanged')).toHaveLength(1)
      expect(await head('joint')).toBe(batch)
    } finally {
      if (process.env.TUTTI_TEST_LAYERFS_EVIDENCE === '1') {
        process.stdout.write('TUTTI_LAYERFS_CHECKS ' + JSON.stringify(checks) + '\n')
        process.stdout.write(await readFile(evidence, 'utf8').catch(() => ''))
      }
      runner.killAll()
      runtime.close()
      await dispose()
    }
  },
  180_000,
)
