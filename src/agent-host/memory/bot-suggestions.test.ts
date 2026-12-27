import { mkdtemp, readFile, rm } from 'node:fs/promises'
import { tmpdir } from 'node:os'
import path from 'node:path'
import type { BotItem, BotItemDecision } from '@shared/bot-items'
import { afterEach, beforeEach, describe, expect, it } from 'vitest'
import {
  BotMemorySuggestions,
  preferenceDraft,
  procedureDraft,
  type BotSuggestionDraft,
} from './bot-suggestions'
import { MemoryService } from './service'

const DAY = 86_400_000
const scope = { layer: 'bot', botId: 'test-bot' } as const
const user = { agentId: null, sessionId: null }
const item = { id: 'item', revision: 1 } as BotItem

function preference(
  text = 'For this Bot, always include verification results.',
): BotSuggestionDraft {
  const decision: BotItemDecision = {
    id: text,
    revision: 1,
    sessionId: 'owner-chat',
    messageId: 'owner-message',
    state: 'confirmed',
    at: 1,
    text,
    affectedRequestIds: [],
  }
  return preferenceDraft(item, decision, text)!
}

function procedure(): BotSuggestionDraft {
  return procedureDraft(
    item,
    {
      id: 'verified-comparison',
      draft: {
        kind: 'workflow',
        trigger: 'Compare reports',
        parameters: '/example/private-reports',
        steps: 'Compare checksums for the two reports.',
        permissions: 'example-permissions',
        criteria: 'Explain observed differences.',
      },
      requestIds: ['first', 'second'],
    },
    'owner-chat',
    ['first:1', 'second:1'],
  )
}

describe('private Bot suggestion storage', () => {
  let root: string
  let memory: MemoryService
  let now: number
  let active: boolean
  let idle: boolean
  let suggestions: BotSuggestionDraft[]
  const access = {
    active: () => active,
    idle: () => idle,
    drafts: async () => suggestions,
  }

  function store() {
    return new BotMemorySuggestions(memory, () => now)
  }

  beforeEach(async () => {
    root = await mkdtemp(path.join(tmpdir(), 'tutti-bot-suggestions-'))
    now = 50 * DAY
    memory = new MemoryService({
      root,
      log: () => {},
      projects: () => [],
      claudeAgents: () => [],
      now: () => now,
    })
    active = true
    idle = true
    suggestions = [preference()]
  })

  afterEach(async () => {
    await rm(root, { recursive: true, force: true })
  })

  it('offers bounded idle suggestions once and saves the edited text as private memory', async () => {
    suggestions = [preference(), preference(), procedure()]
    idle = false
    expect(await store().list(scope.botId, access)).toEqual([])
    idle = true
    const proposals = await store().list(scope.botId, access)
    expect(proposals).toHaveLength(2)
    expect(await memory.list(scope)).toEqual([])
    expect(proposals[1]?.suggestion).toMatchObject({ kind: 'workflow', verifiedRuns: 2 })
    expect(JSON.stringify(proposals)).not.toContain('/example/private-reports')
    expect(JSON.stringify(proposals)).not.toContain('example-permissions')

    const first = proposals[0]!
    await store().answer(scope.botId, access, {
      sessionId: first.sessionId,
      entryId: first.entryId,
      decision: 'remember',
      draft: {
        title: 'Report check outcomes',
        description: '',
        body: 'Include local check outcomes.',
      },
    })
    const entries = await memory.list(scope)
    expect(entries).toHaveLength(1)
    expect(entries[0]).toMatchObject({
      title: 'Report check outcomes',
      body: 'Include local check outcomes.',
      source: user,
    })
    expect(await memory.list({ layer: 'global' })).toEqual([])
    expect(await store().list(scope.botId, access)).toEqual([proposals[1]])
  })

  it('persists bounded idle scans and keeps unread older suggestions answerable across reloads', async () => {
    const ids = Array.from({ length: 13 }, (_, i) => ({ id: 'private-item-' + i }))
    const pages: string[][] = []
    const read = {
      ...access,
      drafts: async (page: (rows: typeof ids) => typeof ids) => {
        const selected = page(ids)
        pages.push(selected.map((row) => row.id))
        return selected
          .filter((row) => row.id === ids[8]!.id)
          .map((row) => {
            const candidate = preference()
            return { ...candidate, itemId: row.id }
          })
      },
    }
    idle = false
    expect(await store().list(scope.botId, read)).toHaveLength(0)
    expect(pages).toEqual([])
    idle = true
    expect(await store().list(scope.botId, read)).toHaveLength(0)
    expect(pages[0]).toEqual(ids.slice(0, 5).map((row) => row.id))
    const [card] = await store().list(scope.botId, read)
    expect(card).toBeDefined()
    expect(await store().list(scope.botId, read)).toEqual([card])
    expect(pages.flat()).toContain(ids.at(-1)!.id)
    expect(pages.every((p) => p.length === 5)).toBe(true)
    await store().answer(scope.botId, read, {
      sessionId: card!.sessionId,
      entryId: card!.entryId,
      decision: 'skip',
    })
    for (let i = 0; i < 4; i++) expect(await store().list(scope.botId, read)).toHaveLength(0)
    const raw = await readFile(path.join(memory.botFolder(scope.botId), 'suggestions.json'), 'utf8')
    expect(raw).not.toContain('private-item-')
    expect(raw).not.toContain('include verification')
  })

  it('keeps dismissal and ignored cooldown across reloads', async () => {
    suggestions = [preference(), procedure()]
    const [first, second] = await store().list(scope.botId, access)
    await store().answer(scope.botId, access, {
      sessionId: first!.sessionId,
      entryId: first!.entryId,
      decision: 'skip',
    })
    now += 8 * DAY
    expect(await store().list(scope.botId, access)).toEqual([])
    now += 30 * DAY
    const refreshed = await store().list(scope.botId, access)
    expect(refreshed.map((row) => row.entryId)).toEqual([second!.entryId])
    await store().answer(scope.botId, access, {
      sessionId: second!.sessionId,
      entryId: second!.entryId,
      decision: 'later',
    })
    expect(await store().list(scope.botId, access)).toEqual([])
    expect(await memory.list(scope)).toEqual([])
  })

  it('declines a revoked or stale draft and preserves a manual entry added during review', async () => {
    const [card] = await store().list(scope.botId, access)
    const answer = () =>
      store().answer(scope.botId, access, {
        sessionId: card!.sessionId,
        entryId: card!.entryId,
        decision: 'remember',
      })
    active = false
    await expect(answer()).rejects.toMatchObject({ code: 'forbidden' })
    active = true
    suggestions = []
    await expect(answer()).rejects.toMatchObject({ code: 'not_found' })
    suggestions = [preference()]
    await memory.save(
      scope,
      null,
      { title: card!.title, description: '', body: 'My handwritten rule.' },
      user,
    )
    await expect(answer()).rejects.toMatchObject({ code: 'not_found' })
    const entries = await memory.list(scope)
    expect(entries).toHaveLength(1)
    expect(entries[0]?.body).toBe('My handwritten rule.')
  })

  it('does not propose a one-off instruction or an incomplete owner quote', () => {
    const decision: BotItemDecision = {
      id: 'choice',
      sessionId: 'owner-chat',
      messageId: 'owner-message',
      revision: 1,
      state: 'confirmed',
      at: 1,
      text: 'For this Bot, always include files for this task.',
      affectedRequestIds: [],
    }
    expect(preferenceDraft(item, decision, decision.text)).toBeNull()
    decision.text = 'For this Bot, always include files.'
    expect(
      preferenceDraft(item, decision, 'Do not write “For this Bot, always include files.”'),
    ).toBeNull()
  })
})
