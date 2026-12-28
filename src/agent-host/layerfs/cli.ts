import { randomUUID } from 'node:crypto'
import type { Exec } from '../git/exec'
import type { LayerReason } from '@shared/layerfs'
import { LAYERFS_RELEASE } from '@shared/layerfs'
import { isCommit, isRow, LayerError, requireLayer } from './failure'

type Row = Record<string, unknown>
export interface Mount {
  handle: string
  id: string
  path: string
  commit: string
  branch: string
}

const reasons: Partial<Record<string, LayerReason>> = {
  Busy: 'busy',
  InUse: 'busy',
  Unresolved: 'conflict',
  Conflict: 'conflict',
  Dirty: 'dirty',
  Capacity: 'space',
  NotFound: 'missing',
  Exists: 'conflict',
  InvalidInput: 'unsupported',
  Unsupported: 'unsupported',
  Stopped: 'mount',
}

export function layerVersion(text: string): boolean {
  return /^(?:layerfs\s+)?v?2\.0\.1(?:\s+\([^\r\n]*\))?$/i.test(text.trim())
}

export { mountIdentity } from '@shared/layerfs-mount'

function decode(text: string): Row {
  let value: unknown
  try {
    value = JSON.parse(text)
  } catch {
    throw new LayerError('unknown')
  }
  requireLayer(isRow(value))
  return value
}

function page(data: Row): { items: Row[]; next: string | null } {
  requireLayer(Array.isArray(data.items) && data.items.every(isRow) && data.items.length <= 100)
  const cursor = data.next_cursor
  requireLayer(
    cursor === null ||
      (typeof cursor === 'string' &&
        cursor.length > 0 &&
        cursor.length <= 16384 &&
        !cursor.startsWith('-')),
  )
  return { items: data.items, next: cursor }
}

function nativeId(value: unknown): value is string {
  return typeof value === 'string' && /^[0-9a-f]{64}$/.test(value)
}

/** Fixed calls to the LayerFS 2.0.1 shell contract. Never accept a client-supplied argument vector. */
export class LayerCli {
  constructor(
    private readonly binary: string,
    readonly root: string,
    private readonly exec: Exec,
    private readonly caller = 'tutti-' + randomUUID(),
    private readonly signal?: AbortSignal,
  ) {}

  as(caller: string, signal?: AbortSignal): LayerCli {
    return new LayerCli(this.binary, this.root, this.exec, caller, signal ?? this.signal)
  }

  private async run(args: string[], input?: string, timeoutMs = 30_000): Promise<string> {
    const result = await this.exec(this.binary, args, {
      cwd: this.root,
      env: { LAYERFS_ROOT: this.root, LAYERFS_CALLER: this.caller },
      maxBuffer: 4 * 1024 * 1024,
      timeoutMs,
      signal: this.signal,
      ...(input !== undefined ? { input } : {}),
    })
    if (result.failure === 'not-found') throw new LayerError('cli')
    if (result.failure) throw new LayerError('unknown')
    if (result.code === 2) throw new LayerError('unsupported')
    if (result.code === 125) {
      const data = decode(result.stderr)
      const name = data.error
      throw new LayerError(
        typeof name === 'string' && Object.hasOwn(reasons, name)
          ? (reasons[name] ?? 'unknown')
          : 'unknown',
      )
    }
    requireLayer(result.code === 0)
    return result.stdout
  }
  protected async call(args: string[], input?: string, timeoutMs?: number): Promise<Row> {
    return decode(await this.run([...args, '--detail', '--json'], input, timeoutMs))
  }
  async version(): Promise<typeof LAYERFS_RELEASE> {
    const info = decode(await this.run(['--version', '--json'], undefined, 5_000))
    requireLayer(
      typeof info.version === 'string' &&
        layerVersion(info.version) &&
        info.dirty === false &&
        info.commit === '55f2f59f06e53a1b86b1828aaf352ad904d6f15e' &&
        isRow(info.formats) &&
        info.formats.sqlite === 5,
      'version',
    )
    return LAYERFS_RELEASE
  }
  async home(expected: string, init: boolean): Promise<void> {
    let info = await this.call(['home', 'get'])
    if (info.state === 'broken' && info.reason === 'missing' && init) {
      const created = await this.call(['home', 'init'])
      requireLayer(created.home === expected, 'home')
      info = await this.call(['home', 'get'])
    }
    requireLayer(
      info.state === 'ready' && info.home === expected && info.version === LAYERFS_RELEASE,
      'home',
    )
  }
  async store(name: string, init: boolean): Promise<void> {
    const data = await this.call(['store', 'get', name]).catch(async (err: unknown) => {
      if (!init || !(err instanceof LayerError) || err.reason !== 'missing') throw err
      const created = await this.call(['store', 'create', name])
      requireLayer(created.store === name && created.engine === 'sqlite', 'home')
      return this.call(['store', 'get', name])
    })
    requireLayer(
      data.store === name &&
        data.engine === 'sqlite' &&
        data.machine === 'linux-host' &&
        data.state === 'ready',
      'home',
    )
  }
  async project(project: string): Promise<string> {
    const info = await this.call(['project', 'get', project])
    requireLayer(
      info.project === project &&
        info.engine === 'sqlite' &&
        info.state === 'ready' &&
        info.machine === 'linux-host' &&
        isCommit(info.commit),
      'home',
    )
    return info.commit
  }
  async importSeed(project: string, folder: string): Promise<string> {
    const created = await this.call(['project', 'init', project, folder], undefined, 300_000)
    requireLayer(created.outcome === 'created' && created.unchanged === false, 'conflict')
    requireLayer(
      created.project === project && created.engine === 'sqlite' && isCommit(created.commit),
    )
    return created.commit
  }
  async head(project: string, branch: string): Promise<string> {
    const data = await this.call(['branch', 'get', project, branch])
    requireLayer(data.branch === branch && isCommit(data.commit))
    return data.commit
  }
  async fork(project: string, branch: string, parent: string, commit: string): Promise<void> {
    requireLayer(isCommit(commit), 'base')
    const data = await this.call(['branch', 'fork', project, branch, parent, '--at', commit])
    requireLayer(data.branch === branch && data.commit === commit)
  }
  async mount(project: string, branch: string, name: string, path: string): Promise<Mount> {
    const data = await this.call(
      ['workspace', 'mount', project, branch, '--host', '--name', name, '--path', path],
      undefined,
      90_000,
    )
    requireLayer(
      data.workspace === 'host:' + name &&
        data.path === path &&
        data.branch === branch &&
        nativeId(data.id) &&
        isCommit(data.commit) &&
        data.outcome === 'mounted',
    )
    return { handle: data.workspace, id: data.id, path, commit: data.commit, branch }
  }
  private async pages(args: string[], verify?: (value: Row) => void): Promise<Row[]> {
    const rows: Row[] = []
    const seen = new Set<string>()
    let cursor: string | null = null
    do {
      const data = await this.call([
        ...args,
        '--limit',
        '100',
        ...(cursor ? ['--cursor', cursor] : []),
      ])
      verify?.(data)
      const batch = page(data)
      rows.push(...batch.items)
      cursor = batch.next
      if (cursor) {
        requireLayer(!seen.has(cursor) && seen.size < 256 && batch.items.length > 0)
        seen.add(cursor)
      }
    } while (cursor)
    return rows
  }
  async verifyMount(project: string, mount: Mount): Promise<void> {
    const list = await this.pages(
      ['workspace', 'list', '--sandbox', 'host', '--project', project],
      (data) =>
        requireLayer(Array.isArray(data.not_listed) && data.not_listed.length === 0, 'mount'),
    )
    const matches = list.filter(
      (row) =>
        row.workspace === mount.handle ||
        row.id === mount.id ||
        row.path === mount.path ||
        row.branch === mount.branch,
    )
    const [row] = matches
    requireLayer(
      matches.length === 1 &&
        row.sandbox === 'host' &&
        row.workspace === mount.handle &&
        row.id === mount.id &&
        row.path === mount.path &&
        row.branch === mount.branch &&
        row.project === project,
      'mount',
    )
  }
  async status(mount: Mount): Promise<{ dirty: boolean; partial: boolean }> {
    const data = await this.call(['workspace', 'status', mount.handle])
    requireLayer(
      data.state === 'ready' && data.activity === 'idle',
      data.activity === 'busy' || data.state === 'busy' ? 'busy' : 'mount',
    )
    requireLayer(
      data.branch === mount.branch &&
        data.commit === mount.commit &&
        data.branch_head === mount.commit &&
        data.branch_moved === false &&
        data.pending_merge === false &&
        data.writeback === false,
      'conflict',
    )
    requireLayer(Array.isArray(data.changes) && typeof data.partial === 'boolean')
    return {
      dirty:
        data.changes.length > 0 ||
        data.partial ||
        (typeof data.changes_count === 'number' && data.changes_count > 0),
      partial: data.partial,
    }
  }
  async changes(handle: string): Promise<string[]> {
    const rows = await this.pages(['workspace', 'changes', handle], (d) =>
      requireLayer(d.partial === false, 'limit'),
    )
    return rows.map((row) => {
      requireLayer(typeof row.path === 'string' && row.path.startsWith('/'))
      return row.path
    })
  }
  async save(handle: string, branch: string, expected: string, label: string): Promise<string> {
    requireLayer(isCommit(expected), 'base')
    const result = await this.call(
      ['workspace', 'commit', handle, '--expected', expected, '-m', label],
      undefined,
      180_000,
    )
    requireLayer(
      result.branch === branch &&
        isCommit(result.commit) &&
        typeof result.unchanged === 'boolean' &&
        result.merged === false &&
        Array.isArray(result.overwritten) &&
        result.overwritten.length === 0 &&
        !result.overwritten_count,
    )
    requireLayer(
      result.unchanged
        ? result.commit === expected
        : result.parent === expected && result.commit !== expected,
    )
    return result.commit
  }
  async unmount(handle: string): Promise<void> {
    const data = await this.call(['workspace', 'unmount', handle], undefined, 60_000)
    requireLayer(data.ok === true && data.outcome === 'unmounted' && !data.abort && !data.cleanup)
  }
  async receipt(project: string, commit: string) {
    requireLayer(isCommit(commit), 'base')
    const info = await this.call(['commit', 'get', project, commit])
    requireLayer(
      info.commit === commit &&
        (info.parent === null || isCommit(info.parent)) &&
        typeof info.branch === 'string' &&
        info.second_parent === null,
    )
    return {
      // On a fork's first commit, 2.0.1 puts the common ancestor in base.
      parent: info.parent ?? (isCommit(info.base) && info.base !== commit ? info.base : null),
      branch: info.branch,
      caller: typeof info.caller === 'string' ? info.caller : null,
      message: typeof info.message === 'string' ? info.message : null,
    }
  }
  async log(project: string, branch: string, head: string, cursor?: string) {
    requireLayer(isCommit(head), 'base')
    const data = await this.call([
      'commit',
      'list',
      project,
      branch,
      '--at',
      head,
      '--limit',
      '100',
      ...(cursor ? ['--cursor', cursor] : []),
    ])
    const batch = page(data)
    return {
      commits: batch.items.map((row) => {
        requireLayer(isCommit(row.commit))
        return row.commit
      }),
      next: batch.next,
    }
  }
  async diff(project: string, commit: string, parent: string): Promise<Row[]> {
    requireLayer(isCommit(commit) && isCommit(parent), 'base')
    return this.pages(['commit', 'diff', project, commit, '--from', parent], (data) =>
      requireLayer(data.from === parent && data.to === commit, 'history'),
    )
  }
  async provenance(project: string, branch: string, commit: string, path: string) {
    const history = await this.call([
      'file',
      'history',
      project,
      branch,
      path,
      '--at',
      commit,
      '--limit',
      '20',
    ])
    const blame = await this.call([
      'file',
      'blame',
      project,
      branch,
      path,
      '--at',
      commit,
      '--line',
      '1',
      '--limit',
      '80',
    ])
    requireLayer(
      history.commit === commit &&
        history.path === path &&
        blame.commit === commit &&
        blame.path === path &&
        Array.isArray(blame.ranges),
      'history',
    )
    const revisions = page(history).items.map((item) => {
      requireLayer(isCommit(item.commit), 'history')
      return item.commit
    })
    const origins = blame.ranges.map((item: unknown) => {
      requireLayer(
        isRow(item) &&
          isCommit(item.commit) &&
          typeof item.start === 'number' &&
          typeof item.end === 'number' &&
          Number.isInteger(item.start) &&
          Number.isInteger(item.end) &&
          item.start > 0 &&
          item.end >= item.start &&
          item.end <= 80,
        'history',
      )
      return { start: item.start, end: item.end, commit: item.commit }
    })
    return { revisions, origins }
  }
  async file(project: string, branch: string, commit: string, path: string) {
    requireLayer(isCommit(commit) && path.startsWith('/'), 'base')
    const stat = await this.call(['file', 'stat', project, branch, path, '--at', commit])
    requireLayer(stat.commit === commit && stat.path === path, 'history')
    if (stat.type !== 'file' || typeof stat.size !== 'number' || stat.size > 32768) return null
    const data = await this.call([
      'file',
      'read',
      project,
      branch,
      path,
      '--at',
      commit,
      '--limit',
      '200',
    ])
    requireLayer(
      data.commit === commit && data.path === path && typeof data.binary === 'boolean',
      'history',
    )
    if (
      data.binary ||
      data.next_line ||
      data.next_offset ||
      data.line_truncated ||
      typeof data.text !== 'string' ||
      data.text.length > 32_768
    )
      return null
    return data.text
  }
}
