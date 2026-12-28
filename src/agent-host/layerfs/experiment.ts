// A controlled CLI experiment. No IPC, workspace mount, agent tool or production caller.
import { randomUUID } from 'node:crypto'
import type { Exec } from '../git/exec'
import { LayerCli } from './cli'
import { isCommit, layerReason, requireLayer } from './failure'
import { shareable } from './paths'

type Edit = { path: string; text: string }
type Revision = { commit: string; files: ReadonlyMap<string, string | null> }
export type WriteTrace = {
  id: string
  caller: string
  branch: string
  base: string
  paths: string[]
} & (
  | { state: 'pending' | 'unknown' }
  | { state: 'conflict' | 'unchanged'; current: string }
  | { state: 'committed'; parent: string; commit: string; merged: boolean }
)

function safeText(text: string) {
  return (
    Buffer.byteLength(text) <= 8192 &&
    Buffer.from(text).toString() === text &&
    !/\0|^(?:<{7}|\|{7}|={7}|>{7})(?:\s|$)/m.test(text)
  )
}

// For the fixture, a concurrent edit must be provably disjoint. Never infer this
// from the CLI's merged flag alone, or accept one writer silently replacing another.
export function preserved(
  base: string | null,
  ours: string,
  parent: string | null,
  result: string | null,
) {
  if (result === null || !safeText(result)) return false
  if (base === parent || ours === parent) return ours === result
  if (base === null || parent === null) return false
  const original = base.split('\n'),
    left = ours.split('\n'),
    right = parent.split('\n'),
    final = result.split('\n')
  return (
    [left, right, final].every((a) => a.length === original.length) &&
    original.every((line, i) => {
      const a = left[i],
        b = right[i]
      return (a === line || b === line || a === b) && final[i] === (a === line ? b : a)
    })
  )
}

/** Only a small flat project created from known plain files may enter this experiment. */
export class JointFiles extends LayerCli {
  constructor(
    binary: string,
    root: string,
    exec: Exec,
    private readonly projectName: string,
    private readonly branchName: string,
    private readonly author: string,
    private readonly record: (event: WriteTrace) => Promise<void>,
  ) {
    super(binary, root, exec, author)
    requireLayer(
      /^tutti\/experiment-[0-9a-f]{32}$/.test(projectName) &&
        /^[a-z][a-z0-9-]{0,31}$/.test(branchName) &&
        /^writer-[ab]$/.test(author),
      'unsupported',
    )
  }

  async read(paths: string[], commit?: string): Promise<Revision> {
    const p = this.projectName,
      b = this.branchName
    const at = commit ?? (await this.head(p, b))
    requireLayer(
      isCommit(at) &&
        paths.length > 0 &&
        paths.length <= 16 &&
        new Set(paths).size === paths.length &&
        paths.every((path) => /^\/[a-z][a-z0-9_.-]{0,63}$/.test(path) && shareable(path.slice(1))),
      'unsupported',
    )
    const list = await this.call(['file', 'list', p, b, '/', '--at', at, '--limit', '50'])
    requireLayer(
      list.commit === at &&
        list.path === '/' &&
        !list.next_cursor &&
        !list.skipped_hidden &&
        Array.isArray(list.items),
      'history',
    )
    const inodes = new Set<number>(),
      names = new Set<string>()
    for (const row of list.items) {
      requireLayer(
        row &&
          row.type === 'file' &&
          typeof row.path === 'string' &&
          Number.isSafeInteger(row.inode) &&
          !inodes.has(row.inode) &&
          !names.has(row.path),
        'unsupported',
      )
      inodes.add(row.inode)
      names.add(row.path)
    }
    const files = new Map<string, string | null>()
    for (const path of paths) {
      const text = names.has(path) ? await this.file(p, b, at, path) : null
      requireLayer(!names.has(path) || (text !== null && safeText(text)), 'unsupported')
      files.set(path, text)
    }
    return { commit: at, files }
  }

  async write(base: Revision, edits: readonly Edit[], start?: () => Promise<void>) {
    const paths = edits.map((e) => e.path)
    const candidate = edits.map(({ path, text }) => ({ path, text }))
    const p = this.projectName,
      b = this.branchName,
      id = 'intent-' + randomUUID()
    const read = await this.read(paths, base.commit)
    requireLayer(
      candidate.every((e) => safeText(e.text) && read.files.get(e.path) === base.files.get(e.path)),
      'base',
    )
    const single = candidate.length === 1 ? candidate[0] : undefined
    const create = single && read.files.get(single.path) === null
    requireLayer(create || paths.every((path) => read.files.get(path) !== null), 'unsupported')
    const operation = single ? ['write', p, b, single.path] : ['apply', p, b]
    const body = single
      ? single.text
      : JSON.stringify(candidate.map(({ path, text }) => ({ op: 'write', path, content: text })))
    const args = [
      'file',
      ...operation,
      ...(create ? ['--create'] : ['--unchanged-since', read.commit]),
      '-m',
      id,
    ]
    const trace = { id, caller: this.author, branch: b, base: read.commit, paths }
    await this.record({ ...trace, state: 'pending' })
    if (start) await start()
    try {
      const out = await this.call(args, body).catch(async (cause: unknown) => {
        if (layerReason(cause) !== 'conflict') throw cause
        return null
      })
      if (!out) {
        const current = await this.read(paths)
        const result = { ...trace, state: 'conflict' as const, current: current.commit }
        await this.record(result)
        return { ...result, candidate, latest: current.files }
      }
      const commit = out.commit
      requireLayer(
        isCommit(commit) &&
          out.branch === b &&
          typeof out.unchanged === 'boolean' &&
          typeof out.merged === 'boolean' &&
          Array.isArray(out.overwritten) &&
          !out.overwritten.length &&
          (out.overwritten_count === null || out.overwritten_count === 0),
        'conflict',
      )
      const saved = await this.read(paths, commit)
      if (out.unchanged) {
        requireLayer(
          candidate.every((e) => saved.files.get(e.path) === e.text),
          'conflict',
        )
        const result = { ...trace, state: 'unchanged' as const, current: commit }
        await this.record(result)
        return result
      }
      const receipt = await this.receipt(p, commit)
      const parent = receipt.parent
      requireLayer(
        parent &&
          parent === out.parent &&
          parent !== commit &&
          receipt.branch === b &&
          receipt.message === id &&
          receipt.caller === this.author,
        'history',
      )
      const previous = parent === read.commit ? read : await this.read(paths, parent)
      requireLayer(
        candidate.every((e) =>
          preserved(
            read.files.get(e.path)!,
            e.text,
            previous.files.get(e.path)!,
            saved.files.get(e.path)!,
          ),
        ),
        'conflict',
      )
      const result = { ...trace, state: 'committed' as const, commit, parent, merged: out.merged }
      await this.record(result)
      return result
    } catch (error) {
      await this.record({ ...trace, state: 'unknown' })
      throw error
    }
  }
}
