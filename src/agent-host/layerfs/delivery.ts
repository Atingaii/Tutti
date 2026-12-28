import { randomUUID } from 'node:crypto'
import { mkdtemp, rm } from 'node:fs/promises'
import { join } from 'node:path'
import type { LayerChange, LayerDelivery } from '@shared/layerfs'
import { digest, type LayerGit, type Source } from './seed'
import { isOid, layerReason, requireLayer } from './failure'

export interface DeliveryInput {
  owner: string
  binding: string
  generation: number
  target: string
  branch: string
  source: Source
}

export interface Candidate extends LayerDelivery {
  currentHead: string
  scope: string
  tree: string
  targetKey: string
}

function scope(input: DeliveryInput) {
  return digest(
    input.owner,
    input.binding,
    input.generation,
    input.target,
    input.branch,
    input.source.repoKey,
    input.source.oid,
    input.source.branch,
  )
}

export class Delivery {
  private readonly pending = new Map<string, Candidate>()
  constructor(
    private readonly git: LayerGit,
    private readonly reviewDir: string,
  ) {}

  private async compare(cwd: string, base: string, tip: string) {
    requireLayer(isOid(base) && isOid(tip), 'base')
    requireLayer(base !== tip, 'empty')
    requireLayer(
      (await this.git.run(cwd, ['merge-base', '--is-ancestor', base, tip], undefined, [0, 1]))
        .code === 0,
      'base',
    )
    const before = await this.git.tree(cwd, base)
    const after = await this.git.tree(cwd, tip)
    const changed = new Set(
      [...before.keys(), ...after.keys()].filter((path) => {
        const old = before.get(path),
          next = after.get(path)
        return old?.oid !== next?.oid || old?.mode !== next?.mode
      }),
    )
    requireLayer(changed.size <= 4096, 'limit')
    const raw = await this.git.text(cwd, [
      'diff',
      '--no-renames',
      '--name-status',
      '-z',
      base,
      tip,
      '--',
    ])
    const fields = raw.split('\0')
    requireLayer(fields.length === changed.size * 2 + 1, 'conflict')
    const files: LayerChange[] = []
    for (let i = 0; i < fields.length - 1; i += 2) {
      const path = fields[i + 1],
        kind = fields[i]
      const old = before.get(path),
        next = after.get(path)
      requireLayer(
        changed.delete(path) &&
          (!old ? kind === 'A' : !next ? kind === 'D' : kind === 'M' || kind === 'T'),
        'conflict',
      )
      files.push({
        path,
        change: !old ? 'added' : !next ? 'deleted' : old.oid === next.oid ? 'mode' : 'modified',
      })
    }
    const tree = await this.git.text(cwd, ['rev-parse', tip + '^{tree}'])
    requireLayer(isOid(tree), 'git')
    return { tree, files }
  }
  private async inspect(input: DeliveryInput) {
    const { target, source, branch } = input
    const actual = await this.git.source(source.path)
    requireLayer(actual.repoKey === source.repoKey, 'repository')
    const selected = source.branch ? await this.git.source(source.path, source.branch) : actual
    requireLayer(selected.repoKey === source.repoKey, 'repository')
    const task = await this.git.source(target)
    const state = await this.git.status(target)
    requireLayer(state.head === task.oid && state.branch === branch, 'base')
    requireLayer(!state.dirty, 'dirty')
    const marks = await this.git.text(target, ['ls-files', '-v', '-z'])
    requireLayer(!marks.split('\0').some((row) => row && !row.startsWith('H ')), 'dirty')
    const changes = await this.compare(target, source.oid, task.oid)
    return {
      base: source.oid,
      tip: task.oid,
      currentHead: actual.oid,
      ...(source.branch ? { sourceBranch: source.branch } : {}),
      sourceHead: selected.oid,
      targetKey: task.repoKey,
      ...changes,
    }
  }
  async preview(input: DeliveryInput): Promise<LayerDelivery> {
    const { tree, targetKey, currentHead, ...visible } = await this.inspect(input)
    const branch = 'tutti-review/' + randomUUID()
    await this.git.run(input.source.path, ['check-ref-format', 'refs/heads/' + branch])
    const value: LayerDelivery = {
      ...visible,
      branch,
      diverged: visible.sourceHead !== visible.base && visible.sourceHead !== visible.tip,
      expiresAt: Date.now() + 5 * 60_000,
      token: randomUUID(),
    }
    for (const [key, entry] of this.pending)
      if (entry.expiresAt <= Date.now() || entry.scope === scope(input)) this.pending.delete(key)
    requireLayer(this.pending.size < 64, 'busy')
    this.pending.set(value.token, {
      ...value,
      files: value.files.map((file) => ({ ...file })),
      scope: scope(input),
      currentHead,
      tree,
      targetKey,
    })
    return value
  }
  claim(input: DeliveryInput, token: string) {
    const value = this.pending.get(token)
    requireLayer(value && value.scope === scope(input) && value.expiresAt > Date.now(), 'expired')
    this.pending.delete(token)
    return value
  }
  private async recheck(input: DeliveryInput, approved: Candidate) {
    requireLayer(approved.scope === scope(input) && approved.expiresAt > Date.now(), 'expired')
    const current = await this.inspect(input).catch((error: unknown) => {
      requireLayer(layerReason(error) !== 'base', 'stale')
      throw error
    })
    requireLayer(
      current.sourceHead === approved.sourceHead &&
        current.currentHead === approved.currentHead &&
        current.targetKey === approved.targetKey &&
        current.tip === approved.tip &&
        current.tree === approved.tree &&
        digest(current.files) === digest(approved.files),
      'stale',
    )
  }
  async publish(input: DeliveryInput, approved: Candidate, beforeFetch: () => Promise<void>) {
    const { source, target } = input
    const { tip, base, branch, sourceHead } = approved
    const ref = 'refs/heads/' + branch
    await this.recheck(input, approved)
    requireLayer(/^tutti-review\/[0-9a-f-]{36}$/.test(branch), 'denied')
    requireLayer(
      (await this.git.run(source.path, ['show-ref', '--verify', '--quiet', ref], undefined, [0, 1]))
        .code === 1,
      'conflict',
    )
    const review = await mkdtemp(join(this.reviewDir, 'review-'))
    try {
      await this.git.checkout({ path: target, repoKey: approved.targetKey, oid: tip }, review)
      const verified = await this.compare(review, base, tip)
      requireLayer(
        verified.tree === approved.tree && digest(verified.files) === digest(approved.files),
        'stale',
      )
      await this.recheck(input, approved)
      await beforeFetch()
      await this.git.fetch(source.path, review, tip)
      await this.recheck(input, approved)
      // Git rejects a transaction that locks both HEAD and the ref it resolves to.
      const selected = source.branch ? 'refs/heads/' + source.branch : undefined
      const checkedOut = selected
        ? (
            await this.git.run(source.path, ['symbolic-ref', '--quiet', 'HEAD'], undefined, [0, 1])
          ).text.trimEnd()
        : undefined
      const guards = []
      if (selected) guards.push(`verify ${selected} ${sourceHead}`)
      if (!selected || selected !== checkedOut) guards.push(`verify HEAD ${approved.currentHead}`)
      const transaction = [
        'start',
        ...guards,
        'option no-deref',
        `create ${ref} ${tip}`,
        'prepare',
        'commit',
        '',
      ].join('\n')
      const result = await this.git.run(
        source.path,
        ['update-ref', '--stdin'],
        transaction,
        [0, 1, 128],
      )
      if (result.code !== 0) await this.recheck(input, approved)
      requireLayer(result.code === 0, 'conflict')
      requireLayer((await this.git.text(source.path, ['rev-parse', '--verify', ref])) === tip)
    } finally {
      await rm(review, { recursive: true, force: true })
    }
  }
}
