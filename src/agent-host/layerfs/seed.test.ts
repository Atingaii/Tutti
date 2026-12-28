import { execFile } from 'node:child_process'
import { chmod, mkdir, mkdtemp, readFile, realpath, rm, symlink, writeFile } from 'node:fs/promises'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { promisify } from 'node:util'
import { afterEach, describe, expect, it } from 'vitest'
import { createExec } from '../git/exec'
import { LayerGit, layerEnv, SeedPool, type Seed } from './seed'
import { LayerCli } from './cli'
import { Delivery } from './delivery'

const cleanup: (() => Promise<void>)[] = []
afterEach(async () => {
  for (const remove of cleanup.splice(0)) await remove()
})

async function repo() {
  const base = await realpath(await mkdtemp(join(tmpdir(), 'tutti layer git-')))
  const src = join(base, 'src'),
    target = join(base, 'task')
  const run = createExec(() => layerEnv(process.env))
  cleanup.push(async () => {
    run.killAll()
    await rm(base, { recursive: true, force: true })
  })
  const git = new LayerGit('git', run.exec)
  const cmd = async (cwd: string, ...args: string[]) =>
    (
      await promisify(execFile)(
        'git',
        ['-c', 'user.name=Test', '-c', 'user.email=t@example.invalid', ...args],
        { cwd, env: layerEnv(process.env) },
      )
    ).stdout.trim()
  await mkdir(src)
  await mkdir(target)
  await cmd(src, 'init', '-b', 'main', '--template=')
  await writeFile(join(src, 'a.txt'), 'one\n')
  await writeFile(join(src, '.gitignore'), 'ignored\n')
  await cmd(src, 'add', '.')
  await cmd(src, 'commit', '-m', 'base')
  const source = await git.source(src)
  return { cmd, base, src, target, git, source }
}

describe.runIf(process.platform === 'linux')('isolated Git seed and delivery', () => {
  it('rejects a different Git tip observed while reading the file status', async () => {
    const { src, cmd } = await repo()
    const runner = createExec(() => layerEnv(process.env))
    class MovingGit extends LayerGit {
      override async text(cwd: string, args: string[], input?: string) {
        if (args[0] === 'status') await cmd(cwd, 'commit', '--allow-empty', '-m', 'next')
        return super.text(cwd, args, input)
      }
    }
    try {
      const changing = new MovingGit('git', runner.exec)
      await expect(changing.status(src)).rejects.toMatchObject({ reason: 'stale' })
    } finally {
      runner.killAll()
    }
  })

  it('distinguishes clean, ignored, untracked, staged and detached snapshots', async () => {
    const { git, src, source, cmd } = await repo()
    const initial = { head: source.oid, branch: 'main', dirty: false }
    expect(await git.status(src)).toEqual(initial)
    await writeFile(join(src, 'ignored'), 'skip')
    expect(await git.status(src)).toEqual(initial)
    await writeFile(join(src, '# branch.head other'), 'untracked')
    expect(await git.status(src)).toEqual({ ...initial, dirty: true })
    await cmd(src, 'add', '.')
    expect(await git.status(src)).toEqual({ ...initial, dirty: true })
    await cmd(src, 'commit', '-m', 'track')
    const tip = await cmd(src, 'rev-parse', 'HEAD')
    await cmd(src, 'switch', '--detach')
    expect(await git.status(src)).toEqual({ head: tip, branch: '', dirty: false })
    await cmd(src, 'mv', 'a.txt', 'renamed')
    expect(await git.status(src)).toEqual({ head: tip, branch: '', dirty: true })
  })

  it.each(['checkout', 'import'])(
    'retries only the disposable work after an interrupted %s',
    async (step) => {
      const { cmd, src, target, git, source } = await repo()
      const records = new Map<string, Seed>()
      let interrupted = false
      const open = () =>
        new SeedPool(
          'host',
          target,
          (key) => records.get(key),
          async (seed) => {
            records.set(seed.key, seed)
            if (step === 'checkout' && !interrupted) {
              interrupted = true
              await cmd(src, 'switch', '-c', 'moved')
              await cmd(src, 'commit', '--allow-empty', '-m', 'moved')
            }
          },
        )
      const base = 'a1'.repeat(33)
      let imports = 0
      const cli = new LayerCli('/opt/layerfs', target, async (_file, args) => {
        if (args[1] === 'init') {
          imports++
          if (step === 'import')
            return { code: null, failure: 'timeout', message: '', stderr: '', stdout: '' }
        }
        const reply = {
          project: args[2],
          engine: 'sqlite',
          machine: 'linux-host',
          branch: 'main',
          commit: base,
          state: 'ready',
          outcome: 'created',
          unchanged: false,
        }
        return { code: 0, failure: null, message: '', stderr: '', stdout: JSON.stringify(reply) }
      })
      await expect(open().prepare(git, cli, source)).rejects.toMatchObject({
        reason: step === 'checkout' ? 'base' : 'unknown',
      })
      if (step === 'checkout') {
        expect(imports).toBe(0)
        await cmd(src, 'switch', 'main')
        await expect(open().prepare(git, cli, source)).resolves.toMatchObject({ base })
        await expect(open().prepare(git, cli, source)).resolves.toMatchObject({ base })
      } else
        await expect(open().prepare(git, cli, source)).rejects.toMatchObject({ reason: 'unknown' })
      expect(imports).toBe(1)
    },
  )

  it('copies a fixed commit with no worktree, index, remotes or external configuration from the source', async () => {
    const { src, cmd, target, source, git } = await repo()
    await cmd(src, 'remote', 'add', 'origin', 'https://example.invalid/no')
    await writeFile(join(src, 'a.txt'), 'staged')
    await cmd(src, 'add', 'a.txt')
    await writeFile(join(src, 'a.txt'), 'dirty')
    await writeFile(join(src, 'ignored'), 'file')
    await writeFile(join(src, 'b.txt'), 'other')
    await git.checkout(source, target)
    expect(await cmd(target, 'remote')).toBe('')
    expect(await cmd(target, 'status', '--porcelain', '--ignored')).toBe('')
    expect(await readFile(join(target, 'a.txt'), 'utf8')).toBe('one\n')
    expect(await cmd(target, 'rev-parse', 'HEAD')).toBe(source.oid)
    await git.startBranch(target, 'tutti/one', source.oid)
    await writeFile(join(target, 'a.txt'), 'staged')
    await cmd(target, 'add', 'a.txt')
    await writeFile(join(target, 'a.txt'), 'later')
    await git.startBranch(target, 'tutti/next', source.oid)
    expect(await cmd(target, 'show', ':a.txt')).toBe('staged')
    expect(await readFile(join(target, 'a.txt'), 'utf8')).toBe('later')
    expect(await cmd(src, 'show', ':a.txt')).toBe('staged')
    expect(await readFile(join(src, 'a.txt'), 'utf8')).toBe('dirty')
  })
  it('refuses invalid sources, linked worktrees, external object databases and a moved head', async () => {
    const { base, src, cmd, source, target, git } = await repo()
    await cmd(src, 'worktree', 'add', '--detach', join(base, 'linked'))
    await expect(git.source(join(base, 'linked'))).rejects.toMatchObject({ reason: 'repository' })
    await cmd(src, 'commit', '--allow-empty', '-m', 'changed')
    await expect(git.checkout(source, target)).rejects.toMatchObject({ reason: 'base' })
    await writeFile(join(src, '.git', 'objects', 'info', 'alternates'), '/tmp/nowhere\n')
    await expect(git.source(src)).rejects.toMatchObject({ reason: 'unsafe' })
  })
  it.each(['.env', 'id_rsa', '.gitattributes', 'pointer', 'bad-link'])(
    'rejects an unsafe tracked %s before import',
    async (name) => {
      const { src, cmd, target, git } = await repo()
      if (name === 'bad-link') await symlink('../../other', join(src, name))
      else
        await writeFile(
          join(src, name),
          name === '.gitattributes'
            ? '*.txt filter=external\n'
            : name === 'pointer'
              ? 'version https://git-lfs.github.com/spec/v1\noid sha256:' +
                'f'.repeat(64) +
                '\nsize 3\n'
              : 'private\n',
        )
      await cmd(src, 'add', '.')
      await cmd(src, 'commit', '-m', 'unsafe fixture')
      await expect(
        git.source(src).then((source) => git.checkout(source, target)),
      ).rejects.toMatchObject({ reason: 'unsafe' })
    },
  )
  it('scrubs inherited environment overrides before resolving objects', () => {
    expect(
      layerEnv({
        HOME: '/private',
        PATH: '/usr/bin:.:relative',
        GIT_DIR: 'other',
        GIT_WORK_TREE: 'other',
        GIT_CONFIG_COUNT: '1',
        GIT_CONFIG_VALUE_0: 'other',
        SSH_AUTH_SOCK: 'test',
      }),
    ).toEqual({ HOME: '/private', PATH: '/usr/bin' })
  })
  it('delivers an exact tree to a create-only ref and preserves a dirty source and FETCH_HEAD', async () => {
    const { src, cmd, base, target, source, git } = await repo()
    await git.checkout(source, target)
    await git.startBranch(target, 'tutti/one', source.oid)
    const delivery = new Delivery(git, base)
    const input = {
      source,
      target,
      branch: 'tutti/one',
      generation: 1,
      binding: 'one',
      owner: 'host',
    }
    await expect(delivery.preview(input)).rejects.toMatchObject({ reason: 'empty' })
    await writeFile(join(target, 'empty'), '')
    await expect(delivery.preview(input)).rejects.toMatchObject({ reason: 'dirty' })
    await writeFile(join(target, 'binary'), Buffer.from([0, 255, 1]))
    await chmod(join(target, 'a.txt'), 0o755)
    await cmd(target, 'rm', '.gitignore')
    await cmd(target, 'add', '.')
    await cmd(target, 'commit', '-m', 'deliver')
    await writeFile(join(src, 'a.txt'), 'staged')
    await cmd(src, 'add', 'a.txt')
    await writeFile(join(src, 'a.txt'), 'dirty')
    await writeFile(join(src, '.git/FETCH_HEAD'), 'keep')
    const preview = await delivery.preview(input)
    expect(preview.files).toEqual([
      { path: '.gitignore', change: 'deleted' },
      { path: 'a.txt', change: 'mode' },
      { path: 'binary', change: 'added' },
      { path: 'empty', change: 'added' },
    ])
    const candidate = delivery.claim(input, preview.token)
    expect(() => delivery.claim(input, preview.token)).toThrow()
    await delivery.publish(input, candidate, async () => {})
    expect(await cmd(src, 'rev-parse', preview.branch)).toBe(await cmd(target, 'rev-parse', 'HEAD'))
    expect(await cmd(src, 'ls-tree', '-r', preview.branch)).toBe(
      await cmd(target, 'ls-tree', '-r', 'HEAD'),
    )
    expect(await cmd(src, 'branch', '--show-current')).toBe('main')
    expect(await cmd(src, 'rev-parse', 'HEAD')).toBe(source.oid)
    expect(await cmd(src, 'show', ':a.txt')).toBe('staged')
    expect(await readFile(join(src, 'a.txt'), 'utf8')).toBe('dirty')
    expect(await readFile(join(src, '.git/FETCH_HEAD'), 'utf8')).toBe('keep')
    await expect(delivery.publish(input, candidate, async () => {})).rejects.toMatchObject({
      reason: 'conflict',
    })
  })
  it('reviews the selected ref even while another branch is checked out', async () => {
    const { cmd, src, base, target, git } = await repo()
    await cmd(src, 'branch', 'release')
    const source = await git.source(src, 'release')
    await git.checkout(source, target)
    await git.startBranch(target, 'tutti/one', source.oid)
    await cmd(target, 'commit', '--allow-empty', '-m', 'next')
    await cmd(src, 'commit', '--allow-empty', '-m', 'on main')
    const main = await cmd(src, 'rev-parse', 'HEAD')
    const delivery = new Delivery(git, base)
    const input = {
      source,
      target,
      branch: 'tutti/one',
      generation: 2,
      binding: 'one',
      owner: 'host',
    }
    const preview = await delivery.preview(input)
    expect(preview).toMatchObject({ sourceHead: source.oid, diverged: false })
    expect(() =>
      delivery.claim({ ...input, source: { ...source, branch: 'main' } }, preview.token),
    ).toThrow()
    const candidate = delivery.claim(input, preview.token)
    await expect(
      delivery.publish(input, candidate, async () => {
        await cmd(src, 'branch', '-f', 'release', 'main')
      }),
    ).rejects.toMatchObject({ reason: 'stale' })
    expect(await cmd(src, 'branch', '--list', preview.branch)).toBe('')

    const fresh = await delivery.preview(input)
    expect(fresh).toMatchObject({ sourceHead: main, diverged: true })
    await delivery.publish(input, delivery.claim(input, fresh.token), async () => {})
    expect(await cmd(src, 'rev-parse', fresh.branch)).toBe(fresh.tip)
    expect(await cmd(src, 'rev-parse', 'release')).toBe(main)
    expect(await cmd(src, 'rev-parse', 'HEAD')).toBe(main)
    expect(await cmd(src, 'branch', '--show-current')).toBe('main')
  })

  it('does not lock the same ref twice when the selected source is checked out', async () => {
    const { cmd, src, base, target, git } = await repo()
    const source = await git.source(src, 'main')
    await git.checkout(source, target)
    await git.startBranch(target, 'tutti/one', source.oid)
    await cmd(target, 'commit', '--allow-empty', '-m', 'next')
    const delivery = new Delivery(git, base)
    const input = {
      source,
      target,
      branch: 'tutti/one',
      generation: 1,
      binding: 'one',
      owner: 'host',
    }
    const preview = await delivery.preview(input)
    await delivery.publish(input, delivery.claim(input, preview.token), async () => {})
    expect(await cmd(src, 'rev-parse', preview.branch)).toBe(preview.tip)
    expect(await cmd(src, 'rev-parse', 'HEAD')).toBe(source.oid)
  })

  it('reserves a new review ref only if the selected source still matches at commit time', async () => {
    const { cmd, src, base, target, git } = await repo()
    await cmd(src, 'branch', 'release')
    const source = await git.source(src, 'release')
    await cmd(src, 'commit', '--allow-empty', '-m', 'on main')
    await git.checkout(source, target)
    await git.startBranch(target, 'tutti/one', source.oid)
    await cmd(target, 'commit', '--allow-empty', '-m', 'next')
    const runner = createExec(() => layerEnv(process.env))
    class MovingGit extends LayerGit {
      override async run(cwd: string, args: string[], stdin?: string, allowed?: number[]) {
        if (cwd === src && args[0] === 'update-ref')
          await cmd(src, 'branch', '-f', 'release', 'main')
        return super.run(cwd, args, stdin, allowed)
      }
    }
    try {
      const delivery = new Delivery(new MovingGit('git', runner.exec), base)
      const input = {
        source,
        target,
        branch: 'tutti/one',
        generation: 1,
        binding: 'one',
        owner: 'host',
      }
      const preview = await delivery.preview(input)
      await expect(
        delivery.publish(input, delivery.claim(input, preview.token), async () => {}),
      ).rejects.toMatchObject({ reason: 'stale' })
      expect(await cmd(src, 'rev-parse', 'release')).toBe(await cmd(src, 'rev-parse', 'HEAD'))
      expect(await cmd(src, 'branch', '--list', preview.branch)).toBe('')
    } finally {
      runner.killAll()
    }
  })

  it('binds confirmation to owner, generation, checkout tip and both repository identities', async () => {
    const { cmd, src, base, target, source, git } = await repo()
    await git.checkout(source, target)
    await git.startBranch(target, 'tutti/one', source.oid)
    await cmd(target, 'commit', '--allow-empty', '-m', 'next')
    const delivery = new Delivery(git, base)
    const input = {
      source,
      target,
      branch: 'tutti/one',
      generation: 2,
      binding: 'one',
      owner: 'host',
    }
    const preview = await delivery.preview(input)
    expect(() => delivery.claim({ ...input, owner: 'other' }, preview.token)).toThrow()
    expect(() => delivery.claim({ ...input, generation: 1 }, preview.token)).toThrow()
    const candidate = delivery.claim(input, preview.token)
    await cmd(src, 'commit', '--allow-empty', '-m', 'moved')
    await expect(delivery.publish(input, candidate, async () => {})).rejects.toMatchObject({
      reason: 'stale',
    })
    expect(await cmd(src, 'branch', '--list', preview.branch)).toBe('')
  })
})
