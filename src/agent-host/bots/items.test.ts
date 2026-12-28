import { mkdir, mkdtemp, readFile, rm, writeFile } from 'node:fs/promises'
import os from 'node:os'
import path from 'node:path'
import { afterEach, beforeEach, describe, expect, it } from 'vitest'
import { parseBotItemAction, type BotItemMessage } from '@shared/bot-items'
import type { BotRequest } from '@shared/bots'
import { ContextDelivery, isContextBaseline } from './context-delivery'
import { BotItems, type BotItemContext } from './items'
import { BotStorage } from './storage'
import { estimatedTokens, rebuildShares } from './context-budget'

const session = 'personal'
const botId = 'bot-ownertest'

function request(id: string, sessionId = session): BotRequest {
  return {
    id,
    botId,
    title: 'Machine onboarding',
    prompt: 'Private worker text',
    source: { kind: 'main', sessionId },
    targetHostId: 'linux',
    targetHostName: 'Office',
    targetPlatform: 'linux',
    projectPath: '/repo',
    projectName: 'app',
    agentId: 'codex',
    model: null,
    scope: { level: 'read', web: false },
    worktree: false,
    branch: null,
    sessionId: 'worker-' + id,
    status: 'delivered',
    summary: 'Private report',
    error: null,
    dedupKey: null,
    createdAt: 1,
    updatedAt: 3,
    startedAt: 2,
    endedAt: 3,
    archivedAt: 4,
    acceptance: {
      revision: 2,
      state: 'passed',
      constraints: ['No merge'],
      criteria: [
        {
          id: 'a',
          required: true,
          text: 'New command',
          evidence: 'Run',
          outcome: 'passed',
          evidenceRefs: ['log'],
        },
        {
          id: 'b',
          required: true,
          text: 'Keep old pairing',
          evidence: 'Test',
          outcome: 'passed',
          evidenceRefs: ['legacy'],
        },
      ],
      since: 1,
      history: [],
      reworks: 0,
      supplements: 0,
      proof: {
        version: 'version-C',
        hostId: 'linux',
        sessionId: 'worker-' + id,
        requestId: id,
        project: '/repo',
        evidence: ['log', 'legacy'].map((key) => ({
          id: key,
          entryId: key,
          method: 'command',
          outcome: 'passed',
          label: key,
          version: 'version-C',
          at: 3,
        })),
      },
    },
  }
}

describe('private Bot item storage', () => {
  let folder: string
  let items: BotItems
  let ctx: BotItemContext
  beforeEach(async () => {
    folder = await mkdtemp(path.join(os.tmpdir(), 'tutti-items-'))
    items = new BotItems(folder)
    ctx = {
      botId,
      sessionId: session,
      sessionIds: [session, 'sibling'],
      owner: true,
      user: true,
      requests: [request('one'), request('two', 'sibling')],
    }
  })
  afterEach(async () => {
    await rm(folder, { recursive: true, force: true })
  })

  it('rejects extra authority, dangerous keys and malformed versions at the wire', () => {
    const valid = {
      kind: 'decide',
      itemId: 'item',
      revision: 2,
      state: 'constraint',
      text: 'No merge',
    }
    expect(parseBotItemAction(valid)).toEqual(valid)
    for (const value of [
      { ...valid, user: true },
      { ...valid, revision: 0 },
      { ...valid, state: 'superseded' },
      { ...valid, text: ' ' },
      { ...valid, expiresAt: Infinity },
      { kind: 'list', botId: 'other' },
      { kind: 'search', query: 'test', since: 3, until: 2 },
      { kind: 'edit', itemId: 'item', revision: 1, text: 'bad', section: '__proto__' },
    ]) {
      expect(parseBotItemAction(value)).toBeNull()
    }
  })

  it('reopens archived work across personal chats and checks every link before searching', async () => {
    const item = (await items.apply({ kind: 'create', title: 'Pairing', requestId: 'one' }, ctx))
      .item!
    const sibling = { ...ctx, sessionId: 'sibling' }
    const restored = new BotItems(folder)
    const found = await restored.apply({ kind: 'search', query: 'pairing' }, sibling)
    expect(found.items.map((it) => it.id)).toEqual([item.id])
    const recall = await restored.context({ ...sibling, query: 'pairing' })
    for (const token of ['version-C', 'linux', 'legacy', 'No merge', 'passed'])
      expect(recall).toContain(token)
    expect(recall).not.toContain('Private')
    for (const hidden of [
      { requests: [] },
      { sessionIds: ['sibling'] },
      { owner: false },
      { botId: 'other' },
      {
        requests: [{ ...request('one'), source: { kind: 'channel' as const, sessionId: session } }],
      },
      { requests: [{ ...request('one'), botId: 'other' }] },
    ]) {
      const scope = { ...sibling, ...hidden }
      expect(await restored.context(scope)).toBe('')
      expect((await restored.apply({ kind: 'list' }, scope)).items).toEqual([])
      await expect(restored.constraints(item.id, scope)).rejects.toThrow()
    }
    await restored.forget(botId, { requestId: 'one' })
    expect((await items.apply({ kind: 'list' }, ctx)).items).toEqual([])
  })

  it('keeps one optimistic edit across instances and preserves manual notes through a new report', async () => {
    const item = (await items.apply({ kind: 'create', title: 'Pairing', requestId: 'one' }, ctx))
      .item!
    const edit = {
      kind: 'edit',
      section: 'latest',
      itemId: item.id,
      revision: item.revision,
    } as const
    const writes = await Promise.allSettled([
      items.apply({ ...edit, text: 'A' }, ctx),
      new BotItems(folder).apply({ ...edit, text: 'B' }, ctx),
    ])
    expect(writes.filter((it) => it.status === 'fulfilled')).toHaveLength(1)
    const changed = request('one')
    changed.acceptance!.state = 'blocked'
    changed.acceptance!.revision++
    const fresh = { ...ctx, requests: [changed] }
    await items.record(changed, fresh)
    const detail = { kind: 'detail', itemId: item.id } as const
    const updated = (await items.apply(detail, fresh)).item!
    expect(['A', 'B']).toContain(updated.manual.latest)
    expect(updated.automatic.latest).toContain('blocked')
    await items.record(changed, fresh)
    expect((await items.apply(detail, fresh)).item!.revision).toBe(updated.revision)
  })

  it('pins an owner merge hold to the active item without accepting inferred or modified words', async () => {
    const text = 'Continue the rollout. Do not merge either change.'
    const source = { id: 'owner-1', role: 'user' as const, sessionId: session, text, at: 10 }
    ctx.readMessages = async () => [source]
    const first = (await items.apply({ kind: 'create', title: 'First', requestId: 'one' }, ctx))
      .item!
    const second = (await items.apply({ kind: 'create', title: 'Second' }, ctx)).item!
    const turn = { sessionId: session, messageId: source.id, text }
    const actor = { ...ctx, user: false, turn }
    const hold = {
      kind: 'hold_merge',
      itemId: first.id,
      revision: first.revision,
      text: 'Do not merge either change.',
    } as const
    await expect(items.apply(hold, { ...ctx, user: false })).rejects.toThrow()
    await expect(items.apply({ ...hold, text: 'merge either change.' }, actor)).rejects.toThrow()
    await expect(
      items.apply(hold, { ...actor, turn: { ...turn, messageId: 'prior' } }),
    ).rejects.toThrow()
    expect(parseBotItemAction({ ...hold, state: 'confirmed' })).toBeNull()
    const saved = await items.apply(hold, actor)
    expect(saved.item!.decisions[0]).toMatchObject({
      messageId: source.id,
      sessionId: session,
      state: 'constraint',
      holdMerge: true,
      text: hold.text,
    })
    expect(saved.affectedRequestIds).toEqual(['one'])
    const retry = await items.apply(hold, actor)
    expect(retry.item!.revision).toBe(saved.item!.revision)
    expect(retry.item!.decisions).toHaveLength(1)
    expect(retry.affectedRequestIds?.length ?? 0).toBe(0)
    const stored = new BotItems(folder)
    expect(await stored.constraints(first.id, actor)).toEqual([hold.text])
    expect(await stored.constraints(second.id, actor)).toEqual([])
    await stored.apply(
      {
        kind: 'decide',
        itemId: first.id,
        revision: saved.item!.revision,
        text: 'Released by owner',
        state: 'revoked',
        replaces: saved.item!.decisions[0]!.id,
      },
      ctx,
    )
    expect(await new BotItems(folder).constraints(first.id, actor)).toEqual([])
  })

  it('limits binding decisions to the owner and re-reads original messages after deletion', async () => {
    const messages: BotItemMessage[] = [
      { id: 'm', sessionId: session, at: 10, role: 'user', text: 'Private original' },
    ]
    ctx.readMessages = async () => messages
    const item = (await items.apply({ kind: 'create', title: 'Pairing', requestId: 'one' }, ctx))
      .item!
    const action = {
      kind: 'decide',
      itemId: item.id,
      revision: item.revision,
      state: 'constraint',
      text: 'Wait to merge',
      messageId: 'm',
    } as const
    await expect(items.apply(action, { ...ctx, user: false })).rejects.toThrow()
    const confirmation = await items.apply(action, ctx)
    expect(confirmation.affectedRequestIds).toEqual(['one'])
    expect(await items.constraints(item.id, ctx)).toEqual(['Wait to merge'])
    const original = {
      kind: 'original',
      itemId: item.id,
      sessionId: session,
      messageId: 'm',
    } as const
    expect((await items.apply(original, ctx)).messages).toEqual(messages)
    const corrected = await items.apply(
      {
        ...action,
        revision: confirmation.item!.revision,
        text: 'Keep it local',
        replaces: confirmation.item!.decisions[0]!.id,
      },
      ctx,
    )
    expect(corrected.item!.decisions[0]!.state).toBe('superseded')
    expect(await items.constraints(item.id, ctx)).toEqual(['Keep it local'])
    messages.length = 0
    expect((await items.apply(original, ctx)).unavailable).toBe(true)
    expect(await items.context(ctx)).toBe('')
    expect(await readFile(path.join(folder, 'items', 'items.json'), 'utf8')).not.toContain(
      'Private original',
    )
  })

  it('keeps an authorized archived request across ledger trimming without recovering a deletion', async () => {
    const ledger = new BotStorage(folder, () => {})
    const rows = [
      request('one'),
      ...Array.from({ length: 501 }, (_, i) => ({ ...request('new-' + i), updatedAt: i + 5 })),
    ]
    const item = (await items.apply({ kind: 'create', title: 'Pairing', requestId: 'one' }, ctx))
      .item!
    await ledger.saveRequests(rows)
    expect((await ledger.loadRequests()).some((r) => r.id === 'one')).toBe(false)
    await ledger.saveRequests(rows, new Set(await items.pinnedIds(botId)))
    const requests = await ledger.loadRequests()
    expect(requests).toHaveLength(500)
    expect(
      (await items.apply({ kind: 'detail', itemId: item.id }, { ...ctx, requests })).item
        ?.requestIds,
    ).toEqual(['one'])
    await ledger.saveRequests(rows.slice(1), new Set(await items.pinnedIds(botId)))
    expect(await items.context({ ...ctx, requests: await ledger.loadRequests() })).toBe('')
  })

  it('persists the scope of decisions, corrections and revocations across linked retries', async () => {
    const first = request('one')
    const other = request('unrelated')
    ctx.requests = [first, other]
    const created = (
      await items.apply({ kind: 'create', title: 'Pairing', requestId: first.id }, ctx)
    ).item!
    const itemId = created.id
    const linked = (
      await items.apply(
        { kind: 'link', itemId, revision: created.revision, requestId: other.id },
        ctx,
      )
    ).item!
    const decision = { kind: 'decide', itemId, state: 'constraint', text: 'Keep local' } as const
    const general = (await items.apply({ ...decision, revision: linked.revision }, ctx)).item!
    const scoped = (
      await items.apply(
        { ...decision, revision: general.revision, requestId: first.id, text: 'Run both checks' },
        ctx,
      )
    ).item!
    const chain = [first.id, 'retry']
    const restored = new BotItems(folder)
    expect(await restored.constraints(itemId, ctx)).toEqual(['Keep local'])
    expect(await restored.constraints(itemId, ctx, [other.id])).toEqual(['Keep local'])
    expect(await restored.constraints(itemId, ctx, chain)).toEqual([
      'Keep local',
      'Run both checks',
    ])
    const retry = { ...request('retry'), itemId, taskId: first.id, attempt: 2 }
    const sibling = { ...request('also-linked', 'sibling'), itemId, taskId: first.id }
    first.supersededBy = retry.id
    ctx.requests = [first, retry, other, sibling]
    await restored.record(retry, ctx)
    await restored.record(sibling, ctx)
    const revision = (await items.apply({ kind: 'detail', itemId }, ctx)).item!.revision
    const correction = {
      ...decision,
      revision,
      replaces: scoped.decisions.at(-1)!.id,
      text: 'Check on Linux',
    }
    await expect(items.apply({ ...correction, requestId: other.id }, ctx)).rejects.toThrow()
    await expect(items.apply({ ...correction, requestId: sibling.id }, ctx)).rejects.toThrow()
    const corrected = await items.apply({ ...correction, requestId: first.id }, ctx)
    expect(corrected.affectedRequestIds).toEqual(chain)
    expect(await restored.constraints(itemId, ctx, chain)).toEqual(['Keep local', 'Check on Linux'])
    const revoked = await restored.apply(
      {
        ...decision,
        revision: corrected.item!.revision,
        replaces: corrected.item!.decisions.at(-1)!.id,
        requestId: retry.id,
        state: 'revoked',
        text: 'Withdraw Linux requirement',
      },
      ctx,
    )
    expect(revoked.affectedRequestIds).toEqual(chain)
    expect(await items.constraints(itemId, ctx, chain)).toEqual(['Keep local'])
    expect(
      (await items.apply({ kind: 'detail', itemId }, ctx)).item!.decisions.at(-1)
        ?.affectedRequestIds,
    ).toEqual(chain)
  })

  it('keeps archived proof sources pinned and checks grants for every proof before disclosure', async () => {
    const work = request('one')
    const check = { ...request('check'), targetHostId: 'second' }
    const proof = { ...check.acceptance!.proof!, hostId: check.targetHostId }
    work.acceptance!.verification = { requestId: check.id, hostId: check.targetHostId, proof }
    const reviewer = request('review')
    work.acceptance!.reviewerId = reviewer.id
    work.acceptance!.reviewerProof = reviewer.acceptance!.proof
    ctx.requests = [work, check, reviewer]
    const item = (await items.apply({ kind: 'create', title: 'Pairing', requestId: work.id }, ctx))
      .item!
    const restored = new BotItems(folder)
    expect((await restored.pinnedIds(botId)).sort()).toEqual(['check', 'one', 'review'])
    for (const requests of [
      [work, reviewer],
      [work, check],
      [work, { ...check, botId: 'another' }, reviewer],
      [work, { ...check, targetHostId: 'moved' }, reviewer],
      [work, check, { ...reviewer, sessionId: 'other-work' }],
      [work, check, { ...reviewer, source: { kind: 'main' as const, sessionId: 'sibling' } }],
    ]) {
      const scope = { ...ctx, requests }
      expect(await restored.context(scope)).toBe('')
      expect((await restored.apply({ kind: 'list' }, scope)).items).toEqual([])
      await expect(restored.constraints(item.id, scope)).rejects.toThrow()
    }
    await restored.forget(botId, { requestId: check.id })
    expect(await items.context(ctx)).toBe('')
  })

  it('keeps source references across revisions and checkpoints without retaining deleted text', async () => {
    const work = request('one')
    const messages: BotItemMessage[] = ['before', 'after'].map((id) => ({
      id,
      sessionId: session,
      at: 1,
      role: 'user',
      text: 'Private words ' + id,
    }))
    ctx.requests = [work]
    ctx.readMessages = async (_, id) => messages.filter((m) => m.id === id)
    work.acceptance!.messageId = 'before'
    const item = (await items.apply({ kind: 'create', title: 'Pairing', requestId: work.id }, ctx))
      .item!
    expect(await items.checkpoint(item.id, ctx)).toBe(true)
    work.acceptance!.messageId = 'after'
    work.acceptance!.revision++
    await items.record(work, ctx)
    expect(await items.checkpoint(item.id, ctx)).toBe(true)
    const restored = new BotItems(folder)
    const original = {
      kind: 'original',
      itemId: item.id,
      sessionId: session,
      messageId: 'before',
    } as const
    expect((await restored.apply(original, ctx)).messages).toEqual([messages[0]])
    messages.shift()
    expect((await restored.apply(original, ctx)).unavailable).toBe(true)
    expect(await restored.context(ctx)).toBe('')
    expect(await readFile(path.join(folder, 'items', 'items.json'), 'utf8')).not.toContain(
      'Private words',
    )
  })

  it('does not attach a late report whose source is already gone', async () => {
    const item = (await items.apply({ kind: 'create', title: 'Pairing' }, ctx)).item!
    const late = request('late')
    late.itemId = item.id
    late.acceptance!.messageId = 'deleted'
    await items.record(late, { ...ctx, requests: [late], readMessages: async () => [] })
    const restored = new BotItems(folder)
    expect(await restored.pinnedIds(botId)).toEqual([])
    expect((await restored.apply({ kind: 'detail', itemId: item.id }, ctx)).item).toEqual(item)
  })

  it('discards a late checkpoint and combines the last good checkpoint with later events', async () => {
    const work = request('one')
    work.acceptance!.messageId = 'm'
    const message: BotItemMessage = {
      id: 'm',
      sessionId: session,
      role: 'user',
      at: 1,
      text: 'One command',
    }
    const scope = { ...ctx, requests: [work], readMessages: async () => [message] }
    const item = (
      await items.apply({ kind: 'create', title: 'Onboarding', requestId: 'one' }, scope)
    ).item!
    expect(item.sources).toEqual([{ sessionId: session, messageId: 'm', requestId: 'one' }])
    expect(item.automatic.agreements).toContain('No merge')
    const started = Promise.withResolvers<void>()
    const delayed = Promise.withResolvers<BotItemMessage[]>()
    const late = items.checkpoint(item.id, {
      ...scope,
      readMessages: async () => {
        started.resolve()
        return delayed.promise
      },
    })
    await started.promise
    await items.apply(
      {
        kind: 'edit',
        itemId: item.id,
        revision: item.revision,
        section: 'next',
        text: 'Another host',
      },
      scope,
    )
    delayed.resolve([message])
    expect(await late).toBe(false)
    expect(await items.checkpoint(item.id, scope)).toBe(true)
    work.acceptance!.state = 'blocked'
    work.acceptance!.revision++
    await items.record(work, scope)
    const restored = new BotItems(folder)
    const detail = (await restored.apply({ kind: 'detail', itemId: item.id }, scope)).item!
    expect(detail.automatic.progress).toContain('passed')
    expect(detail.automatic.progress).toContain('blocked')
    expect(detail.manual.next).toBe('Another host')
    expect(await restored.context({ ...scope, remainingTokens: 0 })).toBe('')
    await restored.forget(botId, { sessionId: session })
    expect(await items.context(scope)).toBe('')
  })

  it('keeps semantic search opt-in and filters its input and output against current grants', async () => {
    const item = (await items.apply({ kind: 'create', title: 'Pairing', requestId: 'one' }, ctx))
      .item!
    const hidden = (await items.apply({ kind: 'create', title: 'Hidden', requestId: 'two' }, ctx))
      .item!
    const documents: string[] = []
    const localSearch: NonNullable<BotItemContext['localSearch']> = async (_, docs) => {
      documents.push(...docs.map((d) => d.id))
      return new Map([
        [item.id, 0.9],
        [hidden.id, 1],
      ])
    }
    const query = { kind: 'search', query: 'connection' } as const
    expect((await items.apply(query, { ...ctx, localSearch })).items).toEqual([])
    expect(documents).toEqual([])
    const privateScope = { ...ctx, requests: [request('one')], semanticSearch: true }
    expect((await items.apply({ ...query, query: 'Pairing' }, privateScope)).semantic).toBe(
      'unavailable',
    )
    expect(
      (await items.apply(query, { ...privateScope, localSearch })).items.map((i) => i.id),
    ).toEqual([item.id])
    expect(documents).toEqual([item.id])
    await items.forget(botId, { requestId: 'one' })
    expect((await items.apply(query, { ...privateScope, localSearch })).items).toEqual([])
  })

  it('drops indirect matches when a source loses access during search', async () => {
    await items.apply({ kind: 'create', title: 'Alias moon landing', requestId: 'one' }, ctx)
    const related = (await items.apply({ kind: 'create', title: 'Moon landing checklist' }, ctx))
      .item!
    const direct = (await items.apply({ kind: 'create', title: 'Alias' }, ctx)).item!
    const action = { kind: 'search', query: 'Alias' } as const
    ctx.semanticSearch = true
    ctx.localSearch = items.localSearch
    expect((await items.apply(action, ctx)).items.map((i) => i.id)).toContain(related.id)
    let current = ctx
    ctx.refreshSearch = () => current
    ctx.localSearch = async (query, docs) => {
      const scores = await items.localSearch(query, docs)
      current = { ...ctx, requests: [], localSearch: items.localSearch }
      return scores
    }
    expect((await items.apply(action, ctx)).items.map((i) => i.id)).toEqual([direct.id])
    expect((await items.apply(action, current)).items.map((i) => i.id)).toEqual([direct.id])
  })

  it('cancels hints on opt-out even if access returns during source verification', async () => {
    const work = request('one')
    work.acceptance!.messageId = 'source'
    ctx.requests = [work]
    let enabled = true
    ctx.readMessages = async () => {
      enabled = true
      return [{ sessionId: session, id: 'source', at: 1, text: 'Owner text', role: 'user' }]
    }
    const direct = (await items.apply({ kind: 'create', title: 'Pairing', requestId: 'one' }, ctx))
      .item!
    const related = (await items.apply({ kind: 'create', title: 'Other' }, ctx)).item!
    ctx.semanticSearch = true
    ctx.refreshSearch = () => ({ ...ctx, semanticSearch: enabled })
    ctx.localSearch = async () => {
      enabled = false
      return new Map([[related.id, 0.9]])
    }
    const result = await items.apply({ kind: 'search', query: 'Pairing' }, ctx)
    expect(result.items.map((item) => item.id)).toEqual([direct.id])
  })

  it('rechecks deletion during the final source read of a local search', async () => {
    const work = request('one')
    work.acceptance!.messageId = 'source'
    ctx.requests = [work]
    const read = async (): Promise<BotItemMessage[]> => [
      { sessionId: session, id: 'source', at: 1, text: 'Owner text', role: 'user' },
    ]
    ctx.readMessages = read
    await items.apply({ kind: 'create', title: 'Pairing', requestId: 'one' }, ctx)
    ctx.semanticSearch = true
    ctx.localSearch = async () => {
      ctx.readMessages = async () => {
        await new BotItems(folder).forget(botId, { requestId: 'one' })
        return read()
      }
      return new Map()
    }
    expect((await items.apply({ kind: 'search', query: 'Pairing' }, ctx)).items).toEqual([])
  })

  it('discards all search hints after a concurrent correction to a different item', async () => {
    const source = (await items.apply({ kind: 'create', title: 'Deployment' }, ctx)).item!
    const related = (await items.apply({ kind: 'create', title: 'Release' }, ctx)).item!
    const edit = { kind: 'edit', itemId: source.id, section: 'latest' } as const
    const changed = (await items.apply({ ...edit, revision: source.revision, text: 'Alias' }, ctx))
      .item!
    ctx.semanticSearch = true
    ctx.localSearch = async () => {
      await new BotItems(folder).apply({ ...edit, revision: changed.revision, text: '' }, ctx)
      return new Map([[related.id, 0.9]])
    }
    expect((await items.apply({ kind: 'search', query: 'Alias' }, ctx)).items).toEqual([])
  })

  it('retains the delta if the original disappears while a checkpoint is being prepared', async () => {
    const work = request('one')
    work.acceptance!.messageId = 'source'
    ctx.requests = [work]
    const source: BotItemMessage = {
      id: 'source',
      sessionId: session,
      at: 1,
      text: 'Owner message',
      role: 'user',
    }
    ctx.readMessages = async () => [source]
    const item = (await items.apply({ kind: 'create', title: 'Pairing', requestId: work.id }, ctx))
      .item!
    const started = Promise.withResolvers<void>()
    const pending = Promise.withResolvers<BotItemMessage[]>()
    ctx.readMessages = async () => {
      started.resolve()
      return pending.promise
    }
    const checkpoint = items.checkpoint(item.id, ctx)
    await started.promise
    ctx.readMessages = async () => []
    pending.resolve([source])
    expect(await checkpoint).toBe(false)
    ctx.readMessages = async () => [source]
    expect(await new BotItems(folder).checkpoint(item.id, ctx)).toBe(true)
  })

  it('drops results deleted while an optional search was in flight', async () => {
    const item = (await items.apply({ kind: 'create', title: 'Pairing', requestId: 'one' }, ctx))
      .item!
    ctx.semanticSearch = true
    ctx.localSearch = async () => {
      await new BotItems(folder).forget(botId, { requestId: 'one' })
      return new Map([[item.id, 1]])
    }
    expect((await items.apply({ kind: 'search', query: 'Pairing' }, ctx)).items).toEqual([])
  })

  it('remembers a return brief interval without consuming unseen changes', async () => {
    const item = (await items.apply({ kind: 'create', title: 'Pairing', requestId: 'one' }, ctx))
      .item!
    const visit = { kind: 'return', itemId: item.id } as const
    const prefs = { ...ctx, briefs: true, briefMinutes: 60 }
    expect((await items.apply(visit, prefs)).brief).toContain('passed')
    await items.apply(
      {
        kind: 'decide',
        itemId: item.id,
        revision: item.revision,
        state: 'constraint',
        text: 'Wait for Linux',
      },
      ctx,
    )
    const restored = new BotItems(folder)
    expect((await restored.apply(visit, prefs)).brief).toBeUndefined()
    expect((await restored.apply(visit, { ...prefs, briefMinutes: 0 })).brief).toContain(
      'Wait for Linux',
    )
    expect((await restored.apply(visit, prefs)).brief).toBeUndefined()
  })

  it('deduplicates optional return briefs and never treats a repeat attempt as a reusable workflow', async () => {
    const item = (await items.apply({ kind: 'create', title: 'Pairing', requestId: 'one' }, ctx))
      .item!
    const visit = { kind: 'return', itemId: item.id } as const
    expect((await items.apply(visit, ctx)).brief).toBeUndefined()
    ctx.briefs = true
    expect((await items.apply(visit, { ...ctx, remainingTokens: 0 })).brief).toBeUndefined()
    expect((await items.apply(visit, ctx)).brief).toContain('passed')
    expect((await new BotItems(folder).apply(visit, ctx)).brief).toBeUndefined()
    const second = request('two', 'sibling')
    second.itemId = item.id
    second.taskId = 'one'
    ctx.requests = [request('one'), second]
    await items.record(second, ctx)
    expect((await items.apply(visit, ctx)).item?.suggestions).toEqual([])
    delete second.taskId
    const linked = (await items.apply(visit, ctx)).item!
    expect(linked.suggestions).toHaveLength(1)
    const suggestion = linked.suggestions[0]!
    const edit = {
      kind: 'draft',
      itemId: item.id,
      revision: linked.revision,
      suggestionId: suggestion.id,
      draft: { ...suggestion.draft, trigger: 'Only on owner request' },
    } as const
    await expect(items.apply(edit, { ...ctx, user: false })).rejects.toThrow()
    const updated = (await items.apply(edit, ctx)).item!
    expect(updated.suggestions[0]?.draft.trigger).toBe('Only on owner request')
    await items.apply(
      { kind: 'ignore', itemId: item.id, revision: updated.revision, suggestionId: suggestion.id },
      ctx,
    )
    expect((await new BotItems(folder).apply(visit, ctx)).item?.suggestions).toEqual([])
    expect(ctx.requests).toHaveLength(2)
  })

  it('keeps equal names separate and honors an owner correction after reloading', async () => {
    const create = { kind: 'create', title: '机器接入' } as const
    const first = (await items.apply({ ...create, requestId: 'one' }, ctx)).item!
    await items.apply({ ...create, requestId: 'two' }, ctx)
    const query = { kind: 'search', query: '昨天那个接入怎么样了' } as const
    expect((await items.apply(query, ctx)).ambiguous).toBe(true)
    const corrected = (
      await items.apply(
        { kind: 'unlink', itemId: first.id, revision: first.revision, requestId: 'one' },
        ctx,
      )
    ).item!
    const archived = (
      await items.apply({ kind: 'archive', itemId: first.id, revision: corrected.revision }, ctx)
    ).item!
    const work = request('one')
    work.itemId = first.id
    const reopened = new BotItems(folder)
    await reopened.record(work, { ...ctx, requests: [work] })
    expect((await reopened.apply(query, ctx)).items).toHaveLength(1)
    const restored = (
      await reopened.apply({ kind: 'restore', itemId: first.id, revision: archived.revision }, ctx)
    ).item!
    expect(restored.requestIds).toEqual([])
  })

  it('remembers delivered evidence by scope, while repeating constraints and waiting decisions', async () => {
    const work = request('one')
    ctx.requests = [work]
    const { item } = await items.apply({ kind: 'create', title: 'Pairing', requestId: 'one' }, ctx)
    const pinned = (
      await items.apply(
        {
          kind: 'decide',
          itemId: item!.id,
          revision: item!.revision,
          state: 'constraint',
          text: 'Keep old Linux.',
        },
        ctx,
      )
    ).item!
    await items.apply(
      {
        kind: 'decide',
        itemId: pinned.id,
        revision: pinned.revision,
        state: 'pending',
        text: 'Which host?',
      },
      ctx,
    )
    const key = 'f'.repeat(64)
    const first = new ContextDelivery(key)
    const original = await items.context({ ...ctx, delivery: first })
    expect(original).toContain('readEvidence')
    const saved = first.commit(key, undefined)!
    expect(isContextBaseline(saved)).toBe(true)
    expect(JSON.stringify(saved)).not.toContain('Keep old Linux.')
    expect(first.commit(key, saved)).toBeUndefined()
    const after = await new BotItems(folder).context({
      ...ctx,
      delivery: new ContextDelivery(key, structuredClone(saved)),
    })
    expect(after).not.toContain('readEvidence')
    expect(after).toContain('Which host?')
    expect(after).toContain('Keep old Linux.')
    expect(after).toContain('No merge')
    expect(
      await items.context({ ...ctx, delivery: new ContextDelivery(key, saved, true) }),
    ).toContain('readEvidence')
    expect(
      await items.context({ ...ctx, delivery: new ContextDelivery('b'.repeat(64), saved) }),
    ).toContain('readEvidence')
  })

  it('keeps a request locator when evidence exceeds the context budget', async () => {
    const work = request('one')
    work.acceptance!.criteria[0]!.evidenceRefs = Array.from(
      { length: 16 },
      (_, i) => String(i) + 'x'.repeat(360),
    )
    const scope = { ...ctx, requests: [work] }
    await items.apply({ kind: 'create', title: 'Pairing', requestId: 'one' }, scope)
    const recall = await items.context(scope)
    expect(Buffer.byteLength(recall)).toBeLessThanOrEqual(4096)
    expect(recall).toContain('worker-one')
    expect(recall).toContain('No merge')
    expect(recall).toContain('version-C')
    expect(recall).not.toContain('xxxxxxxx')
  })

  it('rebuilds only the linked goal in a room and never includes adjacent private messages', async () => {
    const work = request('one')
    work.acceptance!.messageId = 'shared'
    const source: BotItemMessage = {
      id: 'shared',
      sessionId: session,
      role: 'user',
      text: 'Keep pairing and no merge.',
      at: 2,
    }
    const scope: BotItemContext = {
      ...ctx,
      requests: [work, request('two')],
      readMessages: async () => [source, { ...source, id: 'next', text: 'Private discussion.' }],
    }
    const { item } = await items.apply(
      { kind: 'create', title: 'Pairing', requestId: work.id },
      scope,
    )
    const other = await items.apply({ kind: 'create', title: 'Layout', requestId: 'two' }, scope)
    const linked: BotItemContext = {
      ...scope,
      sessionId: 'sibling',
      roomItem: item!.id,
      user: false,
      turn: { sessionId: 'sibling', messageId: 'here', text: 'Continue.' },
      shares: rebuildShares(3000),
      contextTokens: 1500,
    }
    const text = await items.context(linked)
    expect(text).toContain(item!.id)
    expect(text).toContain('worker-one')
    expect(text).toContain('No merge')
    expect(text).not.toContain(other.item!.id)
    expect(estimatedTokens(text)).toBeLessThanOrEqual(1500)
    const original = {
      kind: 'original' as const,
      itemId: item!.id,
      sessionId: session,
      messageId: source.id,
    }
    expect((await items.apply(original, linked)).messages).toEqual([source])
    expect((await items.apply(original, scope)).messages).toHaveLength(2)
    await expect(items.apply({ kind: 'detail', itemId: other.item!.id }, linked)).rejects.toThrow()
    await expect(items.apply({ kind: 'create', title: 'Unrelated goal' }, linked)).rejects.toThrow()
  })

  it('recalls separate targets from the real turn ahead of stale conversation context', async () => {
    const first = request('one')
    const second = { ...request('two'), title: 'Compatibility matrix' }
    const scope = { ...ctx, requests: [first, second] }
    const pairing = (
      await items.apply({ kind: 'create', title: 'Pairing migration', requestId: first.id }, scope)
    ).item!
    const matrix = (
      await items.apply(
        { kind: 'create', title: 'Compatibility matrix', requestId: second.id },
        scope,
      )
    ).item!
    const text = await new BotItems(folder).context({
      ...scope,
      query: 'Outdated subject',
      turn: {
        sessionId: session,
        messageId: 'current-owner-message',
        text:
          'Continue the pairing migration without removing old links. ' +
          'x'.repeat(1100) +
          '\nCompare the compatibility matrix, analysis only. Discuss rolling storage back.',
      },
      remainingTokens: 1100,
    })
    for (const value of [
      pairing.id,
      matrix.id,
      'worker-one',
      'worker-two',
      'current-owner-message',
    ])
      expect(text).toContain(value)
    expect(estimatedTokens(text)).toBeLessThanOrEqual(1100)
    expect(Buffer.byteLength(text)).toBeLessThanOrEqual(4096)
  })

  it('resolves the order actually shown after restart and preserves focus through background reports', async () => {
    const first = request('one')
    const second = { ...request('two'), projectPath: '/other-app', targetHostName: 'Laptop' }
    const chats = new Map<string, BotItemMessage[]>()
    const owner = {
      id: 'owner-list',
      role: 'user',
      text: 'Show the two projects.',
      sessionId: session,
      at: 1,
    } as const
    chats.set(owner.id, [owner])
    const scope: BotItemContext = {
      ...ctx,
      user: false,
      requests: [first, second],
      readMessages: async (_, id) => chats.get(id) ?? [],
      turn: { sessionId: session, messageId: owner.id, text: owner.text },
    }
    const left = (
      await items.apply({ kind: 'create', title: 'Pairing', requestId: first.id }, scope)
    ).item!
    const right = (
      await items.apply({ kind: 'create', title: 'Pairing', requestId: second.id }, scope)
    ).item!
    const ref = (item: typeof left) => ({ itemId: item.id, revision: item.revision })
    await expect(
      items.apply(
        { kind: 'focus', items: [ref(right)] },
        { ...scope, refreshSearch: () => ({ ...scope, turn: undefined }) },
      ),
    ).rejects.toThrow()
    await items.apply({ kind: 'focus', items: [ref(left)] }, scope)
    const shown = await items.apply({ kind: 'publish', items: [ref(left), ref(right)] }, scope)
    const draft = await items.apply({ kind: 'publish', items: [ref(right), ref(left)] }, scope)
    expect(shown.orderedList!.revision).toBeLessThan(draft.orderedList!.revision)
    chats.get(owner.id)!.push({
      id: 'displayed-reply',
      role: 'assistant',
      text: shown.display!,
      sessionId: session,
      at: 2,
    })
    second.status = 'waiting_user'
    second.waitingTitle = 'Approve the offline check?'
    second.updatedAt++
    await items.record(second, scope)
    const restarted = new BotItems(folder)
    const ordinal = {
      kind: 'resolve',
      listId: shown.orderedList!.id,
      listRevision: shown.orderedList!.revision,
      position: 2,
    } as const
    const resolved = await restarted.apply(ordinal, scope)
    expect(resolved.item?.id).toBe(right.id)
    expect(resolved.shownRevision).toBe(right.revision)
    expect(resolved.item!.revision).toBeGreaterThan(right.revision)
    expect(
      await restarted.apply(
        { ...ordinal, listId: draft.orderedList!.id, listRevision: draft.orderedList!.revision },
        scope,
      ),
    ).toMatchObject({ unavailable: true })
    const recall = await restarted.context({
      ...scope,
      turn: { sessionId: session, messageId: 'owner-followup', text: 'What about the second one?' },
    })
    expect(recall).toContain(shown.orderedList!.id)
    expect(recall).not.toContain(draft.orderedList!.id)
    expect(recall).toContain(
      '"itemId":"' + left.id + '","revision":' + left.revision + ',"via":"focus"',
    )
    expect(recall).toContain('Approve the offline check?')
    await expect(restarted.apply(ordinal, { ...scope, requests: [first] })).resolves.toMatchObject({
      unavailable: true,
    })
    await expect(
      restarted.apply(ordinal, { ...scope, sessionId: 'sibling' }),
    ).resolves.toMatchObject({ unavailable: true })
    chats.delete(owner.id)
    await expect(restarted.apply(ordinal, scope)).resolves.toMatchObject({ unavailable: true })
    expect(await restarted.context(scope)).not.toContain(shown.orderedList!.id)
  })

  it('checks fresh scoped constraints and carries only the moved work restrictions to its new item', async () => {
    const first = request('one')
    const second = { ...request('two'), projectPath: '/other-app' }
    first.acceptance!.constraints = ['Keep existing pairing']
    second.acceptance!.constraints = ['Research only']
    const scope = { ...ctx, requests: [first, second] }
    const left = (
      await items.apply({ kind: 'create', title: 'Pairing', requestId: first.id }, scope)
    ).item!
    const right = (
      await items.apply({ kind: 'create', title: 'Compatibility', requestId: second.id }, scope)
    ).item!
    const action = {
      kind: 'decide',
      itemId: left.id,
      requestId: first.id,
      state: 'constraint',
      text: 'Ubuntu only',
    } as const
    const corrected = (await items.apply({ ...action, revision: left.revision }, scope)).item!
    const renamed = (
      await items.apply(
        {
          kind: 'rename',
          itemId: left.id,
          revision: corrected.revision,
          title: 'Pairing migration',
        },
        scope,
      )
    ).item!
    await expect(
      items.dispatch({ itemId: left.id, revision: left.revision, requestId: first.id }, scope),
    ).rejects.toThrow()
    expect(
      (
        await items.dispatch(
          { itemId: left.id, revision: renamed.revision, requestId: first.id },
          scope,
        )
      ).constraints,
    ).toEqual(['Keep existing pairing', 'Ubuntu only'])
    await expect(
      items.dispatch(
        { itemId: left.id, revision: renamed.revision, requestId: first.id },
        { ...scope, refreshSearch: () => ({ ...scope, requests: [second] }) },
      ),
    ).rejects.toThrow()
    const move = {
      kind: 'move',
      itemId: left.id,
      revision: renamed.revision,
      requestId: first.id,
      targetItemId: right.id,
      targetRevision: right.revision,
    } as const
    await expect(items.apply(move, { ...scope, user: false })).rejects.toThrow()
    const moved = (await items.apply(move, scope)).item!
    await expect(items.apply({ ...move, targetRevision: moved.revision }, scope)).rejects.toThrow()
    const restarted = new BotItems(folder)
    first.itemId = left.id
    first.updatedAt++
    first.status = 'running'
    await restarted.record(first, scope)
    const origin = (await restarted.apply({ kind: 'detail', itemId: left.id }, scope)).item!
    expect(origin.title).toBe('Pairing migration')
    expect(origin.requestIds).toEqual([])
    const target = (await restarted.apply({ kind: 'detail', itemId: right.id }, scope)).item!
    expect(
      (
        await restarted.dispatch(
          { itemId: right.id, revision: target.revision, requestId: second.id },
          scope,
        )
      ).constraints,
    ).toEqual(['Research only'])
    expect(
      (
        await restarted.dispatch(
          { itemId: right.id, revision: target.revision, requestId: first.id },
          scope,
        )
      ).constraints,
    ).toEqual(['Keep existing pairing', 'Ubuntu only'])
    const pending = (
      await restarted.apply(
        {
          ...action,
          itemId: right.id,
          revision: target.revision,
          state: 'pending',
          text: 'Which Ubuntu version?',
        },
        scope,
      )
    ).item!
    await expect(
      restarted.dispatch(
        { itemId: right.id, revision: pending.revision, requestId: first.id },
        scope,
      ),
    ).rejects.toThrow()
    expect(
      (
        await restarted.dispatch(
          { itemId: right.id, revision: pending.revision, requestId: second.id },
          scope,
        )
      ).constraints,
    ).toEqual(['Research only'])
  })

  it('keeps a return brief timeline bounded and scoped to the owner after compaction', async () => {
    const work = ctx.requests[0]!
    const item = (await items.apply({ kind: 'create', title: 'Upgrade', requestId: work.id }, ctx))
      .item!
    await items.checkpoint(item.id, ctx)
    const detail = { kind: 'detail', itemId: item.id } as const
    const reopened = new BotItems(folder)
    expect((await reopened.apply(detail, ctx)).item?.activity).toEqual([
      {
        requestId: work.id,
        at: work.updatedAt,
        status: 'delivered',
        review: 'passed',
        progress: '2/2',
      },
    ])
    for (let i = 0; i < 21; i++) {
      work.updatedAt++
      work.acceptance!.state = i % 2 ? 'passed' : 'blocked'
      work.acceptance!.revision++
      await reopened.record(work, ctx)
    }
    const recent = (await reopened.apply(detail, ctx)).item!.activity!
    expect(recent).toHaveLength(20)
    expect(recent.at(-1)?.review).toBe('blocked')
    expect((await reopened.apply(detail, { ...ctx, user: false })).item?.activity).toBeUndefined()
    expect((await reopened.apply({ kind: 'list' }, ctx)).items[0]?.activity).toBeUndefined()
    await expect(reopened.apply(detail, { ...ctx, requests: [] })).rejects.toThrow()
    const json = await readFile(path.join(folder, 'items', 'items.json'), 'utf8')
    expect(json).not.toContain('"activity"')
  })

  it('replays a return brief until the owner sees it and keeps later changes unread', async () => {
    ctx.briefs = true
    ctx.briefMinutes = 60
    const work = ctx.requests[0]!
    const item = (await items.apply({ kind: 'create', title: 'Upgrade', requestId: work.id }, ctx))
      .item!
    const visit = { kind: 'return', itemId: item.id, deferRead: true } as const
    const receipt = { kind: 'read_brief', itemId: item.id, through: item.revision } as const
    expect((await items.apply(visit, ctx)).brief).toContain('passed')
    const restarted = new BotItems(folder)
    expect((await restarted.apply(visit, ctx)).brief).toContain('passed')
    work.acceptance!.state = 'blocked'
    work.acceptance!.revision++
    work.updatedAt++
    await restarted.record(work, ctx)
    await restarted.apply(receipt, ctx)
    await restarted.apply(receipt, ctx)
    const changed = await restarted.apply(visit, ctx)
    expect(changed.brief).toContain('blocked')
    expect(changed.brief).not.toContain('passed')
    const newer = { ...receipt, through: changed.item!.revision }
    expect(newer.through).toBeGreaterThan(receipt.through)
    await restarted.apply(newer, ctx)
    await restarted.apply(receipt, ctx)
    expect((await new BotItems(folder).apply(visit, ctx)).brief).toBeUndefined()
  })

  it('validates a return brief receipt against the owner and the current item before writing', async () => {
    ctx.briefs = true
    const item = (await items.apply({ kind: 'create', title: 'Upgrade', requestId: 'one' }, ctx))
      .item!
    const visit = { kind: 'return', itemId: item.id, deferRead: true } as const
    const receipt = { kind: 'read_brief', itemId: item.id, through: item.revision } as const
    expect(parseBotItemAction(receipt)).toEqual(receipt)
    for (const invalid of [
      { ...visit, deferRead: 'true' },
      { ...receipt, through: 0 },
      { ...receipt, through: 1.5 },
      { ...receipt, user: true },
    ])
      expect(parseBotItemAction(invalid)).toBeNull()
    for (const other of [
      { ...ctx, owner: false },
      { ...ctx, user: false },
      { ...ctx, briefs: false },
      { ...ctx, roomItem: item.id },
      { ...ctx, requests: [] },
      { ...ctx, refreshSearch: () => ({ ...ctx, requests: [] }) },
      { ...ctx, refreshSearch: () => ({ ...ctx, briefs: false }) },
    ])
      await expect(items.apply(receipt, other)).rejects.toThrow()
    await expect(items.apply({ ...receipt, through: item.revision + 1 }, ctx)).rejects.toThrow()
    const tmp = path.join(folder, 'items', 'items.json.tmp')
    await mkdir(tmp)
    await expect(items.apply(receipt, ctx)).rejects.toThrow()
    await rm(tmp, { recursive: true })
    expect((await new BotItems(folder).apply(visit, ctx)).brief).toContain('passed')
  })

  it('protects the original journal from trimming after a folder identity mismatch', async () => {
    await items.apply({ kind: 'create', title: 'Upgrade', requestId: 'one' }, ctx)
    await expect(items.pinnedIds('bot-other')).rejects.toThrow()
    await expect(items.mergeHeld('bot-other', 'one')).rejects.toThrow()
    expect(await items.pinnedIds(botId)).toEqual(['one'])
  })

  it('does not consume a return brief when a write fails and preserves it across restart', async () => {
    ctx.briefs = true
    const item = (await items.apply({ kind: 'create', title: 'Upgrade', requestId: 'one' }, ctx))
      .item!
    const file = path.join(folder, 'items', 'items.json')
    const before = await readFile(file, 'utf8')
    const action = { kind: 'return', itemId: item.id } as const
    await mkdir(file + '.tmp')
    await expect(items.apply(action, ctx)).rejects.toThrow()
    expect(await readFile(file, 'utf8')).toBe(before)
    await rm(file + '.tmp', { recursive: true })
    const restarted = new BotItems(folder)
    expect((await restarted.apply(action, ctx)).brief).toContain('one')
    expect((await new BotItems(folder).apply(action, ctx)).brief).toBeUndefined()
  })

  it('recovers a delivery saved before its item journal without repeating the return brief', async () => {
    ctx.briefs = true
    const work = ctx.requests[0]!
    const item = (await items.apply({ kind: 'create', title: 'Upgrade', requestId: work.id }, ctx))
      .item!
    const action = { kind: 'return', itemId: item.id } as const
    await items.apply(action, ctx)
    await items.checkpoint(item.id, ctx)
    work.acceptance!.state = 'blocked'
    work.acceptance!.revision++
    work.updatedAt++
    // Only the request ledger made it to disk before the host stopped.
    const reopened = new BotItems(folder)
    const result = await reopened.apply(action, ctx)
    expect(result.brief).toContain('blocked')
    expect(result.item?.revision).toBe(item.revision + 1)
    await reopened.record(work, ctx)
    const next = await new BotItems(folder).apply(action, ctx)
    expect(next.brief).toBeUndefined()
    expect(next.item?.revision).toBe(result.item?.revision)
  })

  it.each(['duplicate', 'future position', 'inverted checkpoint'])(
    'protects the original journal if it contains a %s',
    async (fault) => {
      const item = (await items.apply({ kind: 'create', title: 'First', requestId: 'one' }, ctx))
        .item!
      await items.checkpoint(item.id, ctx)
      const file = path.join(folder, 'items', 'items.json')
      const saved = JSON.parse(await readFile(file, 'utf8'))
      if (fault === 'duplicate') saved.items.push(saved.items[0])
      if (fault === 'future position') saved.items[0].readRevision = item.revision + 1
      if (fault === 'inverted checkpoint') saved.items[0].checkpoint.from = item.revision + 1
      const broken = JSON.stringify(saved)
      await writeFile(file, broken)
      await expect(
        new BotItems(folder).apply({ kind: 'create', title: 'Other' }, ctx),
      ).rejects.toThrow()
      expect(await readFile(file, 'utf8')).toBe(broken)
    },
  )

  it('keeps unreadable storage intact and limits degraded recall to authorized history', async () => {
    await items.apply(
      { kind: 'create', title: 'Never replay this cached item', requestId: 'one' },
      ctx,
    )
    const file = path.join(folder, 'items', 'items.json')
    await writeFile(file, '{"version":42}')
    const context = await items.context({ ...ctx, requests: [request('one')] })
    expect(context).toContain('unavailable')
    expect(context).toContain('worker-one')
    expect(context).not.toContain('cached item')
    expect(await items.context({ ...ctx, owner: false })).toBe('')
    await expect(items.apply({ kind: 'create', title: 'Replacement' }, ctx)).rejects.toThrow()
    expect(await readFile(file, 'utf8')).toBe('{"version":42}')
  })
})
