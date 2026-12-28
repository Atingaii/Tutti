import { randomUUID } from 'node:crypto'
import { constants } from 'node:fs'
import {
  access,
  lstat,
  mkdir,
  open,
  readFile,
  realpath,
  readdir,
  rmdir,
  statfs,
  unlink,
  writeFile,
} from 'node:fs/promises'
import { isAbsolute, join } from 'node:path'
import { LAYERFS_RELEASE, type LayerCapability } from '@shared/layerfs'
import { findCommand, isExecutableFile } from '../find-command'
import { createExec } from '../git/exec'
import { readMemory } from '../idle-release'
import { isInside } from '../paths'
import { LayerCli, mountIdentity, type Mount } from './cli'
import { LayerError, layerReason, requireLayer } from './failure'
import { exists, layerEnv, LayerGit } from './seed'
import { Delivery } from './delivery'

export interface Mounted extends Mount {
  identity: string
  bottom: string
}

const uid = () => process.getuid?.() ?? 0

export async function privateDirectory(path: string, create: boolean) {
  if (create) await mkdir(path, { mode: 0o700, recursive: true })
  const stat = await lstat(path)
  requireLayer(
    stat.isDirectory() &&
      stat.uid === uid() &&
      (stat.mode & 0o077) === 0 &&
      (await realpath(path)) === path,
    'home',
  )
}

export async function actualMount(path: string) {
  return mountIdentity(await readFile('/proc/self/mountinfo', 'utf8'), path, uid())
}

export class LayerRuntime {
  readonly root: string
  readonly views: string
  readonly staging: string
  private confirmed = false
  private active?: Promise<void>
  private verifying?: Promise<void>
  private fingerprint?: string
  private readonly runner = createExec(() => layerEnv(this.env()), { maxConcurrency: 3 })
  private tools?: { cli: LayerCli; git: LayerGit; delivery: Delivery; binary: string }

  constructor(
    data: string,
    private readonly env: () => NodeJS.ProcessEnv,
  ) {
    this.root = join(data, 'layerfs')
    this.views = join(this.root, 'views')
    this.staging = join(this.root, 'staging')
  }
  get verified() {
    return this.confirmed
  }
  get cli() {
    requireLayer(this.tools, 'unverified')
    return this.tools.cli
  }
  get git() {
    requireLayer(this.tools, 'unverified')
    return this.tools.git
  }
  get delivery() {
    requireLayer(this.tools, 'unverified')
    return this.tools.delivery
  }

  accepts(project: string) {
    return (
      project !== this.root &&
      !isInside(project, this.root, 'linux') &&
      !isInside(this.root, project, 'linux')
    )
  }

  private async signature(file: string) {
    const stat = await lstat(file)
    requireLayer(
      stat.isFile() && (stat.uid === 0 || stat.uid === uid()) && (stat.mode & 0o022) === 0,
      'cli',
    )
    return [file, stat.dev, stat.ino, stat.mtimeMs, stat.ctimeMs, stat.size].join(':')
  }

  // Existing mounts must remain readable for recovery even on a nearly full volume.
  async checkCapacity(allocating = true) {
    const fs = await statfs(this.root)
    requireLayer([0xef53, 0x58465342, 0x9123683e].includes(fs.type >>> 0), 'filesystem')
    if (!allocating) return
    requireLayer(fs.bavail * fs.bsize >= 512 * 1024 * 1024, 'space')
    // Linux reports machine-wide availability in meminfo even in a limited user service.
    const memory = await readMemory('linux').catch(() => null)
    const limit = process.constrainedMemory()
    requireLayer(
      memory?.state !== 'critical' && (!limit || process.availableMemory() >= limit / 10),
      'pressure',
    )
  }

  private async prepare(create: boolean) {
    requireLayer(process.platform === 'linux', 'unsupported')
    requireLayer(uid() > 0 && process.geteuid?.() === uid(), 'root')
    const config = this.env()
    const override = config.TUTTI_LAYERFS_BIN
    requireLayer(override === undefined || isAbsolute(override), 'cli')
    const options = {
      platform: 'linux' as const,
      env: layerEnv(config),
      isExecutable: (name: string) => isExecutableFile(name, 'linux'),
    }
    const cliPath = await findCommand(override ?? 'layerfs', options)
    requireLayer(cliPath, 'cli')
    const binary = await realpath(cliPath)
    const signature = await this.signature(binary)
    requireLayer(await findCommand('fusermount3', options), 'fuse')
    await access('/dev/fuse', constants.R_OK | constants.W_OK).catch(() => {
      throw new LayerError('fuse')
    })
    const gitPath = await findCommand('git', options)
    requireLayer(gitPath, 'git')
    await privateDirectory(this.root, create)
    await this.checkCapacity(create)
    const cli = new LayerCli(binary, this.root, this.runner.exec)
    await cli.version()
    const home = (await exists(join(this.root, 'layerfs.json')))
      ? this.root
      : join(this.root, 'home')
    if (await exists(home)) await privateDirectory(home, false)
    await cli.home(home, create)
    await privateDirectory(home, false)
    await cli.store('tutti', create)
    await privateDirectory(this.views, create)
    await privateDirectory(this.staging, create)
    const git = new LayerGit(gitPath, this.runner.exec)
    this.tools = { cli, git, delivery: new Delivery(git, this.staging), binary }
    this.fingerprint = signature
  }
  async ensure(create = false) {
    if (!this.tools && !this.active) {
      this.active = this.prepare(create).finally(() => {
        this.active = undefined
      })
    }
    await this.active
    requireLayer(this.tools, 'unverified')
    if ((await this.signature(this.tools.binary)) !== this.fingerprint) {
      this.confirmed = false
      this.tools = undefined
      throw new LayerError('version')
    }
  }
  async verify() {
    if (!this.verifying)
      this.verifying = this.probe().finally(() => {
        this.verifying = undefined
      })
    return this.verifying
  }
  async capabilities(
    enabled: boolean,
    verify: boolean,
    project?: string,
    branch?: string,
  ): Promise<LayerCapability> {
    const base: LayerCapability = { protocol: 1, enabled, verified: false }
    if (!enabled) return { ...base, reason: 'disabled' }
    if (process.platform !== 'linux') return { ...base, reason: 'unsupported' }
    if (uid() === 0) return { ...base, reason: 'root' }
    try {
      if (verify && !this.verified) {
        try {
          await this.verify()
        } catch (error) {
          const reason = layerReason(error)
          return { ...base, reason: reason === 'unknown' || reason === 'mount' ? 'probe' : reason }
        }
      }
      if (!this.verified) return { ...base, reason: 'unverified' }
      await this.ensure()
      await this.checkCapacity()
      base.verified = true
      base.version = LAYERFS_RELEASE
      if (project) {
        requireLayer(this.accepts(project), 'repository')
        const source = await this.git.source(project, branch)
        base.baseOid = source.oid
        base.baseBranch =
          source.branch ??
          ((await this.git.text(project, ['branch', '--show-current'])) || undefined)
      }
      return base
    } catch (error) {
      return { ...base, reason: layerReason(error) }
    }
  }

  async mount(
    cli: LayerCli,
    project: string,
    branch: string,
    commit: string,
    name: string,
  ): Promise<Mounted> {
    requireLayer(/^[a-z][a-z0-9-]{1,60}$/.test(name), 'mount')
    const path = join(this.views, name)
    await privateDirectory(this.views, false)
    await mkdir(path, { mode: 0o700 })
    const bottom = await open(
      path,
      constants.O_RDONLY | constants.O_NOFOLLOW | constants.O_DIRECTORY,
    )
    try {
      const original = await bottom.stat()
      requireLayer(
        original.uid === uid() &&
          (original.mode & 0o777) === 0o700 &&
          !(await readdir(path)).length,
        'mount',
      )
      const backing = original.dev + ':' + original.ino
      const live = await cli
        .mount(project, branch, name, path)
        .finally(async () => {
          // The fd still points to the covered directory. A lost mount must not leave a writable cwd.
          await bottom.chmod(0o500)
        })
        .catch(async (error: unknown) => {
          // A rejected mount can leave a private, empty directory. A live or uncertain view stays put.
          await this.removeBacking(path, backing).catch(() => {})
          throw error
        })
      requireLayer(live.commit === commit, 'conflict')
      const identity = await actualMount(path)
      requireLayer(identity && (await lstat(path)).dev !== original.dev, 'mount')
      const result = { ...live, identity, bottom: backing }
      await this.check(project, result)
      return result
    } finally {
      await bottom.close()
    }
  }

  async check(project: string, mount: Mounted) {
    requireLayer(
      mount.path === join(this.views, mount.handle.slice(5)) &&
        mount.handle.startsWith('host:') &&
        (await actualMount(mount.path)) === mount.identity,
      'mount',
    )
    await this.cli.verifyMount(project, mount)
    const state = await this.cli.status(mount)
    requireLayer((await actualMount(mount.path)) === mount.identity, 'mount')
    return state
  }

  async unmount(project: string, mount: Mounted) {
    const status = await this.check(project, mount)
    requireLayer(!status.partial && !status.dirty, 'dirty')
    requireLayer((await this.cli.changes(mount.handle)).length === 0, 'dirty')
    requireLayer((await this.cli.head(project, mount.branch)) === mount.commit, 'conflict')
    requireLayer((await actualMount(mount.path)) === mount.identity, 'mount')
    await this.cli.unmount(mount.handle)
    await this.removeBacking(mount.path, mount.bottom)
  }

  private async removeBacking(path: string, expected: string) {
    requireLayer((await actualMount(path)) === null, 'mount')
    const stat = await lstat(path)
    requireLayer(
      stat.isDirectory() && stat.dev + ':' + stat.ino === expected && (stat.mode & 0o777) === 0o500,
      'mount',
    )
    await rmdir(path)
  }

  // A synthetic save can succeed even if its response never arrives. Recover only that exact
  // receipt for normal unmount. Never replay a save or discard an uncertain or dirty directory.
  private async releaseProbe(project: string, mount: Mounted) {
    const commit = await this.cli.head(project, mount.branch)
    if (commit !== mount.commit) {
      const receipt = await this.cli.receipt(project, commit)
      requireLayer(
        receipt.parent === mount.commit &&
          receipt.branch === mount.branch &&
          receipt.caller === 'tutti-' + mount.branch &&
          receipt.message === 'tutti-verify',
        'conflict',
      )
    }
    await this.unmount(project, { ...mount, commit })
  }

  private async probe() {
    this.confirmed = false
    await this.ensure(true)
    await this.checkCapacity()
    const id = 'v-' + randomUUID().replaceAll('-', '')
    const cli = this.cli.as('tutti-' + id)
    const folder = join(this.staging, id)
    const project = 'tutti/' + id
    await mkdir(folder, { mode: 0o700 })
    let base: string
    try {
      await writeFile(join(folder, 'sample'), id, { flag: 'wx', mode: 0o600 })
      base = await cli.importSeed(project, folder)
      requireLayer(
        (await cli.project(project)) === base && (await cli.head(project, 'main')) === base,
        'home',
      )
    } finally {
      await unlink(join(folder, 'sample')).catch(() => {})
      await rmdir(folder)
    }
    await cli.fork(project, id, 'main', base)
    const mount = await this.mount(cli, project, id, base, id)
    let commit: string
    try {
      const sample = join(mount.path, 'sample')
      requireLayer((await readFile(sample, 'utf8')) === id, 'mount')
      await writeFile(sample, id + '-changed')
      requireLayer((await readFile(sample, 'utf8')) === id + '-changed', 'mount')
      requireLayer((await cli.changes(mount.handle)).includes('/sample'), 'mount')
      commit = await cli.save(mount.handle, id, base, 'tutti-verify')
      requireLayer(commit !== base && (await cli.head(project, id)) === commit, 'mount')
    } catch (error) {
      await this.releaseProbe(project, mount).catch(() => {})
      throw error
    }
    await this.unmount(project, { ...mount, commit })
    this.confirmed = true
  }

  close() {
    this.runner.killAll()
  }
}
