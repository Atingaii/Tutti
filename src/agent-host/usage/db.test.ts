import { appendFileSync, utimesSync, writeFileSync } from 'node:fs'
import { mkdirSync, mkdtempSync, rmSync, statSync } from 'node:fs'
import os from 'node:os'
import path from 'node:path'
import { DatabaseSync } from 'node:sqlite'
import { zstdCompressSync } from 'node:zlib'
import { afterEach, describe, expect, it } from 'vitest'
import { chunkTokens } from '../acp/mapper'
import { inUsageWorker } from '../testing/usage-worker'
import { SCHEMA_VERSION, UsageDb } from './db'
import { UsageManager } from './manager'
import { opencodeReader } from './readers/opencode'
import { normalizeModel, priceFor, type FileCursor, type LogReader, type UsageRow } from './model'
import { LOG_READERS } from './readers'
import { recordRows } from './record'
import { keepsNewer } from './rows'
import { startUsageService } from './service'
import { UsageStore } from './store'

const dirs: string[] = []

function tempFile(): string {
  const dir = mkdtempSync(path.join(os.tmpdir(), 'tutti-usage-'))
  dirs.push(dir)
  return path.join(dir, 'state', 'usage.db')
}

afterEach(() => {
  for (const dir of dirs.splice(0)) rmSync(dir, { recursive: true, force: true })
})

describe("the usage database's upgrade to version 3", () => {
  it("takes the cache out of the input of Tutti's rows for agents that held it there", () => {
    const file = tempFile()
    UsageDb.open(file, () => {}).close()
    const raw = new DatabaseSync(file)
    const insert = raw.prepare(
      `INSERT INTO usage (key, source, agent_id, session_id, project, model, at, input, output,
        reasoning, cache_read, cache_write, cache_write_1h, turn)
      VALUES (?, ?, ?, 's', '/p', 'm', 0, ?, 10, NULL, ?, ?, 0, 1)`,
    )
    const rows: [string, string, string, number, number, number, number][] = [
      // key, source, agent, input as stored, cache read, cache write, input after
      ['pi', 'kettu', 'pi', 1_584_482, 1_402_752, 0, 181_730],
      ['dsh', 'kettu', 'deepseek~work', 1500, 300, 0, 1200],
      ['cline', 'kettu', 'cline', 100, 60, 5, 35],
      ['gemini', 'kettu', 'gemini', 3150, 3000, 0, 150],
      ['qoder', 'kettu', 'qoder-cn~cn', 3150, 3000, 50, 100],
      ['pi-plain', 'kettu', 'pi', 100, 0, 0, 100],
      // An input under its cache never held it.
      ['pi-apart', 'kettu', 'pi', 10, 300, 0, 10],
      ['claude', 'kettu', 'claude-code', 8, 80_289, 85_417, 8],
      ['codex', 'log', 'codex', 100, 3000, 0, 100],
      ['picky', 'kettu', 'pinata', 1500, 300, 0, 1500],
    ]
    for (const [key, source, agent, input, read, write] of rows) {
      insert.run(key, source, agent, input, read, write)
    }
    raw.exec('PRAGMA user_version = 2')
    raw.close()

    const db = UsageDb.open(file, () => {})
    expect(db.status).toBe('ok')
    db.close()
    const check = new DatabaseSync(file)
    expect(check.prepare('PRAGMA user_version').get()!.user_version).toBe(SCHEMA_VERSION)
    const input = (key: string) =>
      (check.prepare('SELECT input FROM usage WHERE key = ?').get(key) as { input: number }).input
    for (const [key, , , , , , after] of rows) expect(input(key), key).toBe(after)
    const bucket = (agent: string) =>
      check
        .prepare("SELECT input, cache_read FROM buckets WHERE source = 'kettu' AND agent_id = ?")
        .get(agent)
    expect(bucket('pi')).toEqual({ input: 181_730 + 100 + 10, cache_read: 1_402_752 + 300 })
    expect(bucket('claude-code')).toEqual({ input: 8, cache_read: 80_289 })
    check.close()
  })
})

describe('priceFor variant matching', () => {
  it('counts gemini-4-helium and gemini-helium as one priced model, stored rows included (#8571)', () => {
    const price = priceFor('gemini-helium')
    expect(price).not.toBeNull()
    for (const name of ['gemini-4-helium', 'google/gemini-4-helium', 'Gemini-4-Helium (high)']) {
      expect(normalizeModel(name), name).toBe('gemini-helium')
      expect(priceFor(name), name).toEqual(price)
    }
    expect(priceFor('gemini-4-helium-high')).toEqual(price)
    expect(normalizeModel('gemini-4-helium-eap')).toBe('gemini-4-helium-eap')
    expect(normalizeModel('gemini-4-hydrogen')).toBe('gemini-4-hydrogen')

    const dayStart = Date.UTC(2026, 11, 20)
    const dayEnd = Date.UTC(2026, 11, 21)
    // Rows as earlier versions stored them, under both names.
    const row = (model: string, input: number): UsageRow => ({
      key: `ob:s1:e:1:${model}`,
      source: 'kettu',
      agentId: 'codex',
      sessionId: 'acp-1',
      project: '/repo',
      model,
      at: dayStart + 3_600_000,
      input,
      output: 0,
      reasoning: null,
      cacheRead: 0,
      cacheWrite: 0,
      cacheWrite1h: 0,
      turn: 0,
    })
    const file = tempFile()
    const writer = UsageDb.open(file, () => {})
    writer.write([
      row('gemini-4-helium', 1_000),
      row('gemini-helium', 200),
      row('gemini-4-neon', 30),
    ])
    writer.close()

    const db = UsageDb.open(file, () => {})
    try {
      const summary = (model?: string) =>
        db.summary(
          [dayStart, dayEnd],
          dayStart,
          dayEnd,
          { codex: 'kettu' },
          undefined,
          model === undefined ? undefined : { model },
        )
      const helium = summary().models.filter((m) => m.model.includes('helium'))
      expect(helium).toHaveLength(1)
      expect(helium[0]).toMatchObject({ model: 'gemini-helium', input: 1_200, unpricedTokens: 0 })
      expect(helium[0]!.cost).toBeCloseTo(1_200 * price!.input, 12)
      for (const name of ['gemini-helium', 'gemini-4-helium']) {
        expect(summary(name).days[0]?.input, name).toBe(1_200)
        expect(summary(name).models, name).toHaveLength(1)
      }
      const turn = db.sessionTurnUsage('s1')['e:1']
      expect(turn?.models.map((m) => [m.model, m.input]).sort()).toEqual([
        ['gemini-4-neon', 30],
        ['gemini-helium', 1_200],
      ])
    } finally {
      db.close()
    }
  })

  it('strips reasoning effort and routing suffixes and falls back to -preview', () => {
    expect(priceFor('gemini-4-argon-high')).toEqual(priceFor('gemini-4-argon'))
    expect(priceFor('claude-opus-5-5-max')).toEqual(priceFor('claude-opus-5-5'))
    expect(priceFor('gemini-3.8-flash-n')).toEqual(priceFor('gemini-3.8-flash'))
    expect(priceFor('gemini-3.7-flash-tiered')).toEqual(priceFor('gemini-3.7-flash'))
    expect(priceFor('gemini-3-flash-a')).toEqual(priceFor('gemini-3-flash'))
    expect(priceFor('gpt-4o-search-a')).toEqual(priceFor('gpt-4o-search-preview'))
    expect(priceFor('non-existent-model-xyz')).toBeNull()
  })
})

describe('request pricing in usage buckets', () => {
  it('prices a family from the selected request source without overlapping turn rows', () => {
    const db = UsageDb.open(tempFile(), () => {})
    const target = { id: 's1', agentId: 'opencode', acpSessionId: 'remote' } as const
    const row: UsageRow = {
      source: 'log',
      sessionId: 'remote',
      agentId: 'opencode',
      key: 'req:1',
      input: 1000,
      output: 500,
      reasoning: 50,
      cacheRead: 300000,
      cacheWrite: 200,
      cacheWrite1h: 20,
      turn: 0,
      model: 'gpt-6.2-sol',
      project: '/repo',
      at: 1000,
    }
    try {
      db.write([
        row,
        { ...row, key: 'req:2', cost: 0.25 },
        { ...row, key: 'req:3', cost: 0 },
        { ...row, key: 'other', agentId: 'codex', cost: 50 },
        {
          ...row,
          key: 'ob:s1:e:0:m',
          source: 'kettu',
          input: 20,
          output: 30,
          reasoning: 0,
          cacheRead: 0,
          cacheWrite: 0,
          cacheWrite1h: 0,
        },
        { ...row, key: 'ob:s10:e:0:m', source: 'kettu', cost: 100 },
      ])
      const sources = { opencode: 'log' } as const
      const query = () => db.sessionTotals([target], sources).s1!
      const item = query()
      expect(item.cost?.amount).toBeCloseTo(db.totals(0, 900000, sources)[0]!.cost!, 10)
      expect(item.tokens?.total).toBe(301750 * 3)
      expect(item.accountedBy).toBe('log')
      expect(item.recordedModel).toBe('gpt-6.2-sol')
      expect(item.cost?.source).toBe('estimated')
      const local = db.sessionTotals([target], { opencode: 'kettu' }).s1!
      expect(local.tokens?.total).toBe(50)
      expect(local.cost?.amount).toBeCloseTo(
        db.totals(0, 900000, { opencode: 'kettu' })[0]!.cost! - 100,
        10,
      )
      expect(db.sessionTotals([{ ...target, acpSessionId: 'missing' }], sources).s1).toEqual(local)
      db.setPrices({
        asOf: '2026-12-15',
        models: { [row.model]: { input: 0.002, output: 0, cacheRead: 0, cacheWrite: 0 } },
      })
      expect(query().cost?.amount).toBeCloseTo(2.25)
      db.write([{ ...row, key: 'unpriced', model: 'unlisted-model' }])
      expect(query().cost?.partial).toBe(true)
      expect(query().recordedModel).toBeUndefined()
      db.write([{ ...row, key: 'free', sessionId: 'free', cost: 0 }])
      expect(
        db.sessionTotals([{ ...target, id: 's2', acpSessionId: 'free' }], sources).s2?.cost,
      ).toEqual({ amount: 0, currency: 'USD', source: 'reported' })
      expect(db.sessionTotals([{ ...target, id: 's2', acpSessionId: 'absent' }], sources)).toEqual(
        {},
      )
      db.write([
        { ...row, key: 'late', at: 2000, cost: 0.5 },
        { ...row, key: 'later', at: 3000, cost: 0.75, model: 'other' },
        { ...row, key: 'ob:s1:new:0:m', source: 'kettu', at: 4000, cost: 99 },
      ])
      const since = (since: number) =>
        db.sessionTotals([{ ...target, window: { since, splitAt: 3000 } }], sources).s1?.segments
      expect(since(2000)).toMatchObject([
        {
          model: row.model,
          afterDispatch: false,
          requests: 1,
          input: 1000,
          output: 500,
          cacheRead: 300000,
          reasoning: 50,
          cost: 0.5,
        },
        { model: 'other', afterDispatch: true, requests: 1, cost: 0.75 },
      ])
      expect(since(3001)).toEqual([])
      expect(
        db.sessionTotals([{ ...target, window: { since: 3001 } }], { opencode: 'kettu' }).s1
          ?.segments,
      ).toMatchObject([{ cost: 99 }])
      expect(query().tokens?.total).toBe(301750 * 6)
      const touched = new Set<string | null>()
      db.write([{ ...row, key: 'late', input: 1010, at: 2000, cost: 0.5 }], null, (id) =>
        touched.add(id),
      )
      expect(touched).toEqual(new Set([JSON.stringify(['opencode', 'remote'])]))
      expect(query().tokens?.total).toBe(301750 * 6 + 10)
      db.removeLogs('opencode')
      expect(query().accountedBy).toBe('kettu')
      db.clearRecord()
      expect(query()).toBeUndefined()
    } finally {
      db.close()
    }
  })

  it('reprices old and new buckets in place without overriding reported costs', () => {
    const db = UsageDb.open(tempFile(), () => {})
    const row: UsageRow = {
      key: 'new-model',
      source: 'log',
      agentId: 'codex',
      sessionId: 's',
      project: '/repo',
      model: 'test-new-model',
      at: 1000,
      input: 1000,
      output: 0,
      reasoning: null,
      cacheRead: 0,
      cacheWrite: 0,
      cacheWrite1h: 0,
      turn: 0,
    }
    const totals = () => db.totals(0, 900000, { codex: 'log' })[0]!
    try {
      db.write([row, { ...row, key: 'reported', cost: 0.25 }])
      expect(totals().unpricedTokens).toBe(1000)
      db.setPrices({
        asOf: '2026-12-12',
        models: { [row.model]: { input: 0.001, output: 0, cacheRead: 0, cacheWrite: 0 } },
      })
      expect(totals().unpricedTokens).toBe(0)
      expect(totals().cost).toBeCloseTo(1.25)
      db.write([{ ...row, key: 'again' }])
      expect(totals().cost).toBeCloseTo(2.25)
    } finally {
      db.close()
    }
  })

  it('prices each log request before aggregation and restores the same history on reopen', () => {
    const file = tempFile()
    let db = UsageDb.open(file, () => {})
    const request: UsageRow = {
      key: 'codex:short',
      source: 'log',
      agentId: 'codex',
      sessionId: 's',
      project: '/repo',
      model: 'gpt-6.2-sol',
      at: 1000,
      input: 1000,
      cacheRead: 270000,
      cacheWrite: 1000,
      cacheWrite1h: 0,
      output: 1000,
      reasoning: null,
      turn: 0,
    }
    const long = { ...request, key: 'codex:long', cacheRead: 270001 }
    const sources = { codex: 'log' } as const
    const totals = () => db.totals(0, 900000, sources)[0]!
    try {
      db.write([request, long, { ...long, key: 'reported', cost: 0.07 }])
      const expected = 0.0415 + 0.0780002 + 0.07
      expect(totals().cost).toBeCloseTo(expected, 10)
      expect(totals().unpricedTokens).toBe(0)
      db.close()
      db = UsageDb.open(file, () => {})
      const summary = db.summary([0, 900000], 0, 900000, sources, undefined, {
        model: request.model,
      })
      for (const row of [...summary.days, ...summary.models, ...summary.projects]) {
        expect(row.cost).toBeCloseTo(expected, 10)
      }
      const bot = db.summary([0, 900000], 0, 900000, sources, undefined, {
        botId: 'owner',
        botSessions: [{ botId: 'owner', agentId: 'codex', sessionId: 's', role: 'main' }],
      })
      expect(bot.days[0]?.cost).toBeCloseTo(expected, 10)
      expect(bot.days[0]?.cacheSaved).toBeCloseTo(totals().cacheSaved, 10)
      expect(bot.models[0]?.requests).toBe(3)
      expect(totals().cacheSaved).toBeCloseTo((270000 + 270001 * 4) * 0.0000019, 10)
      db.write([{ ...long, cost: 0.08 }])
      expect(totals().cost).toBeCloseTo(0.0415 + 0.08 + 0.07, 10)
      db.removeLogs('codex')
      db.write([request])
      expect(totals().cost).toBeCloseTo(0.0415, 10)
    } finally {
      db.close()
    }
  })
})

describe('the usage database upgrade to version 4 and reported log costs', () => {
  it('migrates v3 tables cleanly and preserves existing bucket figures', () => {
    const file = tempFile()
    UsageDb.open(file, () => {}).close()
    const raw = new DatabaseSync(file)
    raw.exec(`
      DROP TABLE usage;
      DROP TABLE buckets;
      CREATE TABLE usage (
        key         TEXT PRIMARY KEY,
        source      TEXT NOT NULL,
        agent_id    TEXT NOT NULL,
        session_id  TEXT,
        project     TEXT,
        model       TEXT NOT NULL,
        at          INTEGER NOT NULL,
        input       INTEGER NOT NULL,
        output      INTEGER NOT NULL,
        reasoning   INTEGER,
        cache_read  INTEGER NOT NULL,
        cache_write INTEGER NOT NULL,
        cache_write_1h INTEGER NOT NULL,
        turn        INTEGER NOT NULL
      ) STRICT, WITHOUT ROWID;
      CREATE TABLE buckets (
        quarter     INTEGER NOT NULL,
        source      TEXT NOT NULL,
        agent_id    TEXT NOT NULL,
        model       TEXT NOT NULL,
        project     TEXT NOT NULL,
        rows        INTEGER NOT NULL,
        input       INTEGER NOT NULL,
        output      INTEGER NOT NULL,
        reasoning   INTEGER NOT NULL,
        cache_read  INTEGER NOT NULL,
        cache_write INTEGER NOT NULL,
        cache_write_1h INTEGER NOT NULL,
        turns       INTEGER NOT NULL,
        PRIMARY KEY (quarter, source, agent_id, model, project)
      ) STRICT, WITHOUT ROWID;
      INSERT INTO usage VALUES (
        'k1', 'log', 'claude-code', 's1', '/p', 'claude-opus-5-5', 900000,
        1000, 200, NULL, 500, 0, 0, 0
      );
      INSERT INTO buckets VALUES (
        1, 'log', 'claude-code', 'claude-opus-5-5', '/p', 1, 1000, 200, 0, 500, 0, 0, 0
      );
      PRAGMA user_version = 3;
    `)
    raw.close()

    const db = UsageDb.open(file, () => {})
    try {
      expect(db.status).toBe('ok')
      const [total] = db.totals(0, 1_800_000, { 'claude-code': 'log' })
      expect(total).toMatchObject({
        agentId: 'claude-code',
        requests: 1,
        input: 1000,
        output: 200,
        cacheRead: 500,
      })
      expect(total!.cost).not.toBeNull()
    } finally {
      db.close()
    }
  })

  it('uses confirmed log cost when present and falls back to price list or unpriced otherwise', () => {
    const file = tempFile()
    const db = UsageDb.open(file, () => {})
    try {
      const at = Date.parse('2026-11-20T10:00:00.000Z')
      db.write([
        // Unlisted model with confirmed cost from Pi log.
        {
          key: 'pi:priced-custom',
          source: 'log',
          agentId: 'pi',
          sessionId: 's1',
          project: '/repo',
          model: 'custom-unlisted-model',
          at,
          input: 1000,
          output: 200,
          reasoning: null,
          cacheRead: 0,
          cacheWrite: 0,
          cacheWrite1h: 0,
          turn: 0,
          cost: 0.042,
        },
        // Same model and quarter without log cost should count as unpriced tokens.
        {
          key: 'pi:unpriced-custom',
          source: 'log',
          agentId: 'pi',
          sessionId: 's1',
          project: '/repo',
          model: 'custom-unlisted-model',
          at,
          input: 500,
          output: 100,
          reasoning: null,
          cacheRead: 0,
          cacheWrite: 0,
          cacheWrite1h: 0,
          turn: 0,
          cost: null,
        },
      ])

      const [total] = db.totals(
        Date.parse('2026-11-20T00:00:00.000Z'),
        Date.parse('2026-11-21T00:00:00.000Z'),
        { pi: 'log' },
      )
      expect(total).toMatchObject({
        agentId: 'pi',
        requests: 2,
        input: 1500,
        output: 300,
        unpricedTokens: 600,
      })
      expect(total!.cost).toBeCloseTo(0.042, 10)
    } finally {
      db.close()
    }
  })
})

describe('UsageDb.sessionTurnUsage', () => {
  it('groups Tutti rows by turnEntryId with colon-containing IDs and ignores other sessions or logs', () => {
    const file = tempFile()
    const db = UsageDb.open(file, () => {})
    const at = Date.parse('2026-11-26T12:00:00.000Z')
    try {
      db.write([
        {
          key: 'ob:s1:e:4:claude-sonnet-4-6',
          source: 'kettu',
          agentId: 'claude-code',
          sessionId: 'acp-1',
          project: '/repo',
          model: 'claude-sonnet-4-6',
          at,
          input: 1000,
          output: 400,
          reasoning: null,
          cacheRead: 8000,
          cacheWrite: 1000,
          cacheWrite1h: 0,
          turn: 1,
        },
        {
          key: 'ob:s1:e:4:claude-haiku-4-5',
          source: 'kettu',
          agentId: 'claude-code',
          sessionId: 'acp-1',
          project: '/repo',
          model: 'claude-haiku-4-5',
          at,
          input: 200,
          output: 100,
          reasoning: null,
          cacheRead: 500,
          cacheWrite: 0,
          cacheWrite1h: 0,
          turn: 0,
        },
        {
          key: 'ob:s1:e:9:unknown-custom-model',
          source: 'kettu',
          agentId: 'claude-code',
          sessionId: 'acp-1',
          project: '/repo',
          model: 'unknown-custom-model',
          at: at + 1000,
          input: 600,
          output: 200,
          reasoning: null,
          cacheRead: 0,
          cacheWrite: 0,
          cacheWrite1h: 0,
          turn: 1,
        },
        // Different session with shared prefix must not bleed into s1.
        {
          key: 'ob:s10:e:4:claude-sonnet-4-6',
          source: 'kettu',
          agentId: 'claude-code',
          sessionId: 'acp-10',
          project: '/repo',
          model: 'claude-sonnet-4-6',
          at,
          input: 9999,
          output: 9999,
          reasoning: null,
          cacheRead: 0,
          cacheWrite: 0,
          cacheWrite1h: 0,
          turn: 1,
        },
        // Imported log rows must not be matched even if a key starts similarly.
        {
          key: 'claude:msg-1',
          source: 'log',
          agentId: 'claude-code',
          sessionId: 'acp-1',
          project: '/repo',
          model: 'claude-sonnet-4-6',
          at,
          input: 500,
          output: 100,
          reasoning: null,
          cacheRead: 0,
          cacheWrite: 0,
          cacheWrite1h: 0,
          turn: 0,
        },
      ])

      const byTurn = db.sessionTurnUsage('s1')
      expect(Object.keys(byTurn).sort()).toEqual(['e:4', 'e:9'])
      expect(byTurn['e:4']!.models).toHaveLength(2)
      expect(byTurn['e:4']!.models.map((m) => m.model)).toContain('claude-sonnet-4-6')
      expect(byTurn['e:4']!.models.map((m) => m.model)).toContain('claude-haiku-4-5')
      expect(byTurn['e:4']!.costUsd).toBeGreaterThan(0)
      expect(byTurn['e:9']!.costUsd).toBeNull()
      expect(byTurn['e:9']!.models).toEqual([
        {
          model: 'unknown-custom-model',
          input: 600,
          output: 200,
          cacheRead: 0,
          cacheWrite: 0,
          costUsd: null,
        },
      ])
    } finally {
      db.close()
    }
  })

  it('pushes optional turnEntryIds filtering into SQL primary-key range lookup without false prefix matches or double counting', async () => {
    const file = tempFile()
    const db = UsageDb.open(file, () => {})
    const at = Date.parse('2026-11-26T12:00:00.000Z')
    try {
      db.write([
        {
          key: 'ob:s1:e:4:claude-sonnet-4-6',
          source: 'kettu',
          agentId: 'claude-code',
          sessionId: 'acp-1',
          project: '/repo',
          model: 'claude-sonnet-4-6',
          at,
          input: 1000,
          output: 300,
          reasoning: null,
          cacheRead: 0,
          cacheWrite: 0,
          cacheWrite1h: 0,
          turn: 1,
        },
        {
          key: 'ob:s1:e:40:claude-sonnet-4-6',
          source: 'kettu',
          agentId: 'claude-code',
          sessionId: 'acp-1',
          project: '/repo',
          model: 'claude-sonnet-4-6',
          at: at + 1000,
          input: 2000,
          output: 500,
          reasoning: null,
          cacheRead: 0,
          cacheWrite: 0,
          cacheWrite1h: 0,
          turn: 1,
        },
        // 含更长冒号后缀的 turnEntryId，用于验证不会误匹配 e:4。
        {
          key: 'ob:s1:e:4:sub:claude-sonnet-4-6',
          source: 'kettu',
          agentId: 'claude-code',
          sessionId: 'acp-1',
          project: '/repo',
          model: 'claude-sonnet-4-6',
          at: at + 2000,
          input: 3000,
          output: 600,
          reasoning: null,
          cacheRead: 0,
          cacheWrite: 0,
          cacheWrite1h: 0,
          turn: 1,
        },
        // 含冒号模型名与空模型名边界测试。
        {
          key: 'ob:s1:e:9:ollama:llama3',
          source: 'kettu',
          agentId: 'claude-code',
          sessionId: 'acp-1',
          project: '/repo',
          model: 'ollama:llama3',
          at: at + 3000,
          input: 400,
          output: 100,
          reasoning: null,
          cacheRead: 0,
          cacheWrite: 0,
          cacheWrite1h: 0,
          turn: 1,
        },
        {
          key: 'ob:s1:e:10:',
          source: 'kettu',
          agentId: 'claude-code',
          sessionId: 'acp-1',
          project: '/repo',
          model: '',
          at: at + 4000,
          input: 50,
          output: 25,
          reasoning: null,
          cacheRead: 0,
          cacheWrite: 0,
          cacheWrite1h: 0,
          turn: 1,
        },
      ])

      // 传重复 ID 不得重复叠加 token，且只命中精准匹配的 turn。
      const subset = db.sessionTurnUsage('s1', ['e:4', 'e:4', 'e:9', 'e:10'])
      expect(Object.keys(subset).sort()).toEqual(['e:10', 'e:4', 'e:9'])
      expect(subset['e:4']!.models[0]!.input).toBe(1000)
      expect(subset['e:9']!.models[0]!.model).toBe('ollama:llama3')
      expect(subset['e:10']!.models[0]!.model).toBe('')
      expect(db.sessionTurnUsage('s1', [])).toEqual({})
      expect(db.sessionTurnUsage('s1', ['not-exist'])).toEqual({})
      expect(Object.keys(db.sessionTurnUsage('s1')).sort()).toEqual([
        'e:10',
        'e:4',
        'e:40',
        'e:4:sub',
        'e:9',
      ])
    } finally {
      db.close()
    }

    // 验证 SQL 查询计划走 WITHOUT ROWID 主键范围索引（SEARCH u USING PRIMARY KEY），不被 usage_by_agent 干扰。
    const raw = new DatabaseSync(file)
    try {
      const plan = raw
        .prepare(
          `EXPLAIN QUERY PLAN
           SELECT u.key, u.model, u.input
           FROM json_each(?) AS t
           CROSS JOIN usage AS u
           WHERE u.key >= ? || t.value || ':'
             AND u.key < ? || t.value || ';'
             AND +u.source = 'kettu'`,
        )
        .all('["e:4"]', 'ob:s1:', 'ob:s1:')
        .map((row) => String(row.detail))
      expect(plan.some((line) => line.includes('SEARCH u USING PRIMARY KEY'))).toBe(true)
    } finally {
      raw.close()
    }

    // 验证 UsageStore 经由 worker 协议端到端透传 turnEntryIds。
    const store = new UsageStore({
      file,
      createWorker: (f) => inUsageWorker(f),
      log: () => {},
      onChanged: () => {},
      onProgress: () => {},
      onStatus: () => {},
    })
    try {
      await store.ready
      const viaWorker = await store.sessionTotals(
        [{ id: 's1', agentId: 'codex', acpSessionId: null }],
        {},
      )
      expect(viaWorker.s1?.accountedBy).toBe('kettu')
      expect(viaWorker.s1?.tokens?.total).toBeGreaterThan(0)
      const viaStore = await store.sessionTurnUsage('s1', ['e:4', 'e:9'])
      expect(Object.keys(viaStore).sort()).toEqual(['e:4', 'e:9'])
      expect(viaStore['e:4']!.models[0]!.input).toBe(1000)
      expect(await store.sessionTurnUsage('s1', [])).toEqual({})
    } finally {
      await store.close()
    }
  })
})

describe('placeholder model overwrite and usage.db v5 migration', () => {
  const baseRow = (overrides: Partial<UsageRow> = {}): UsageRow => ({
    key: 'antigravity:sess-1:10',
    source: 'log',
    agentId: 'antigravity',
    sessionId: 'sess-1',
    project: '/repo',
    model: 'model_placeholder_m532',
    at: Date.parse('2026-11-28T10:00:00.000Z'),
    input: 1000,
    output: 500,
    reasoning: null,
    cacheRead: 4000,
    cacheWrite: 0,
    cacheWrite1h: 0,
    turn: 0,
    cost: null,
    ...overrides,
  })

  it('keepsNewer allows resolved models to replace stale model_placeholder_* rows without downgrading', () => {
    const placeholder = baseRow({ model: 'model_placeholder_m532' })
    const resolved = baseRow({ model: 'gemini-4-neon' })
    const empty = baseRow({ model: '' })

    expect(keepsNewer(placeholder, resolved)).toBe(true)
    expect(keepsNewer(resolved, placeholder)).toBe(false)
    expect(keepsNewer(placeholder, empty)).toBe(false)
    expect(keepsNewer(placeholder, baseRow({ model: 'model_placeholder_m532' }))).toBe(false)
    expect(keepsNewer(empty, placeholder)).toBe(false)
    expect(keepsNewer(empty, resolved)).toBe(true)
  })

  it('replaces a stored model_placeholder_* row in UsageDb.write and drops its stale bucket', () => {
    const file = tempFile()
    const db = UsageDb.open(file, () => {})
    const at = Date.parse('2026-11-28T10:00:00.000Z')
    try {
      expect(db.write([baseRow({ model: 'model_placeholder_m532', at })])).toBe(1)
      expect(db.write([baseRow({ model: 'gemini-4-neon', at })])).toBe(1)

      const summary = db.summary(
        [Date.parse('2026-11-28T00:00:00.000Z'), Date.parse('2026-11-29T00:00:00.000Z')],
        Date.parse('2026-11-28T00:00:00.000Z'),
        Date.parse('2026-11-29T00:00:00.000Z'),
        { antigravity: 'log' },
      )
      expect(summary.models.map((m) => m.model)).toEqual(['gemini-4-neon'])
      expect(summary.models[0]).toMatchObject({
        input: 1000,
        output: 500,
        cacheRead: 4000,
        requests: 1,
      })
    } finally {
      db.close()
    }
  })

  it('migrates v4 historical model_placeholder_* rows, rebuilds buckets, and resets antigravity cursors', () => {
    const file = tempFile()
    UsageDb.open(file, () => {}).close()
    const at = Date.parse('2026-11-28T10:00:00.000Z')
    const quarter = Math.floor(at / 900_000)

    const raw = new DatabaseSync(file)
    try {
      raw.exec(`
        DELETE FROM usage;
        DELETE FROM buckets;
        DELETE FROM cursors;
        PRAGMA user_version = 4;
      `)
      const insUsage = raw.prepare(`
        INSERT INTO usage (key, source, agent_id, session_id, project, model, at, input, output,
          reasoning, cache_read, cache_write, cache_write_1h, turn, cost)
        VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, NULL, ?, 0, 0, 0, NULL)
      `)
      const insBucket = raw.prepare(`
        INSERT INTO buckets (quarter, source, agent_id, model, project, reported, rows, input,
          output, reasoning, cache_read, cache_write, cache_write_1h, turns, cost)
        VALUES (?, ?, ?, ?, ?, 0, 1, ?, ?, 0, ?, 0, 0, 0, 0)
      `)

      // Known static placeholder M532 -> gemini-4-neon
      insUsage.run(
        'antigravity:s1:1',
        'log',
        'antigravity',
        's1',
        '/repo',
        'model_placeholder_m532',
        at,
        1000,
        300,
        2000,
      )
      insBucket.run(
        quarter,
        'log',
        'antigravity',
        'model_placeholder_m532',
        '/repo',
        1000,
        300,
        2000,
      )
      // Known static placeholder M525 -> gemini-4-hydrogen
      insUsage.run(
        'antigravity:s2:1',
        'log',
        'antigravity',
        's2',
        '/repo',
        'model_placeholder_m525',
        at,
        600,
        150,
        1000,
      )
      insBucket.run(
        quarter,
        'log',
        'antigravity',
        'model_placeholder_m525',
        '/repo',
        600,
        150,
        1000,
      )
      // Unknown placeholder M999 in session s3 with an already-resolved neighbor gemini-5-krypton
      insUsage.run(
        'antigravity:s3:1',
        'log',
        'antigravity',
        's3',
        '/repo',
        'gemini-5-krypton',
        at,
        900,
        200,
        3000,
      )
      insBucket.run(quarter, 'log', 'antigravity', 'gemini-5-krypton', '/repo', 900, 200, 3000)
      insUsage.run(
        'antigravity:s3:2',
        'log',
        'antigravity',
        's3',
        '/repo',
        'model_placeholder_m999',
        at + 1000,
        400,
        100,
        500,
      )
      insBucket.run(quarter, 'log', 'antigravity', 'model_placeholder_m999', '/repo', 400, 100, 500)
      // Unknown placeholder M998 in session s1 inherits from s1:1 after pass 1 resolves M532 -> gemini-4-neon
      insUsage.run(
        'antigravity:s1:2',
        'log',
        'antigravity',
        's1',
        '/repo',
        'model_placeholder_m998',
        at + 2000,
        200,
        50,
        400,
      )
      insBucket.run(quarter, 'log', 'antigravity', 'model_placeholder_m998', '/repo', 200, 50, 400)

      const insCursor = raw.prepare(`
        INSERT INTO cursors (id, agent_id, size, mtime_ns, offset, tail, state, seen_at)
        VALUES (?, ?, 100, 1000, 100, NULL, NULL, 1000)
      `)
      insCursor.run('/path/to/s1.db', 'antigravity')
      insCursor.run('/path/to/claude.jsonl', 'claude-code')
    } finally {
      raw.close()
    }

    const db = UsageDb.open(file, () => {})
    try {
      expect(db.status).toBe('ok')
      expect(db.cursor('/path/to/s1.db')).toBeNull()
      expect(db.cursor('/path/to/claude.jsonl')).not.toBeNull()

      const summary = db.summary(
        [Date.parse('2026-11-28T00:00:00.000Z'), Date.parse('2026-11-29T00:00:00.000Z')],
        Date.parse('2026-11-28T00:00:00.000Z'),
        Date.parse('2026-11-29T00:00:00.000Z'),
        { antigravity: 'log' },
      )
      const byModel = new Map(summary.models.map((m) => [m.model, m]))
      expect([...byModel.keys()].sort()).toEqual([
        'gemini-4-hydrogen',
        'gemini-4-neon',
        'gemini-5-krypton',
      ])
      expect(byModel.get('gemini-4-neon')).toMatchObject({
        input: 1200,
        output: 350,
        cacheRead: 2400,
        requests: 2,
      })
      expect(byModel.get('gemini-4-hydrogen')).toMatchObject({
        input: 600,
        output: 150,
        requests: 1,
      })
      expect(byModel.get('gemini-5-krypton')).toMatchObject({
        input: 1300,
        output: 300,
        cacheRead: 3500,
        requests: 2,
      })
    } finally {
      db.close()
    }
  })
})

describe('UsageDb.summary drill-down filters', () => {
  it('isolates bot charts, price buckets and session pages across sources and dates', () => {
    const file = tempFile()
    const db = UsageDb.open(file, () => {})
    const day = 86400000
    const owners = [
      { agentId: 'codex', sessionId: 'a', botId: 'one', role: 'main' },
      { agentId: 'codex', sessionId: 'b', botId: 'one', role: 'work' },
      { agentId: 'codex', sessionId: 'c', botId: 'two', role: 'main' },
    ] as const
    const clock = { from: 0, to: day * 2, zones: [{ from: 0, offset: 0 }] }
    const starts = [0, day, day * 2]
    const sources = { codex: 'log', 'claude-code': 'log' } as const
    const base = {
      source: 'log',
      agentId: 'codex',
      sessionId: 'a',
      model: 'gpt-5.4',
      project: '/x',
      at: 3600000,
      input: 42,
      output: 8,
      cacheRead: 4,
      cacheWrite: 0,
      cacheWrite1h: 0,
      reasoning: null,
      turn: 0,
    } as const
    try {
      db.write([
        { ...base, key: '1', cost: 1 },
        { ...base, key: '2', cost: 2, at: day + 7200000 },
        { ...base, key: '3', sessionId: 'b', project: '/y', model: 'other', cost: 3 },
        { ...base, key: '4', sessionId: 'c', cost: 10 },
        { ...base, key: '5', sessionId: 'plain', input: 300000, cost: 11 },
        { ...base, key: '6', agentId: 'claude-code', cost: 12 },
        { ...base, key: '7', source: 'kettu', cost: 13, turn: 1 },
      ])
      const filter = { botSessions: owners, botId: 'one' }
      const result = db.summary(starts, 0, 2 * day, sources, clock, filter)
      expect(result.days.map((r) => [r.day, r.requests, r.cost])).toEqual([
        [0, 2, 4],
        [1, 1, 2],
      ])
      expect(result.clock.map((r) => [r.hour, r.cost])).toEqual([
        [1, 4],
        [2, 2],
      ])
      expect(result.models.map((r) => r.model).sort()).toEqual(['gpt-5.4', 'other'])
      expect(result.projects.map((r) => r.project).sort()).toEqual(['/x', '/y'])
      expect(
        db.summary(starts, day, 2 * day, sources, clock, {
          ...filter,
          projects: ['/x'],
          model: 'gpt-5.4',
        }).models[0],
      ).toMatchObject({ requests: 1, cost: 2 })
      expect(
        db.summary([], 0, 2 * day, sources, undefined, { ...filter, sessions: { offset: 1 } })
          .sessions,
      ).toMatchObject({ more: false, rows: [{ acpSessionId: 'b', botRole: 'work', cost: 3 }] })
      expect(
        db.summary([], 0, 2 * day, { codex: 'kettu' }, undefined, filter).models[0],
      ).toMatchObject({ turns: 1, cost: 13 })
      expect(
        db
          .summary([], 0, 2 * day, sources, undefined, { botSessions: owners, byBot: true })
          .bots?.map((b) => [b.botId, b.cost]),
      ).toEqual([
        ['one', 6],
        ['two', 10],
      ])
      expect(
        db.summary(starts, 0, 2 * day, sources, clock, { ...filter, botSessions: [] }).days,
      ).toEqual([])
      expect(
        db.summary([], 0, 2 * day, sources).models.reduce((sum, m) => sum + m.requests, 0),
      ).toBe(6)
    } finally {
      db.close()
    }
  })

  it('filters days, clock, models and projects by model, project list, and empty values', () => {
    const file = tempFile()
    const db = UsageDb.open(file, () => {})
    const day0 = Date.parse('2026-12-01T00:00:00.000Z')
    const day1 = Date.parse('2026-12-02T00:00:00.000Z')
    const day2 = Date.parse('2026-12-03T00:00:00.000Z')
    try {
      db.write([
        {
          key: 'r1',
          source: 'kettu',
          agentId: 'claude-code',
          sessionId: 's1',
          project: '/work/alpha',
          model: 'claude-opus-4-6',
          at: day0 + 2 * 3_600_000,
          input: 1000,
          output: 200,
          reasoning: null,
          cacheRead: 0,
          cacheWrite: 0,
          cacheWrite1h: 0,
          turn: 1,
        },
        {
          key: 'r2',
          source: 'kettu',
          agentId: 'codex',
          sessionId: 's2',
          project: '/work/alpha-wt',
          model: 'gpt-5.4',
          at: day1 + 5 * 3_600_000,
          input: 400,
          output: 100,
          reasoning: null,
          cacheRead: 0,
          cacheWrite: 0,
          cacheWrite1h: 0,
          turn: 1,
        },
        {
          key: 'r3',
          source: 'kettu',
          agentId: 'claude-code',
          sessionId: 's3',
          project: null,
          model: '',
          at: day1 + 9 * 3_600_000,
          input: 300,
          output: 50,
          reasoning: null,
          cacheRead: 0,
          cacheWrite: 0,
          cacheWrite1h: 0,
          turn: 1,
        },
      ])

      expect(db.projects().sort()).toEqual(['', '/work/alpha', '/work/alpha-wt'])

      const sources = { 'claude-code': 'kettu', codex: 'kettu' } as const
      const clock = { from: day0, to: day2, zones: [{ from: day0, offset: 0 }] }

      const byModel = db.summary([day0, day1, day2], day0, day2, sources, clock, {
        model: 'claude-opus-4-6',
      })
      expect(byModel.days).toHaveLength(1)
      expect(byModel.days[0]).toMatchObject({ day: 0, agentId: 'claude-code', input: 1000 })
      expect(byModel.clock).toHaveLength(1)
      expect(byModel.clock[0]).toMatchObject({ hour: 2, agentId: 'claude-code', input: 1000 })
      expect(byModel.models.map((m) => m.model)).toEqual(['claude-opus-4-6'])
      expect(byModel.projects.map((p) => p.project)).toEqual(['/work/alpha'])

      const byProjects = db.summary([day0, day1, day2], day0, day2, sources, clock, {
        projects: ['/work/alpha', '/work/alpha-wt'],
      })
      expect(byProjects.sessions).toBeUndefined()
      const drill = db.summary([], day0, day2, sources, undefined, {
        projects: ['/work/alpha', '/work/alpha-wt'],
        sessions: { offset: 0, agentId: 'codex' },
      })
      expect(drill.sessions).toMatchObject({
        more: false,
        rows: [
          {
            agentId: 'codex',
            acpSessionId: 's2',
            requests: 1,
            turns: 1,
            project: '/work/alpha-wt',
            input: 400,
            output: 100,
            reasoning: null,
          },
        ],
      })
      expect(
        db.summary([], day0, day1, sources, undefined, {
          model: 'gpt-5.4',
          sessions: { offset: 0 },
        }).sessions?.rows,
      ).toEqual([])
      expect(
        db.summary([], day0, day2, { 'claude-code': 'log' }, undefined, { sessions: { offset: 0 } })
          .sessions?.rows,
      ).toEqual([])
      expect(
        db.summary([], day0, day2, sources, undefined, { sessions: { offset: 2 } }).sessions?.rows,
      ).toHaveLength(1)
      expect(byProjects.days).toHaveLength(2)
      expect(byProjects.models.map((m) => m.model).sort()).toEqual(['claude-opus-4-6', 'gpt-5.4'])

      const byUnknownAndNoProject = db.summary([day0, day1, day2], day0, day2, sources, clock, {
        model: '',
        projects: [''],
      })
      expect(byUnknownAndNoProject.days).toHaveLength(1)
      expect(byUnknownAndNoProject.days[0]).toMatchObject({ day: 1, input: 300 })
      expect(byUnknownAndNoProject.clock[0]).toMatchObject({ hour: 9, input: 300 })
      expect(byUnknownAndNoProject.projects).toHaveLength(1)
      expect(byUnknownAndNoProject.projects[0]?.project).toBeNull()

      const empty = db.summary([day0, day1, day2], day0, day2, sources, clock, {
        projects: [],
      })
      expect(empty.days).toEqual([])
      expect(empty.clock).toEqual([])
      expect(empty.models).toEqual([])
      expect(empty.projects).toEqual([])
    } finally {
      db.close()
    }
  })

  it('normalizes clockBuckets and filteredClockBuckets hours into 0..23 for at <= 0 and negative UTC offsets (#8319)', () => {
    const file = tempFile()
    const db = UsageDb.open(file, () => {})
    const dayMs = 86_400_000
    try {
      db.write([
        // at = 0 (quarter 0): 1970-01-01T00:00Z -> UTC-5 is hour 19, UTC-3:30 is hour 20, UTC-12 is hour 12
        {
          key: 'neg:zero',
          source: 'log',
          agentId: 'opencode',
          sessionId: 's1',
          project: '/work/a',
          model: 'claude-sonnet-4-6',
          at: 0,
          input: 100,
          output: 10,
          reasoning: null,
          cacheRead: 0,
          cacheWrite: 0,
          cacheWrite1h: 0,
          turn: 0,
        },
        // Same UTC hour on next day (quarter 96): must merge into hour 19 under UTC-5 instead of splitting from -5
        {
          key: 'neg:next-day',
          source: 'log',
          agentId: 'opencode',
          sessionId: 's2',
          project: '/work/a',
          model: 'claude-sonnet-4-6',
          at: dayMs,
          input: 200,
          output: 20,
          reasoning: null,
          cacheRead: 0,
          cacheWrite: 0,
          cacheWrite1h: 0,
          turn: 0,
        },
        // Positive at with quarter + offsetQuarters < 0 (quarter 2, 00:30Z -> UTC-5 is hour 19)
        {
          key: 'neg:small-pos',
          source: 'log',
          agentId: 'opencode',
          sessionId: 's3',
          project: '/work/b',
          model: 'gpt-5.4',
          at: 1_800_000,
          input: 50,
          output: 5,
          reasoning: null,
          cacheRead: 0,
          cacheWrite: 0,
          cacheWrite1h: 0,
          turn: 0,
        },
        // Negative timestamp just before epoch (quarter -1): UTC is hour 23, UTC-5 is hour 18, UTC+1 is hour 0
        {
          key: 'neg:before-epoch',
          source: 'log',
          agentId: 'opencode',
          sessionId: 's4',
          project: '/work/a',
          model: 'claude-sonnet-4-6',
          at: -1,
          input: 70,
          output: 7,
          reasoning: null,
          cacheRead: 0,
          cacheWrite: 0,
          cacheWrite1h: 0,
          turn: 0,
        },
        // Exact negative multiple of 96 quarters (quarter -96): UTC is hour 0, UTC-5 is hour 19
        {
          key: 'neg:exact-day-before',
          source: 'log',
          agentId: 'opencode',
          sessionId: 's5',
          project: '/work/b',
          model: 'gpt-5.4',
          at: -dayMs,
          input: 30,
          output: 3,
          reasoning: null,
          cacheRead: 0,
          cacheWrite: 0,
          cacheWrite1h: 0,
          turn: 0,
        },
      ])

      const sources = { opencode: 'log' } as const
      const from = -dayMs
      const to = 2 * dayMs

      // UTC-5 (offset = -300 min = -20 quarters): unfiltered clockBuckets
      const utcMinus5 = db.summary([from, to], from, to, sources, {
        from,
        to,
        zones: [{ from, offset: -300 }],
      })
      const byHourMinus5 = new Map(utcMinus5.clock.map((row) => [row.hour, row]))
      expect([...byHourMinus5.keys()].sort((a, b) => a - b)).toEqual([18, 19])
      expect(byHourMinus5.get(18)).toMatchObject({ hour: 18, input: 70, requests: 1 })
      // quarter 0 (100) + quarter 96 (200) + quarter 2 (50) + quarter -96 (30) = 380
      expect(byHourMinus5.get(19)).toMatchObject({ hour: 19, input: 380, requests: 4 })

      // UTC-5 with drill-down filter: filteredClockBuckets
      const utcMinus5Filtered = db.summary(
        [from, to],
        from,
        to,
        sources,
        { from, to, zones: [{ from, offset: -300 }] },
        { model: 'claude-sonnet-4-6', projects: ['/work/a'] },
      )
      const byHourFiltered = new Map(utcMinus5Filtered.clock.map((row) => [row.hour, row]))
      expect([...byHourFiltered.keys()].sort((a, b) => a - b)).toEqual([18, 19])
      expect(byHourFiltered.get(18)).toMatchObject({ hour: 18, input: 70, requests: 1 })
      expect(byHourFiltered.get(19)).toMatchObject({ hour: 19, input: 300, requests: 2 })

      // Half-hour negative offset UTC-3:30 (offset = -210 min = -14 quarters) on at = 0 only
      const utcMinus330 = db.summary([0, 900_000], 0, 900_000, sources, {
        from: 0,
        to: 900_000,
        zones: [{ from: 0, offset: -210 }],
      })
      expect(utcMinus330.clock).toHaveLength(1)
      expect(utcMinus330.clock[0]).toMatchObject({ hour: 20, input: 100 })

      // UTC-12 (offset = -720 min = -48 quarters) on at = 0 with filteredClockBuckets
      const utcMinus12 = db.summary(
        [0, 900_000],
        0,
        900_000,
        sources,
        { from: 0, to: 900_000, zones: [{ from: 0, offset: -720 }] },
        { model: 'claude-sonnet-4-6' },
      )
      expect(utcMinus12.clock).toHaveLength(1)
      expect(utcMinus12.clock[0]).toMatchObject({ hour: 12, input: 100 })

      // Negative timestamps under UTC (0) and UTC+1 (+60 min)
      const utcZero = db.summary([from, 0], from, 0, sources, {
        from,
        to: 0,
        zones: [{ from, offset: 0 }],
      })
      expect(
        utcZero.clock
          .map((row) => ({ hour: row.hour, input: row.input }))
          .sort((a, b) => a.hour - b.hour),
      ).toEqual([
        { hour: 0, input: 30 },
        { hour: 23, input: 70 },
      ])

      const utcPlus1 = db.summary([-900_000, 0], -900_000, 0, sources, {
        from: -900_000,
        to: 0,
        zones: [{ from: -900_000, offset: 60 }],
      })
      expect(utcPlus1.clock).toHaveLength(1)
      expect(utcPlus1.clock[0]).toMatchObject({ hour: 0, input: 70 })
    } finally {
      db.close()
    }
  })
})

describe('Antigravity 多账号用量去重与 v6 迁移 (#4228)', () => {
  it('v5 升级到 v6 时原地纠正错归主账号的附加账号 log 行并重建 buckets，且重置游标', () => {
    const file = tempFile()
    UsageDb.open(file, () => {}).close()
    const raw = new DatabaseSync(file)
    try {
      const at = Date.UTC(2026, 11, 6, 2, 0, 0)
      const quarter = Math.floor(at / 900_000)
      const insertUsage = raw.prepare(
        `INSERT INTO usage (key, source, agent_id, session_id, project, model, at, input, output,
          reasoning, cache_read, cache_write, cache_write_1h, turn, cost)
        VALUES (?, ?, ?, ?, '/repo', 'gemini-4-neon', ?, ?, 100, NULL, 500, 0, 0, ?, NULL)`,
      )
      const insertBucket = raw.prepare(
        `INSERT INTO buckets (quarter, source, agent_id, model, project, reported, rows, input, output,
          reasoning, cache_read, cache_write, cache_write_1h, turns, cost)
        VALUES (?, ?, ?, 'gemini-4-neon', '/repo', 0, 1, ?, 100, 0, 500, 0, 0, ?, 0)`,
      )
      // 1. 附加账号会话：旧版同时写入主账号 log 与附加账号 kettu。
      insertUsage.run('antigravity:sess-extra:1', 'log', 'antigravity', 'sess-extra', at, 2_000, 0)
      insertUsage.run(
        'ob:k1:e1:gemini-4-neon',
        'kettu',
        'antigravity~work',
        'sess-extra',
        at,
        2_000,
        1,
      )
      // 2. 主账号自有会话：仅在主账号 log 中存在，迁移后应完整保留在主账号下。
      insertUsage.run('antigravity:sess-main:1', 'log', 'antigravity', 'sess-main', at, 1_000, 0)
      insertBucket.run(quarter, 'log', 'antigravity', 3_000, 0)
      insertBucket.run(quarter, 'kettu', 'antigravity~work', 2_000, 1)
      raw
        .prepare(
          'INSERT INTO cursors (id, agent_id, size, mtime_ns, offset, tail, state, seen_at) VALUES (?, ?, 10, 10, 10, NULL, NULL, 10)',
        )
        .run('/tmp/sess-extra.db', 'antigravity')
      raw.exec('PRAGMA user_version = 5')
    } finally {
      raw.close()
    }

    const db = UsageDb.open(file, () => {})
    try {
      expect(db.status).toBe('ok')
      const totals = db.totals(0, Date.UTC(2026, 11, 7), {
        antigravity: 'log',
        'antigravity~work': 'log',
      })
      const byAgent = Object.fromEntries(totals.map((t) => [t.agentId, t]))
      expect(byAgent.antigravity?.input).toBe(1_000)
      expect(byAgent['antigravity~work']?.input).toBe(2_000)
      expect(db.cursor('/tmp/sess-extra.db')).toBeNull()
    } finally {
      db.close()
    }
  })

  it('UsageDb.write 在 log 行 agentId 变更时搬迁 buckets，且 UsageManager 对附加账号选用 log 源杜绝双倍统计', async () => {
    const file = tempFile()
    const at = Date.UTC(2026, 11, 6, 4, 0, 0)
    const fakeReader: LogReader = {
      agentId: 'antigravity',
      locations: () => [],
      async scan(context) {
        context.commit(
          [
            {
              key: 'antigravity:extra-1:1',
              source: 'log',
              agentId: 'antigravity~work',
              sessionId: 'extra-1',
              project: '/repo',
              model: 'gemini-4-neon',
              at,
              input: 4_000,
              output: 300,
              reasoning: null,
              cacheRead: 1_000,
              cacheWrite: 0,
              cacheWrite1h: 0,
              turn: 0,
            },
          ],
          {
            id: '/extra/extra-1.db',
            agentId: 'antigravity~work',
            size: 100,
            mtimeNs: 100n,
            offset: 100,
            tail: null,
            state: null,
          },
        )
        return true
      },
    }

    // 验证 write() 纠正旧 agentId 时同步迁移 buckets。
    const directDb = UsageDb.open(file, () => {})
    try {
      directDb.write([
        {
          key: 'antigravity:extra-1:1',
          source: 'log',
          agentId: 'antigravity',
          sessionId: 'extra-1',
          project: '/repo',
          model: 'gemini-4-neon',
          at,
          input: 4_000,
          output: 300,
          reasoning: null,
          cacheRead: 1_000,
          cacheWrite: 0,
          cacheWrite1h: 0,
          turn: 0,
        },
        {
          key: 'ob:s1:e1:gemini-4-neon',
          source: 'kettu',
          agentId: 'antigravity~work',
          sessionId: 'extra-1',
          project: '/repo',
          model: 'gemini-4-neon',
          at,
          input: 4_000,
          output: 300,
          reasoning: null,
          cacheRead: 1_000,
          cacheWrite: 0,
          cacheWrite1h: 0,
          turn: 1,
        },
      ])
    } finally {
      directDb.close()
    }

    const store = new UsageStore({
      file,
      createWorker: (dbFile) => inUsageWorker(dbFile, [fakeReader]),
      log: () => {},
      onChanged: () => {},
      onProgress: () => {},
      onStatus: () => {},
    })
    const manager = new UsageManager({
      store,
      readers: [fakeReader],
      fromComputer: true,
      platform: 'darwin',
      home: '/home/u',
      env: async () => ({}),
      isScratch: () => false,
      log: () => {},
      changed: () => {},
      status: () => {},
    })
    try {
      await store.ready
      await manager.sync()
      expect(manager.sources('computer')).toMatchObject({
        antigravity: 'log',
        'antigravity~work': 'log',
      })
      const dayStart = Date.UTC(2026, 11, 6, 0, 0, 0)
      const dayEnd = Date.UTC(2026, 11, 7, 0, 0, 0)
      const summary = await manager.summary([dayStart, dayEnd], dayStart, dayEnd, 'computer')
      // 仅统计附加账号 1 次（4000 input），主账号不重复计入。
      expect(summary.days).toHaveLength(1)
      expect(summary.days[0]).toMatchObject({
        agentId: 'antigravity~work',
        input: 4_000,
        output: 300,
        cacheRead: 1_000,
      })

      // reimport 主账号应一并清除 antigravity~* 的 log 记录后重扫。
      await manager.reimport('antigravity')
      expect(manager.sources('computer')['antigravity~work']).toBe('log')
    } finally {
      await manager.close()
    }
  })

  it('upgrades a v7 (v0.1.57) gateway schema cleanly to v8 while restoring deduped log/kettu buckets', () => {
    const file = tempFile()
    mkdirSync(path.dirname(file), { recursive: true })
    const at = Date.UTC(2026, 11, 7, 10, 0, 0)
    const quarter = Math.floor(at / 900_000)

    const raw = new DatabaseSync(file)
    try {
      raw.exec(`
        CREATE TABLE usage (
          key             TEXT PRIMARY KEY,
          source          TEXT NOT NULL,
          agent_id        TEXT NOT NULL,
          provider        TEXT NOT NULL DEFAULT '',
          response_id     TEXT,
          matched_gateway TEXT,
          session_id      TEXT,
          project         TEXT,
          model           TEXT NOT NULL,
          at              INTEGER NOT NULL,
          input           INTEGER NOT NULL,
          output          INTEGER NOT NULL,
          reasoning       INTEGER,
          cache_read      INTEGER NOT NULL,
          cache_write     INTEGER NOT NULL,
          cache_write_1h  INTEGER NOT NULL,
          turn            INTEGER NOT NULL,
          cost            REAL
        ) STRICT, WITHOUT ROWID;
        CREATE INDEX usage_by_agent ON usage (source, agent_id);
        CREATE INDEX usage_by_response_id ON usage (response_id) WHERE response_id IS NOT NULL;
        CREATE INDEX usage_by_dedup ON usage (source, agent_id, at) WHERE matched_gateway IS NULL;
        CREATE TABLE buckets (
          quarter        INTEGER NOT NULL,
          source         TEXT NOT NULL,
          agent_id       TEXT NOT NULL,
          provider       TEXT NOT NULL DEFAULT '',
          model          TEXT NOT NULL,
          project        TEXT NOT NULL,
          reported       INTEGER NOT NULL DEFAULT 0,
          rows           INTEGER NOT NULL,
          input          INTEGER NOT NULL,
          output         INTEGER NOT NULL,
          reasoning      INTEGER NOT NULL,
          cache_read     INTEGER NOT NULL,
          cache_write    INTEGER NOT NULL,
          cache_write_1h INTEGER NOT NULL,
          turns          INTEGER NOT NULL,
          cost           REAL NOT NULL DEFAULT 0,
          PRIMARY KEY (quarter, source, agent_id, provider, model, project, reported)
        ) STRICT, WITHOUT ROWID;
        CREATE TABLE cursors (
          id        TEXT PRIMARY KEY,
          agent_id  TEXT NOT NULL,
          size      INTEGER NOT NULL,
          mtime_ns  INTEGER NOT NULL,
          offset    INTEGER NOT NULL,
          tail      INTEGER,
          state     TEXT,
          seen_at   INTEGER NOT NULL
        ) STRICT;
        CREATE INDEX cursors_by_agent ON cursors (agent_id);
        CREATE TABLE gateway_requests (
          id TEXT PRIMARY KEY,
          start INTEGER NOT NULL
        ) STRICT, WITHOUT ROWID;
      `)
      raw
        .prepare(
          `INSERT INTO usage (key, source, agent_id, provider, response_id, matched_gateway, session_id, project, model, at, input, output, reasoning, cache_read, cache_write, cache_write_1h, turn, cost)
           VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`,
        )
        .run(
          'claude:msg_1',
          'log',
          'claude-code',
          'openrouter',
          'msg_1',
          'gw_1',
          's1',
          '/repo',
          'claude-sonnet-4-6',
          at,
          1_200,
          300,
          null,
          400,
          0,
          0,
          1,
          null,
        )
      raw
        .prepare(
          `INSERT INTO usage (key, source, agent_id, provider, response_id, matched_gateway, session_id, project, model, at, input, output, reasoning, cache_read, cache_write, cache_write_1h, turn, cost)
           VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`,
        )
        .run(
          'gw:gw_1',
          'gateway',
          'claude-code',
          'openrouter',
          'msg_1',
          null,
          's1',
          '/repo',
          'claude-sonnet-4-6',
          at,
          1_200,
          300,
          null,
          400,
          0,
          0,
          1,
          null,
        )
      // Simulate v7 state where the gateway bucket replaced the deduped log bucket.
      raw
        .prepare(
          `INSERT INTO buckets (quarter, source, agent_id, provider, model, project, reported, rows, input, output, reasoning, cache_read, cache_write, cache_write_1h, turns, cost)
           VALUES (?, 'gateway', 'claude-code', 'openrouter', 'claude-sonnet-4-6', '/repo', 0, 1, 1200, 300, 0, 400, 0, 0, 1, 0)`,
        )
        .run(quarter)
      raw.prepare('INSERT INTO gateway_requests (id, start) VALUES (?, ?)').run('gw_1', at)
      raw
        .prepare(
          'INSERT INTO cursors (id, agent_id, size, mtime_ns, offset, tail, state, seen_at) VALUES (?, ?, 10, 10, 10, NULL, NULL, 10)',
        )
        .run('gateway:2026-12-07.jsonl', 'gateway')
      raw.exec('PRAGMA user_version = 7')
    } finally {
      raw.close()
    }

    const db = UsageDb.open(file, () => {})
    try {
      expect(db.status).toBe('ok')
      const totals = db.totals(0, Date.UTC(2026, 11, 8), { 'claude-code': 'log' })
      expect(totals).toHaveLength(1)
      expect(totals[0]).toMatchObject({
        agentId: 'claude-code',
        input: 1_200,
        output: 300,
        cacheRead: 400,
      })
      expect(db.cursor('gateway:2026-12-07.jsonl')).toBeNull()
    } finally {
      db.close()
    }

    const check = new DatabaseSync(file)
    try {
      expect(check.prepare('PRAGMA user_version').get()!.user_version).toBe(SCHEMA_VERSION)
      expect(
        check
          .prepare("SELECT 1 FROM sqlite_master WHERE type = 'table' AND name = 'gateway_requests'")
          .get(),
      ).toBeUndefined()
      const bucketCols = check
        .prepare('PRAGMA table_info(buckets)')
        .all()
        .map((c) => c.name)
      expect(bucketCols).not.toContain('provider')
      const usageCols = check
        .prepare('PRAGMA table_info(usage)')
        .all()
        .map((c) => c.name)
      expect(usageCols).not.toContain('provider')
      expect(usageCols).not.toContain('matched_gateway')
    } finally {
      check.close()
    }
  })
})

it('counts Qwen reasoning once whether ACP includes it in output or reports it apart', () => {
  const db = UsageDb.open(tempFile(), () => {})
  try {
    for (const outputTokens of [50, 70]) {
      const usage = {
        inputTokens: 500,
        cachedReadTokens: 100,
        outputTokens,
        thoughtTokens: 20,
        totalTokens: 570,
      }
      const tokens = chunkTokens({
        sessionUpdate: 'agent_message_chunk',
        content: { type: 'text', text: '' },
        _meta: { usage },
      })
      const id = String(outputTokens)
      const target = { id, agentId: 'qwen' as const, acpSessionId: id }
      db.write(
        recordRows({
          sessionId: id,
          agentId: target.agentId,
          acpSessionId: id,
          at: 1,
          project: null,
          turnEntryId: 'e:1',
          tokens,
          model: 'gemini-2.5-pro',
          models: [],
        }),
      )
      const totals = db.sessionTotals([target], { qwen: 'kettu' })[id]
      expect(totals?.tokens).toMatchObject({ input: 400, output: 70, cacheRead: 100, total: 570 })
      expect(totals?.tokens?.thought).toBe(outputTokens === 50 ? 20 : null)
    }
  } finally {
    db.close()
  }
})

describe('external usage persisted by the log readers', () => {
  const at = 1786669406484
  const line = (value: unknown) => JSON.stringify(value) + '\n'
  function setup() {
    const file = tempFile()
    const home = path.dirname(file)
    const db = UsageDb.open(file, () => {})
    function put(relative: string, data: string | Buffer) {
      const dest = path.join(home, relative)
      mkdirSync(path.dirname(dest), { recursive: true })
      writeFileSync(dest, data)
      return dest
    }
    async function scan(agentId: string, env: Record<string, string> = {}) {
      const reader = LOG_READERS.find((r) => r.agentId === agentId)
      expect(reader, agentId).toBeDefined()
      return reader!.scan({
        home,
        env,
        platform: process.platform,
        signal: new AbortController().signal,
        cursor: (id) => db.cursor(id),
        commit: (rows, cursor) => {
          db.write(rows, cursor)
        },
        plan: () => {},
        done: () => {},
        log: () => {},
      })
    }
    function rows() {
      const sql = new DatabaseSync(file, { readOnly: true })
      try {
        return sql
          .prepare(
            "SELECT agent_id,session_id,model,input,output,cache_read,cache_write,reasoning FROM usage WHERE source='log' ORDER BY agent_id,at",
          )
          .all()
      } finally {
        sql.close()
      }
    }
    return { db, put, scan, rows }
  }

  it('counts Gemini subagent messages once under the parent even when message ids overlap', async () => {
    const { db, put, scan, rows } = setup()
    const chats = '.gemini/tmp/project/chats'
    const message = {
      id: 'm1',
      type: 'gemini',
      model: 'gemini-2.5-pro',
      timestamp: new Date(at).toISOString(),
      tokens: { input: 1000, output: 100 },
    }
    const child = {
      ...message,
      timestamp: new Date(at + 1).toISOString(),
      tokens: { input: 500, cached: 100, output: 50, thoughts: 20 },
    }
    try {
      put('.gemini/tmp/project/.project_root', '/sample\n')
      put(`${chats}/session-main.json`, line({ sessionId: 'legacy', messages: [message] }))
      put(
        `${chats}/session-main.jsonl`,
        line({ $set: { sessionId: 'parent', messages: [message] } }) +
          line({ ...message, id: 'drop' }) +
          line({ $rewindTo: 'drop' }),
      )
      const file = put(`${chats}/parent/sub.jsonl`, line({ sessionId: 'child' }) + line(child))
      put(`${chats}/parent/nested/ignored.jsonl`, line({ sessionId: 'nested' }) + line(child))
      await scan('gemini')
      await scan('gemini')
      expect(rows()).toMatchObject([
        { session_id: 'parent', input: 1000, output: 100 },
        { session_id: 'parent', input: 400, cache_read: 100, output: 50, reasoning: 20 },
      ])
      expect(db.projects()).toEqual(['/sample'])
      appendFileSync(file, line({ ...child, tokens: { ...child.tokens, output: 70 } }))
      await scan('gemini')
      const target = { id: 's', agentId: 'gemini' as const, acpSessionId: 'parent' }
      const totals = db.sessionTotals([target], { gemini: 'log' }).s
      expect(totals?.tokens).toMatchObject({
        total: 1690,
        input: 1400,
        output: 190,
        cacheRead: 100,
      })
    } finally {
      db.close()
    }
  })

  it('credits one request across CodeBuddy calls, Qoder fragments and MiniMax snapshots', async () => {
    const { db, put, scan, rows } = setup()
    try {
      const providerData = {
        model: 'Model-A',
        messageId: 'c1',
        usage: { inputTokens: 13, outputTokens: 4, cacheReadInputTokens: 5, totalTokens: 17 },
      }
      const code = {
        timestamp: at,
        sessionId: 'buddy',
        type: 'message',
        role: 'assistant',
        providerData,
      }
      const file = put(
        'custom/projects/demo/buddy.jsonl',
        line(code) +
          line({ ...code, type: 'function_call' }) +
          line({ ...code, role: 'user', providerData: { ...providerData, messageId: 'ignored' } }),
      )
      const message = {
        role: 'assistant',
        id: 'q1',
        model: 'Model-Q',
        usage: { input_tokens: 11, output_tokens: 3, cache_read_input_tokens: 8 },
      }
      const qoder = { timestamp: at, type: 'assistant', sessionId: 'q', message }
      put(
        '.qoder/projects/demo/q.jsonl',
        line(qoder) +
          line({ ...qoder, uuid: 'another-fragment' }) +
          line({ ...qoder, message: { ...message, id: 'hidden', usage: { credits: 7 } } }),
      )
      put(
        '.qoder/logs/sessions/demo/unpersisted/segments/run.jsonl',
        line({
          ts: at + 1,
          type: 'model.response.completed',
          ids: { session_id: 'unpersisted', request_id: 'r1' },
          data: { model: 'Model-Q', input_tokens: 4, output_tokens: 2 },
        }),
      )
      const dir = '.minimax/v2/sessions/2026/08/13/xyz/'
      const mini = line({
        message_id: 'msg',
        message: {
          role: 'assistant',
          timestamp: at,
          model: 'Model-M',
          usage: { input: 4, output: 5, cacheRead: 6, cacheWrite: 1 },
        },
      })
      put(dir + 'messages.jsonl', mini)
      put(dir + 'snapshots/one.jsonl', mini)
      put(dir + 'manifest.json', JSON.stringify({ sessionId: 'mini' }))
      const env = { CODEBUDDY_CONFIG_DIR: 'custom' }
      for (let i = 0; i < 2; i++) {
        await scan('codebuddy', env)
        await scan('minimax')
        await scan('qoder')
      }
      expect(rows()).toMatchObject([
        { agent_id: 'codebuddy', model: 'model-a', input: 8, output: 4, cache_read: 5 },
        {
          agent_id: 'minimax',
          session_id: 'mini',
          input: 4,
          output: 5,
          cache_read: 6,
          cache_write: 1,
        },
        { agent_id: 'qoder', input: 11, output: 3, cache_read: 8 },
        { agent_id: 'qoder', session_id: 'unpersisted', input: 4, output: 2 },
      ])
      const next = line({ ...code, id: 'new', providerData: { ...providerData, messageId: 'c2' } })
      appendFileSync(file, 'broken\n' + next.slice(0, -1))
      await scan('codebuddy', env)
      expect(rows()).toHaveLength(4)
      appendFileSync(file, '\n')
      await scan('codebuddy', env)
      expect(rows()).toHaveLength(5)
      db.removeLogs('codebuddy')
      await scan('codebuddy', env)
      expect(rows()).toHaveLength(5)
    } finally {
      db.close()
    }
  })

  it('excludes DSH fork seeds and repeated usage samples in plain and compressed sessions', async () => {
    const { db, put, scan, rows } = setup()
    try {
      const data = {
        message: {
          source: { model: 'alias', replayState: { response: { responseModel: 'real' } } },
        },
        usage: { inputTokens: 8, outputTokens: 7, cacheReadTokens: 6, reasoningTokens: 2 },
      }
      const head =
        line({ type: 'session', id: 'child', seedLength: 3 }) +
        line({ type: 'assistant/message', seq: 2, time: at, data })
      const src = put(
        '.dsh/sessions/p/child/session.jsonl.zstd',
        zstdCompressSync(Buffer.from(head)),
      )
      await scan('deepseek')
      expect(rows()).toEqual([])
      appendFileSync(
        src,
        zstdCompressSync(Buffer.from(line({ type: 'assistant/message', seq: 3, time: at, data }))),
      )
      const chunk = (n: number) => ({
        type: 'chunk',
        chunk: { type: 'usage', usage: { inputTokens: n } },
      })
      const plain = put(
        '.dsh/sessions/p/other/session.jsonl',
        line({ type: 'session', id: 'other' }) +
          line({ type: 'request/header', data: { header: { config: { model: 'fallback' } } } }),
      )
      await scan('deepseek')
      appendFileSync(
        plain,
        line({
          type: 'assistant/attempt',
          seq: 0,
          time: at + 1,
          data: { stream: [chunk(2), chunk(5)] },
        }),
      )
      await scan('deepseek')
      expect(rows()).toMatchObject([
        { session_id: 'child', model: 'real', input: 8, output: 7, cache_read: 6, reasoning: null },
        { session_id: 'other', model: 'fallback', input: 5 },
      ])
    } finally {
      db.close()
    }
  })

  it('reads ZCode model calls in a live WAL without counting turn totals or cache hits twice', async () => {
    const { db, put, scan, rows } = setup()
    const source = new DatabaseSync(put('.zcode/cli/db/db.sqlite', ''))
    try {
      source.exec(
        'PRAGMA journal_mode=WAL; CREATE TABLE model_usage(id TEXT, session_id TEXT, model_id TEXT, completed_at INTEGER, input_tokens INTEGER, output_tokens INTEGER, cache_read_input_tokens INTEGER, cache_creation_input_tokens INTEGER, reasoning_tokens INTEGER, computed_total_tokens INTEGER)',
      )
      const add = source.prepare('INSERT INTO model_usage VALUES (?, ?, ?, ?, 12, 5, 4, 1, 3, ?)')
      add.run('a', 'z', 'glm', at, 17)
      await scan('zcode')
      add.run('b', 'z', 'glm', at + 1, 25)
      await scan('zcode')
      await scan('zcode')
      expect(rows()).toMatchObject([
        { model: 'glm', input: 7, output: 5, cache_read: 4, cache_write: 1, reasoning: null },
        { model: 'glm', input: 12, output: 5, reasoning: 3 },
      ])
    } finally {
      source.close()
      db.close()
    }
  })

  it('keeps Tutti usage when Qoder only exposes credits, then counts the measured log once', async () => {
    const file = tempFile()
    const home = path.dirname(file)
    const root = path.join(home, '.qoder', 'projects', 'demo')
    mkdirSync(root, { recursive: true })
    const transcript = path.join(root, 'q.jsonl')
    const entry = (usage: unknown) =>
      line({ type: 'assistant', timestamp: at, message: { id: 'response', model: 'test', usage } })
    writeFileSync(transcript, entry({ credits: 5 }))
    const readers = LOG_READERS.filter((r) => r.agentId === 'qoder')
    const store = new UsageStore({
      file,
      createWorker: (dbFile) => inUsageWorker(dbFile, readers),
      log: () => {},
      onChanged: () => {},
      onProgress: () => {},
      onStatus: () => {},
    })
    const manager = new UsageManager({
      store,
      readers,
      fromComputer: true,
      home,
      platform: process.platform,
      env: async () => ({}),
      isScratch: () => false,
      log: () => {},
      changed: () => {},
      status: () => {},
    })
    try {
      await store.ready
      await store.write([
        {
          key: 'ob:q:turn',
          source: 'kettu',
          agentId: 'qoder',
          sessionId: 'q',
          project: null,
          model: 'test',
          at,
          input: 12,
          output: 5,
          reasoning: null,
          cacheRead: 0,
          cacheWrite: 0,
          cacheWrite1h: 0,
          turn: 1,
        },
      ])
      await manager.sync()
      expect(manager.sources('computer').qoder).toBe('kettu')
      appendFileSync(transcript, entry({ input_tokens: 12, output_tokens: 5 }))
      await manager.sync()
      expect(manager.sources('computer').qoder).toBe('log')
      const start = Math.floor(at / 86400000) * 86400000
      const end = start + 86400000
      const summary = await manager.summary([start, end], start, end, 'computer')
      expect(summary.days).toMatchObject([{ input: 12, output: 5 }])
    } finally {
      await manager.close()
    }
  })

  it('distinguishes uncached CodeBuddy usage and older ZCode project records', async () => {
    const { db, put, scan, rows } = setup()
    try {
      put(
        '.codebuddy/projects/a/b.jsonl',
        line({
          type: 'message',
          role: 'assistant',
          timestamp: at,
          providerData: {
            model: 'test',
            messageId: 'r1',
            rawUsage: {
              cachedMissTokens: 12,
              cacheTokens: 9,
              cachedWriteTokens: 2,
              completion_tokens: 5,
            },
          },
        }),
      )
      put(
        '.zcode/projects/a/z.jsonl',
        line({
          role: 'assistant',
          model: 'glm',
          timestamp: new Date(at).toISOString(),
          token_usage: { input: 20, output: 9, cache_read: 10, reasoning: 2 },
        }),
      )
      await scan('codebuddy')
      await scan('zcode')
      expect(rows()).toMatchObject([
        { agent_id: 'codebuddy', input: 12, cache_read: 9, cache_write: 2, output: 5 },
        { agent_id: 'zcode', input: 20, cache_read: 10, output: 9, reasoning: 2 },
      ])
    } finally {
      db.close()
    }
  })
})

describe('usage.db incremental freelist reclamation', () => {
  function makeRows(
    count: number,
    source: 'kettu' | 'log',
    agentId: 'claude-code' | 'codex',
    prefix: string,
  ): UsageRow[] {
    const baseAt = Date.UTC(2026, 11, 1, 0, 0, 0)
    const rows: UsageRow[] = []
    for (let i = 0; i < count; i++) {
      rows.push({
        key: `${prefix}:${'x'.repeat(80)}:${i}`,
        source,
        agentId,
        sessionId: `session-${i % 25}-${'s'.repeat(40)}`,
        project: `/workspace/project-${i % 10}/${'p'.repeat(40)}`,
        model: 'claude-sonnet-4-6',
        at: baseAt + i * 60_000,
        input: 1_000 + i,
        output: 200,
        reasoning: null,
        cacheRead: 300,
        cacheWrite: 0,
        cacheWrite1h: 0,
        turn: 1,
        cost: null,
      })
    }
    return rows
  }

  it('reclaims freed pages after removeLogs and clearRecord and handles auto_vacuum=NONE safely', () => {
    const file = tempFile()
    const db = UsageDb.open(file, () => {})
    try {
      db.write(makeRows(1_500, 'log', 'claude-code', 'log-claude'))
      db.write(makeRows(1_500, 'kettu', 'codex', 'kettu-codex'))
      const populated = db.pragmas()
      expect(populated.autoVacuum).toBe(2)
      expect(populated.pageCount).toBeGreaterThan(100)

      db.removeLogs('claude-code')
      const afterRemoveLogs = db.pragmas()
      expect(afterRemoveLogs.pageCount).toBeLessThan(populated.pageCount)
      expect(afterRemoveLogs.freelistCount).toBe(0)

      db.clearRecord()
      const afterClearRecord = db.pragmas()
      expect(afterClearRecord.pageCount).toBeLessThan(afterRemoveLogs.pageCount)
      expect(afterClearRecord.freelistCount).toBe(0)
    } finally {
      db.close()
    }

    // Legacy database with auto_vacuum = 0 must no-op safely without throwing.
    const legacyFile = tempFile()
    mkdirSync(path.dirname(legacyFile), { recursive: true })
    const raw = new DatabaseSync(legacyFile)
    raw.exec(`
      PRAGMA auto_vacuum = NONE;
      CREATE TABLE usage (
        key TEXT PRIMARY KEY, source TEXT NOT NULL, agent_id TEXT NOT NULL, session_id TEXT,
        project TEXT, model TEXT NOT NULL, at INTEGER NOT NULL, input INTEGER NOT NULL,
        output INTEGER NOT NULL, reasoning INTEGER, cache_read INTEGER NOT NULL,
        cache_write INTEGER NOT NULL, cache_write_1h INTEGER NOT NULL, turn INTEGER NOT NULL,
        cost REAL
      ) STRICT, WITHOUT ROWID;
      CREATE INDEX usage_by_agent ON usage (source, agent_id);
      CREATE TABLE buckets (
        quarter INTEGER NOT NULL, source TEXT NOT NULL, agent_id TEXT NOT NULL,
        model TEXT NOT NULL, project TEXT NOT NULL, reported INTEGER NOT NULL DEFAULT 0,
        rows INTEGER NOT NULL, input INTEGER NOT NULL, output INTEGER NOT NULL,
        reasoning INTEGER NOT NULL, cache_read INTEGER NOT NULL, cache_write INTEGER NOT NULL,
        cache_write_1h INTEGER NOT NULL, turns INTEGER NOT NULL, cost REAL NOT NULL DEFAULT 0,
        PRIMARY KEY (quarter, source, agent_id, model, project, reported)
      ) STRICT, WITHOUT ROWID;
      CREATE TABLE cursors (
        id TEXT PRIMARY KEY, agent_id TEXT NOT NULL, size INTEGER NOT NULL,
        mtime_ns INTEGER NOT NULL, offset INTEGER NOT NULL, tail INTEGER,
        state TEXT, seen_at INTEGER NOT NULL
      ) STRICT;
      CREATE INDEX cursors_by_agent ON cursors (agent_id);
      PRAGMA user_version = ${SCHEMA_VERSION};
    `)
    raw.close()

    const legacyDb = UsageDb.open(legacyFile, () => {})
    try {
      const res = legacyDb.reclaim(200)
      expect(res.autoVacuum).toBe(0)
      expect(res.after).toBe(res.before)
    } finally {
      legacyDb.close()
    }
  })

  it('reclaims accumulated freelist pages incrementally during steady-state writes and background service slices', async () => {
    const file = tempFile()
    const seed = UsageDb.open(file, () => {})
    seed.write(makeRows(3_000, 'log', 'claude-code', 'bulk-a'))
    seed.write(makeRows(600, 'kettu', 'codex', 'keep-b'))
    seed.close()

    // Delete bulk rows directly without running incremental_vacuum to simulate a bloated existing store.
    const raw = new DatabaseSync(file)
    raw.exec("DELETE FROM usage WHERE source = 'log'; DELETE FROM buckets WHERE source = 'log';")
    raw.exec('PRAGMA wal_checkpoint(TRUNCATE)')
    const bloatedFreelist = Number(raw.prepare('PRAGMA freelist_count').get()!.freelist_count)
    raw.close()
    const bloatedBytes = statSync(file).size
    expect(bloatedFreelist).toBeGreaterThan(100)

    // 1) Bound one manual slice to verify incremental_vacuum(N) respects its cap.
    const db = UsageDb.open(file, () => {})
    try {
      const beforeWrite = db.pragmas()
      expect(beforeWrite.freelistCount).toBe(bloatedFreelist)
      const bounded = db.reclaim(20)
      expect(bounded.autoVacuum).toBe(2)
      expect(bounded.before - bounded.after).toBeLessThanOrEqual(20)
      expect(bounded.after).toBeLessThan(bounded.before)
    } finally {
      db.close(false)
    }

    // 2) Steady-state write cadence triggers bounded reclamation once >= 500 rows change.
    const writeFile = tempFile()
    const seedWrite = UsageDb.open(writeFile, () => {})
    seedWrite.write(makeRows(3_000, 'log', 'claude-code', 'bulk-write'))
    seedWrite.close()
    const rawWrite = new DatabaseSync(writeFile)
    rawWrite.exec(
      "DELETE FROM usage WHERE source = 'log'; DELETE FROM buckets WHERE source = 'log';",
    )
    rawWrite.exec('PRAGMA wal_checkpoint(TRUNCATE)')
    const writeFreelistBefore = Number(
      rawWrite.prepare('PRAGMA freelist_count').get()!.freelist_count,
    )
    rawWrite.close()
    expect(writeFreelistBefore).toBeGreaterThan(100)

    const writeDb = UsageDb.open(writeFile, () => {})
    try {
      writeDb.write(makeRows(500, 'kettu', 'codex', 'steady'))
      const afterSteady = writeDb.pragmas()
      expect(afterSteady.freelistCount).toBeLessThan(writeFreelistBefore)
    } finally {
      writeDb.close(false)
    }

    // 3) startUsageService drains remaining freelist across bounded slices without blocking queries.
    let resolveIdle = (): void => {}
    const idle = new Promise<void>((resolve) => {
      resolveIdle = resolve
    })
    const replies: unknown[] = []
    const handle = startUsageService(
      file,
      [],
      (reply) => {
        replies.push(reply)
      },
      undefined,
      {
        startDelayMs: 5,
        sliceRestMs: 2,
        pagesPerSlice: 30,
        onIdle: resolveIdle,
      },
    )

    // Queries remain immediately responsive while background slices run.
    handle({ id: 1, op: 'stats' })
    expect(replies.some((r) => (r as { type?: string; id?: number }).id === 1)).toBe(true)

    await idle
    handle({ id: 2, op: 'close' })

    const after = new DatabaseSync(file)
    const finalFreelist = Number(after.prepare('PRAGMA freelist_count').get()!.freelist_count)
    const remainingKettu = Number(
      after.prepare("SELECT COUNT(*) AS n FROM usage WHERE source = 'kettu'").get()!.n,
    )
    after.close()

    expect(finalFreelist).toBe(0)
    expect(remainingKettu).toBe(600)
    expect(statSync(file).size).toBeLessThan(bloatedBytes * 0.6)
  })
})

it('imports only the changed tail of an OpenCode session and captures late completions', async () => {
  const file = tempFile()
  mkdirSync(path.dirname(file), { recursive: true })
  const db = new DatabaseSync(file)
  try {
    db.exec(`CREATE TABLE session(id TEXT PRIMARY KEY, directory TEXT, time_updated INTEGER);
      CREATE TABLE message(id TEXT PRIMARY KEY, session_id TEXT, time_created INTEGER, time_updated INTEGER, data TEXT);
      INSERT INTO session VALUES ('s','/project',1)`)
    const update = (id: string, at: number, completed: boolean) =>
      db.prepare("INSERT OR REPLACE INTO message VALUES(?,'s',?,?,?)").run(
        id,
        at,
        at,
        JSON.stringify({
          role: 'assistant',
          time: { created: at, completed: completed ? at : null },
          modelID: 'm',
          tokens: { input: 4, output: 7 },
        }),
      )
    const cursors = new Map<string, FileCursor>()
    const received: string[] = []
    let stamp = 1700000000
    const scan = async () => {
      received.length = 0
      utimesSync(file, stamp, ++stamp)
      await opencodeReader.scan({
        platform: 'linux',
        home: path.dirname(file),
        env: { OPENCODE_DB: file },
        signal: new AbortController().signal,
        cursor: (id) => cursors.get(id) ?? null,
        commit(rows, cursor) {
          cursors.set(cursor.id, cursor)
          received.push(...rows.map((r) => r.key))
        },
        plan() {},
        done() {},
        log() {},
      })
      return [...received].sort()
    }
    update('old', 1, true)
    update('pending', 10000, false)
    update('current', 20000, true)
    expect(await scan()).toEqual(['opencode:s:current', 'opencode:s:old'])
    update('pending', 10000, true)
    update('new', 30000, true)
    expect(await scan()).toEqual(['opencode:s:current', 'opencode:s:new', 'opencode:s:pending'])
    update('last', 40000, true)
    expect(await scan()).toEqual(['opencode:s:last', 'opencode:s:new'])
    update('same', 40000, true)
    expect(await scan()).toContain('opencode:s:same')
    update('backfill', 30, true)
    expect(await scan()).toContain('opencode:s:backfill')
    db.exec('UPDATE session SET time_updated = 99000')
    await scan()
    update('ahead', 45000, true)
    expect(await scan()).toContain('opencode:s:ahead')
    update('old', 15, true)
    expect(await scan()).toContain('opencode:s:old')
  } finally {
    db.close()
  }
})

it('prices stored Codex variants without guessing prices for unknown models', () => {
  const base = priceFor('gpt-6.3-astra')
  expect(base).not.toBeNull()
  for (const model of [
    'gpt-6.3-astra (Persistent)',
    'openai/gpt-6-3-astra/persistent',
    'gpt-6.3-astra:xhigh',
    'gpt-6.3-astra [512k]',
  ])
    expect(priceFor(model)).toEqual(base)
  expect(priceFor('custom/unknown (Persistent)')).toBeNull()
  expect(priceFor('constructor')).toBeNull()
})
