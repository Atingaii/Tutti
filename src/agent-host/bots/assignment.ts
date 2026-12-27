import { createHash } from 'node:crypto'
import type { BotRequest } from '@shared/bots'
import { HostError } from '../errors'
import type { DispatchParams } from './manager'

function digest(fields: unknown[]): string {
  return createHash('sha256').update(JSON.stringify(fields)).digest('hex')
}

/** Identify an action within the actual opening, not by matching unrelated conversations. */
function identify(event: string, p: DispatchParams) {
  const basis = digest([
    p.workspace || false,
    p.targetHostId,
    p.projectPath,
    p.agentId,
    p.model,
    p.effort,
    p.serviceTier,
    p.mode,
    p.level,
    p.visibility,
    p.repositories,
    p.worktree,
    p.itemId,
    p.retryOf,
    p.after,
    p.afterRequirement,
    p.reviewOf,
    p.acceptance?.message_id,
    p.acceptance?.source_quotes,
    p.acceptance?.constraints,
    p.acceptance?.done_when.map((c) => [c.text, c.evidence, c.required !== false]),
    p.prompt.trim(),
  ])
  const slot = digest([p.botId, p.source!.sessionId, event, p.actionId ?? basis])
  const prefix = 'assignment:' + slot + ':'
  return { prefix, key: prefix + basis }
}

export class AssignmentClaims {
  private readonly pending = new Map<string, { key: string; result: Promise<BotRequest> }>()

  async run(
    event: string,
    params: DispatchParams,
    ledger: Iterable<BotRequest>,
    mayRead: (request: BotRequest) => boolean,
    launch: (params: DispatchParams) => Promise<BotRequest>,
  ): Promise<BotRequest> {
    const { prefix, key } = identify(event, params)
    const existing = this.pending.get(prefix)
    if (existing) {
      if (existing.key !== key)
        throw new HostError('conflict', 'This action changed during dispatch.')
      const request = await existing.result
      if (!mayRead(request)) throw new HostError('forbidden', 'This task is no longer available.')
      return request
    }
    for (const r of ledger) {
      if (r.botId !== params.botId || !r.dedupKey?.startsWith(prefix)) continue
      if (r.dedupKey !== key)
        throw new HostError('conflict', 'A different assignment already uses this key.')
      if (!mayRead(r)) throw new HostError('forbidden', 'This task is no longer available.')
      return r
    }
    const result = launch({ ...params, dedupKey: key })
    this.pending.set(prefix, { key, result })
    try {
      return await result
    } finally {
      this.pending.delete(prefix)
    }
  }
}
