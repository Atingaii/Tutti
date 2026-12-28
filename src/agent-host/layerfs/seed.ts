import { safeRelative, privatePath } from './paths'
import { createHash } from 'node:crypto'
import { lstat, mkdtemp, readlink, realpath, rm } from 'node:fs/promises'
import { dirname, isAbsolute, join, resolve } from 'node:path'
import type { Exec } from '../git/exec'
import { isInside } from '../paths'
import type { LayerCli } from './cli'
import { isOid, LayerError, requireLayer } from './failure'

export function digest(...values: unknown[]): string {
  return createHash('sha256').update(JSON.stringify(values)).digest('hex')
}

/** This runner must not inherit a harness's repository, helpers, tokens or environment overrides. */
export function layerEnv(env: NodeJS.ProcessEnv): NodeJS.ProcessEnv {
  return { HOME: env.HOME, PATH: (env.PATH ?? '').split(':').filter(isAbsolute).join(':') }
}

export interface Source {
  path: string
  repoKey: string
  oid: string
  branch?: string
}

export interface Seed {
  key: string
  project: string
  oid: string
  repoKey: string
  base?: string
  checkout?: true
}

type PreparedSeed = Seed & { base: string }

const excludedConfig =
  /^(?:include(?:if)?\.|url\.|filter\.|extensions\.(?!objectformat$)|core\.(?:worktree|alternateRefsCommand|sparsecheckout)|remote\..*\.(?:promisor|partialclonefilter|uploadpack|vcs)|submodule\.|fetch\.negotiationtip)/i

export async function exists(path: string) {
  try {
    await lstat(path)
    return true
  } catch (e) {
    if ((e as NodeJS.ErrnoException).code === 'ENOENT') return false
    throw e
  }
}

export interface GitEntry {
  mode: string
  oid: string
}
const lockfile =
  /(?:^|\/)(?:package\.json|(?:package-lock|composer\.lock)\.json|pnpm-lock\.yaml|yarn\.lock|Cargo\.lock|go\.sum|uv\.lock|poetry\.lock|bun\.lockb?|Gemfile\.lock)$/

export class LayerGit {
  constructor(
    private readonly binary: string,
    private readonly exec: Exec,
    private readonly signal?: AbortSignal,
  ) {}

  async run(cwd: string, args: string[], input?: string, allowed: number[] = [0]) {
    const result = await this.exec(
      this.binary,
      [
        '-c',
        'core.hooksPath=/dev/null',
        '-c',
        'gc.auto=0',
        '-c',
        'maintenance.auto=false',
        '-c',
        'submodule.recurse=false',
        '-c',
        'fetch.prune=false',
        '-c',
        'fetch.writeCommitGraph=false',
        '-c',
        'fetch.fsckObjects=true',
        '-c',
        'fetch.parallel=1',
        '-c',
        'pack.threads=1',
        ...args,
      ],
      {
        cwd,
        timeoutMs: args.includes('fetch') ? 240_000 : 45_000,
        maxBuffer: 16 * 1024 * 1024,
        signal: this.signal,
        input,
        env: {
          GIT_CEILING_DIRECTORIES: dirname(cwd),
          GIT_CONFIG_NOSYSTEM: '1',
          GIT_CONFIG_GLOBAL: '/dev/null',
          GIT_ATTR_NOSYSTEM: '1',
          GIT_NO_LAZY_FETCH: '1',
          GIT_ALLOW_PROTOCOL: 'file',
          GIT_NO_REPLACE_OBJECTS: '1',
          GIT_TERMINAL_PROMPT: '0',
          GIT_OPTIONAL_LOCKS: '0',
        },
      },
    )
    if (result.failure)
      throw new LayerError(
        result.failure === 'max-buffer'
          ? 'limit'
          : result.failure === 'not-found'
            ? 'git'
            : 'unknown',
      )
    requireLayer(result.code !== null && allowed.includes(result.code), 'git')
    return { text: result.stdout, code: result.code }
  }
  async text(cwd: string, args: string[], input?: string) {
    return (await this.run(cwd, args, input)).text.replace(/\n$/, '')
  }
  async source(folder: string, branch?: string): Promise<Source> {
    const path = await realpath(folder)
    requireLayer(path === resolve(folder) && path !== '/' && !/[\r\n]/.test(path), 'repository')
    const gitDir = join(path, '.git')
    const stats = await lstat(gitDir).catch(() => null)
    requireLayer(stats !== null && stats.isDirectory(), 'repository')
    for (const file of [
      'shallow',
      'commondir',
      'objects/info/alternates',
      'objects/info/http-alternates',
      'info/grafts',
      'modules',
    ]) {
      requireLayer(!(await exists(join(gitDir, file))), 'unsafe')
    }
    for (const item of ['objects', 'refs', 'config', 'HEAD']) {
      const name = join(gitDir, item)
      requireLayer((await realpath(name)) === name, 'unsafe')
    }
    const keys = await this.text(path, [
      'config',
      '--local',
      '--no-includes',
      '--name-only',
      '-z',
      '--list',
    ])
    requireLayer(!keys.split('\0').some((key) => excludedConfig.test(key)), 'unsafe')
    if (branch !== undefined) {
      requireLayer(
        !!branch && !branch.startsWith('-') && branch.length <= 255 && !branch.includes('@{'),
        'base',
      )
      await this.run(path, ['check-ref-format', 'refs/heads/' + branch])
    }
    const meta = [path, gitDir, 'sha1', 'false', ''].join('\n')
    const result = await this.run(
      path,
      [
        'rev-parse',
        '--show-toplevel',
        '--absolute-git-dir',
        '--show-object-format',
        '--is-bare-repository',
        '--quiet',
        '--verify',
        '--end-of-options',
        (branch ? 'refs/heads/' + branch : 'HEAD') + '^{commit}',
      ],
      undefined,
      [0, 1],
    )
    requireLayer(result.text.startsWith(meta), 'repository')
    const oid = result.text.slice(meta.length).replace(/\n$/, '')
    requireLayer(result.code === 0 && isOid(oid), 'base')
    return {
      path,
      repoKey: digest(gitDir, stats.dev, stats.ino),
      oid,
      ...(branch ? { branch } : {}),
    }
  }
  async validate(source: Source) {
    const live = await this.source(source.path, source.branch)
    requireLayer(live.repoKey === source.repoKey, 'repository')
    requireLayer(live.oid === source.oid, 'base')
  }
  async tree(cwd: string, oid: string): Promise<Map<string, GitEntry>> {
    requireLayer(isOid(oid), 'base')
    const raw = await this.text(cwd, ['ls-tree', '-rz', '--full-tree', oid])
    const entries = new Map<string, GitEntry>()
    for (const row of raw.split('\0')) {
      if (!row) continue
      const match = /^(100644|100755|120000) blob ([a-f0-9]{40})\t([\s\S]+)$/.exec(row)
      requireLayer(
        match &&
          safeRelative(match[3]) &&
          !privatePath(match[3]) &&
          !/(?:^|\/)(?:\.gitmodules|node_modules)(?:\/|$)/i.test(match[3]) &&
          !entries.has(match[3]),
        'unsafe',
      )
      entries.set(match[3], { mode: match[1], oid: match[2] })
    }
    return entries
  }
  async key(source: Source, host: string) {
    const tree = await this.tree(source.path, source.oid)
    const locks = [...tree].filter(([path]) => lockfile.test(path))
    const git = await this.text(source.path, ['--version'])
    return digest(
      'tutti-source-only-v1',
      host,
      process.getuid?.(),
      source.repoKey,
      source.oid,
      process.platform,
      process.arch,
      process.versions.node,
      git,
      'package-manager:none',
      locks,
    )
  }
  async fetch(cwd: string, source: string, oid: string) {
    requireLayer(isAbsolute(source) && isOid(oid), 'base')
    await this.run(cwd, [
      'fetch',
      '--no-tags',
      '--no-write-fetch-head',
      '--no-recurse-submodules',
      '--no-auto-maintenance',
      '--no-prune',
      '--',
      source,
      oid,
    ])
  }
  async checkout(source: Source, target: string) {
    await this.validate(source)
    await this.run(target, ['init', '--template=', '--object-format=sha1', '-b', 'main'])
    await this.fetch(target, source.path, source.oid)
    const tree = await this.tree(target, source.oid)
    await this.run(target, ['read-tree', source.oid])
    if (tree.size) {
      const attrs = await this.text(
        target,
        ['check-attr', '--cached', '--stdin', '-z', 'filter'],
        [...tree.keys()].join('\0') + '\0',
      )
      const fields = attrs.split('\0')
      requireLayer(
        fields.length === 3 * tree.size + 1 &&
          fields.every((field, i) => i % 3 !== 2 || field === 'unspecified' || field === 'unset'),
        'unsafe',
      )
      const pointers = await this.run(
        target,
        [
          'grep',
          '--cached',
          '--threads=1',
          '-I',
          '-q',
          '-e',
          '^version https://git-lfs[.]github[.]com/spec/v1$',
          '--',
        ],
        undefined,
        [0, 1],
      )
      requireLayer(pointers.code === 1, 'unsafe')
    }
    await this.run(target, ['checkout-index', '--all'])
    await this.run(target, ['switch', '--detach', source.oid])
    for (const [name, entry] of tree)
      if (entry.mode === '120000') {
        const link = join(target, name)
        const dest = await readlink(link)
        const actual = await realpath(link).catch(() => null)
        requireLayer(
          !isAbsolute(dest) &&
            actual &&
            isInside(actual, target, 'linux') &&
            safeRelative(actual.slice(target.length + 1)),
          'unsafe',
        )
      }
    const copy = await this.status(target)
    requireLayer(copy.head === source.oid && !copy.dirty, 'unsafe')
    await this.validate(source)
  }
  async status(cwd: string) {
    const source = await this.source(cwd)
    // Read the branch and changes together. A concurrent commit must not leave an
    // earlier tip paired with a newer clean worktree in the delivery preview.
    const status = await this.text(cwd, [
      'status',
      '--porcelain=v2',
      '--branch',
      '--no-ahead-behind',
      '-z',
      '--untracked-files=normal',
      '--ignore-submodules=none',
    ])
    let tip: string | undefined
    let branch: string | undefined
    let offset = 0
    while (status.startsWith('# ', offset)) {
      const end = status.indexOf('\0', offset)
      requireLayer(end >= 0, 'git')
      const header = status.slice(offset, end)
      if (header.startsWith('# branch.oid ')) tip = header.slice('# branch.oid '.length)
      if (header.startsWith('# branch.head ')) branch = header.slice('# branch.head '.length)
      offset = end + 1
    }
    requireLayer(isOid(tip) && branch, 'git')
    requireLayer(tip === source.oid, 'stale')
    return {
      head: tip,
      branch: branch === '(detached)' ? '' : branch,
      dirty: offset !== status.length,
    }
  }
  async startBranch(target: string, branch: string, oid: string) {
    requireLayer(/^tutti\/[a-z0-9-]+$/.test(branch) && isOid(oid), 'base')
    const before = await this.source(target)
    requireLayer(before.oid === oid, 'base')
    // Move only the symbolic HEAD. A checkpoint may contain both staged and unstaged edits.
    const ref = 'refs/heads/' + branch
    await this.run(target, ['update-ref', '--no-deref', ref, oid, ''])
    await this.run(target, ['symbolic-ref', 'HEAD', ref])
  }
}

export class SeedPool {
  private readonly preparing = new Map<string, Promise<PreparedSeed>>()
  constructor(
    private readonly host: string,
    private readonly dir: string,
    private readonly read: (key: string) => Seed | undefined,
    private readonly write: (seed: Seed) => Promise<void>,
  ) {}
  async prepare(git: LayerGit, cli: LayerCli, source: Source) {
    // Concurrent launches from the same immutable tree share the directory scan as well
    // as the import. Each waiter still validates the particular source ref it selected.
    const tree = digest(source.repoKey, source.oid)
    const active = this.preparing.get(tree)
    if (active) {
      const shared = await active
      await git.validate(source)
      return shared
    }
    const init = git.key(source, this.host).then((key) => this.import(git, cli, source, key))
    this.preparing.set(tree, init)
    try {
      return await init
    } finally {
      this.preparing.delete(tree)
    }
  }
  private async import(
    git: LayerGit,
    cli: LayerCli,
    source: Source,
    key: string,
  ): Promise<PreparedSeed> {
    const project = 'tutti/p-' + key.slice(0, 30)
    const existing = this.read(key)
    const seed: Seed = { key, project, oid: source.oid, repoKey: source.repoKey }
    let base = existing?.base
    if (existing) {
      requireLayer(
        existing.project === project &&
          existing.key === key &&
          existing.oid === source.oid &&
          existing.repoKey === source.repoKey,
        'index',
      )
      // A failed checkout has touched only our disposable Git directory. After invoking
      // project init, a lost answer has no authoritative receipt we can safely adopt.
      requireLayer(base || existing.checkout, 'unknown')
    }
    if (!base) {
      const folder = await mkdtemp(join(this.dir, 'seed-'))
      try {
        await this.write({ ...seed, checkout: true })
        await git.checkout(source, folder)
        await this.write(seed)
        base = await cli.importSeed(project, folder)
        await this.write({ ...seed, base })
      } finally {
        // Only this disposable Git checkout is removed. Mounts live in a different directory.
        await rm(folder, { recursive: true, force: true })
      }
    }
    requireLayer(
      (await cli.project(project)) === base && (await cli.head(project, 'main')) === base,
      'base',
    )
    await git.validate(source)
    return { ...seed, base }
  }
}
