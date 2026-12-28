import { describe, expect, it } from 'vitest'
import type { Exec, ExecResult } from '../git/exec'
import { LayerCli, layerVersion, mountIdentity } from './cli'
import { LayerRuntime } from './environment'
import { LayerError } from './failure'

const commit = 'a1'.repeat(33)
const id = '2b'.repeat(32)
const handle = 'host:s-one'
const project = 'tutti/p-one'
const ok = (value: unknown): ExecResult => ({
  code: 0,
  stdout: JSON.stringify(value),
  stderr: '',
  failure: null,
  message: '',
})

function fixture(...results: ExecResult[]) {
  const calls: Parameters<Exec>[] = []
  const exec: Exec = async (...args) => {
    calls.push(args)
    const result = results.shift()
    if (!result) throw new Error('Unexpected CLI call')
    return result
  }
  return { cli: new LayerCli('/opt/layerfs', '/private/root', exec), calls }
}

describe('pinned LayerFS protocol', () => {
  it('accepts the pinned release, not a different minor or a prerelease', () => {
    expect(layerVersion('layerfs 2.0.1\n')).toBe(true)
    for (const version of ['2.0.10', '2.0.1-rc1', '2.1.0', '0.2.0.1', '2.0.0']) {
      expect(layerVersion('layerfs ' + version)).toBe(false)
    }
  })
  it.runIf(process.platform === 'linux' && !!process.getuid?.())(
    'runs the synthetic check only on demand and distinguishes an unconfirmed mount',
    async () => {
      let probes = 0
      class Unavailable extends LayerRuntime {
        override async verify() {
          probes++
          throw new LayerError('unknown')
        }
      }
      const runtime = new Unavailable('/unused', () => ({}))
      try {
        expect(await runtime.capabilities(false, true)).toMatchObject({ reason: 'disabled' })
        expect(await runtime.capabilities(true, false)).toMatchObject({ reason: 'unverified' })
        expect(probes).toBe(0)
        expect(await runtime.capabilities(true, true)).toMatchObject({
          reason: 'probe',
          verified: false,
        })
        expect(probes).toBe(1)
      } finally {
        runtime.close()
      }
    },
  )
  it.runIf(process.platform === 'linux' && !!process.getuid?.())(
    'rechecks free space before allocating a workspace after a successful probe',
    async () => {
      class AtCapacity extends LayerRuntime {
        override get verified() {
          return true
        }
        override async ensure() {}
        override async checkCapacity() {
          throw new LayerError('space')
        }
      }
      const runtime = new AtCapacity('/unused', () => ({}))
      try {
        expect(await runtime.capabilities(true, false)).toMatchObject({
          verified: false,
          reason: 'space',
        })
      } finally {
        runtime.close()
      }
    },
  )
  it('classifies store refusal without retrying a failed import', async () => {
    const { cli, calls } = fixture({
      ...ok({}),
      code: 125,
      stderr: JSON.stringify({ error: 'Capacity' }),
    })
    await expect(cli.importSeed(project, '/private/checkout')).rejects.toMatchObject({
      reason: 'space',
    })
    expect(calls).toHaveLength(1)
  })
  it('will not accept a pre-existing project as a fresh seed import', async () => {
    const { cli, calls } = fixture(
      ok({ project, engine: 'sqlite', commit, outcome: 'unchanged', unchanged: true }),
    )
    await expect(cli.importSeed(project, '/private/checkout')).rejects.toMatchObject({
      reason: 'conflict',
    })
    expect(calls).toHaveLength(1)
  })
  it('binds the project, mount and head with argument arrays and no destructive flags', async () => {
    const mount = {
      workspace: handle,
      id,
      path: '/private/view 1',
      branch: 's-one',
      commit,
      outcome: 'mounted',
    }
    const { cli, calls } = fixture(
      ok(mount),
      ok({ items: [{ ...mount, project, sandbox: 'host' }], next_cursor: null, not_listed: [] }),
      ok({ ok: true, outcome: 'unmounted', abort: null, detach: null, cleanup: null }),
    )
    const value = await cli.mount(project, 's-one', 's-one', mount.path)
    expect(value).toEqual({ handle, id, path: mount.path, commit, branch: 's-one' })
    await cli.verifyMount(project, value)
    await cli.unmount(handle)
    expect(calls[0][1]).toEqual([
      'workspace',
      'mount',
      project,
      's-one',
      '--host',
      '--name',
      's-one',
      '--path',
      mount.path,
      '--detail',
      '--json',
    ])
    for (const [file, argv, opts] of calls) {
      expect(file).toBe('/opt/layerfs')
      expect(argv).not.toContain('--force')
      expect(argv).not.toContain('--discard')
      expect(argv).not.toContain('--allow-other')
      expect(opts.env?.LAYERFS_ROOT).toBe('/private/root')
      expect(opts.env?.LAYERFS_CALLER).toMatch(/^tutti-/)
      expect(opts.maxBuffer).toBeGreaterThan(0)
      expect(opts.timeoutMs).toBeGreaterThan(0)
    }
  })
  it('cannot substitute a mount from another generation or use a partial listing', async () => {
    const item = {
      project,
      workspace: handle,
      branch: 's-one',
      sandbox: 'host',
      path: '/mount',
      id,
    }
    const mount = { handle, branch: item.branch, path: item.path, id, commit }
    for (const page of [
      { items: [{ ...item, id: 'ef'.repeat(32) }] },
      { items: [item, item] },
      { items: [item], not_listed: ['host'] },
      { items: [item], next_cursor: 'abc' },
      { items: [{ ...item, project: 'tutti/p-two' }] },
    ]) {
      const { cli } = fixture(
        ok({ not_listed: [], next_cursor: null, ...page }),
        ok({ items: [item], next_cursor: 'abc', not_listed: [] }),
      )
      await expect(cli.verifyMount(project, mount)).rejects.toThrow()
    }
  })
  it('rejects a corrupt answer or an ambiguous receipt without replaying the write', async () => {
    const accepted = {
      outcome: 'committed',
      unchanged: false,
      merged: false,
      overwritten: [],
      commit: '12'.repeat(33),
      parent: commit,
      branch: 's-one',
    }
    for (const result of [
      { ...ok({}), stdout: '{"commit":' },
      { ...ok({}), code: null, failure: 'timeout' as const },
      ok({ ...accepted, merged: true }),
      ok({ ...accepted, parent: 'aa'.repeat(33) }),
      ok({ ...accepted, overwritten: ['/a'] }),
      ok({ ...accepted, commit: 'bad' }),
      { ...ok({}), code: 125, stderr: '{"error":"Unknown","message":"private diagnostic"}' },
    ]) {
      const { cli, calls } = fixture(result)
      await expect(cli.save(handle, 's-one', commit, 'tutti-save')).rejects.toMatchObject({
        reason: 'unknown',
      })
      expect(calls).toHaveLength(1)
      expect(calls[0][1]).toContain('--expected')
    }
  })
  it('does not echo refusal text, repair commands or absolute paths', async () => {
    const { cli, calls } = fixture({
      ...ok({}),
      code: 125,
      stderr: JSON.stringify({
        error: 'Busy',
        message: 'private diagnostic',
        fix: 'run something',
        detail: '/private/data',
      }),
    })
    const error = await cli.unmount(handle).catch((error: unknown) => error)
    expect(error).toMatchObject({ reason: 'busy' })
    expect(JSON.stringify(error)).not.toMatch(/private|something/)
    expect(calls).toHaveLength(1)
  })
  it('does not trust the directory name or another user in the mount table', () => {
    const line =
      '532 42 0:75 / /data/test\\040one rw,nosuid,nodev - fuse.layerfs layerfs rw,user_id=1000,group_id=1000'
    expect(mountIdentity(line, '/data/test one', 1000)).toBe('532:0:75')
    for (const changed of [
      '',
      line.replace('1000', '999'),
      line.replace('test', 'other'),
      line.replace('fuse.layerfs', 'ext4'),
      line + ',allow_other',
      line + '\n' + line,
    ]) {
      expect(mountIdentity(changed, '/data/test one', 1000)).toBeNull()
    }
  })
})
