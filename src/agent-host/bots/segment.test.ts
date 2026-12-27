import { describe, expect, it, vi } from 'vitest'
import type { ThreadEntry } from '@shared/thread'
import { botWindow, estimatedTokens, rebuildShares } from './context-budget'
import { BotSegment, isSegmentCheckpoint, type SegmentSource } from './segment'

const pressure = botWindow({ size: 100_000, used: 72_000 })!
const fixture = () => {
  const rows: ThreadEntry[] = []
  const add = (entry: ThreadEntry) => {
    rows.push(entry)
  }
  const owner = (id: string, text: string) =>
    add({
      kind: 'user',
      id,
      botOwnerScope: 'home:owner:codex:1',
      at: 1,
      content: [{ type: 'text', text }],
    })
  const turn = (n: number) => {
    owner('ask-' + n, 'Keep existing paired devices. ' + n)
    add({
      kind: 'agent',
      id: 'answer-' + n,
      streaming: false,
      attachments: [],
      markdown: 'Tested on Linux ' + n,
    })
    add({ kind: 'turn_end', id: 'end-' + n, durationMs: 100, stopReason: 'end_turn' })
  }
  const source = (key = 'home:owner:codex:1', window = pressure): SegmentSource => ({
    key,
    window,
    thread: { order: rows.map((r) => r.id), byId: Object.fromEntries(rows.map((r) => [r.id, r])) },
  })
  return { rows, turn, source, owner, add }
}

describe('Personal Bot context protocol', () => {
  it('uses reported occupancy, configured output and the real input ceiling independently', () => {
    expect(botWindow({ size: 100_000, used: 60_000 }, 8192)).toEqual({
      window: 100_000,
      used: 60_000,
      effective: 91808,
      soft: 55084,
      hard: 87217,
      rebuild: 11016,
    })
    expect(pressure).toMatchObject({ effective: 75000, soft: 45000, hard: 71250, rebuild: 9000 })
    expect(botWindow({ size: 1_000_000, used: 920_000 }, 500_000)?.rebuild).toBe(25_000)
    expect(botWindow({ size: 100_000, used: 100 }, 99999, 60_000)?.hard).toBe(60_000)
    expect(botWindow({ size: 100_000, used: 0, pending: true })).toBeNull()
    expect(botWindow({ size: 0, used: 0 })).toBeNull()
    expect(estimatedTokens('一键接入')).not.toBe(Buffer.byteLength('一键接入'))
  })

  it('reserves all six parts of a rebuild after accommodating the current owner input', async () => {
    const shares = rebuildShares(9000)
    expect(shares).toEqual({
      handoff: 2700,
      recent: 1980,
      earlier: 1800,
      decisions: 900,
      items: 900,
      work: 720,
    })
    for (const n of [0, 1, 43, 511, 24999]) {
      expect(Object.values(rebuildShares(n)).reduce((a, b) => a + b, 0)).toBe(n)
    }
    const f = fixture()
    for (let n = 1; n < 15; n++) f.turn(n)
    const segment = new BotSegment()
    await segment.prepare(f.source())
    expect(segment.allocation(f.source(), 2000)).toEqual(rebuildShares(2000))
    const text = segment.take(f.source(), 'opening', 2000)!.text
    expect(text).toContain('earlierOwner')
    expect(text).toContain('Tested on Linux 14')
    expect(estimatedTokens(text)).toBeLessThanOrEqual(2000)
    segment.acknowledge('opening')
    expect(segment.allocation(f.source(), 2000)).toBeUndefined()
  })

  it.each([420, 925])(
    'keeps the whole last turn (%i pairs) ahead of older replies',
    async (size) => {
      const window = botWindow({ size: 38_000, used: 21_450 })!
      const f = fixture()
      for (let n = 1; n <= 18; n++) f.turn(n)
      const correction = 'Reference list ' + 'x,'.repeat(size) + ' do not ship the package.'
      f.owner('change', correction)
      f.add({ id: 'done', kind: 'turn_end', durationMs: 12, stopReason: 'end_turn' })
      const segment = new BotSegment()
      await segment.prepare(f.source(undefined, window))
      f.owner('opening', 'Which restriction applies?')
      const src = f.source(undefined, window)
      const checkpoint = segment.checkpoint(src, 'native', 'opening')
      expect(checkpoint).toBeDefined()
      const base = rebuildShares(window.rebuild)
      const shares = rebuildShares(window.rebuild, checkpoint!.historyTokens)
      expect(shares.decisions).toBe(base.decisions)
      expect(shares.items).toBe(base.items)
      expect(shares.work).toBe(base.work)
      expect(Object.values(shares).reduce((n, v) => n + v, 0)).toBe(window.rebuild)
      expect(shares.handoff).toBeGreaterThanOrEqual(0)
      const capacity = shares.recent + shares.earlier - 2
      const text = BotSegment.restore(src.thread, checkpoint!, capacity, shares)!
      expect(text).toContain(correction)
      expect(estimatedTokens(text)).toBeLessThanOrEqual(capacity)
      expect(text.split(correction)).toHaveLength(2)
    },
  )

  it('keeps the prior thread if the full correction would displace decisions or work', async () => {
    const window = botWindow({ size: 38_000, used: 21_450 })!
    const f = fixture()
    f.owner('long', 'x,'.repeat(1300) + ' do not ship the package.')
    f.add({ id: 'done', kind: 'turn_end', durationMs: 12, stopReason: 'end_turn' })
    const segment = new BotSegment()
    await segment.prepare(f.source(undefined, window))
    f.owner('opening', 'Confirm.')
    expect(segment.checkpoint(f.source(undefined, window), 'native', 'opening')).toBeUndefined()
  })

  it('avoids consecutive soft handoffs when a fresh native thread already exceeds the soft line', async () => {
    const f = fixture()
    f.turn(1)
    const segment = new BotSegment()
    const large = { ...pressure, used: 47_000 }
    const src = f.source(undefined, large)
    await segment.prepare(src)
    f.owner('next', 'Keep shipment on hold.')
    expect(segment.checkpoint(f.source(undefined, large), 'old', 'next')).toBeDefined()
    f.add({ kind: 'turn_end', id: 'end-2', durationMs: 0, stopReason: 'end_turn' })
    const warm = f.source(undefined, large)
    segment.invalidate(warm)
    await segment.prepare(warm)
    f.owner('third', 'Keep the revised label.')
    expect(segment.checkpoint(f.source(undefined, large), 'fresh', 'third')).toBeUndefined()
    f.add({ kind: 'turn_end', id: 'end-3', durationMs: 0, stopReason: 'end_turn' })
    const grown = { ...large, used: large.used + large.rebuild }
    await segment.prepare(f.source(undefined, grown))
    f.owner('fourth', 'Check the original label.')
    expect(segment.checkpoint(f.source(undefined, grown), 'fresh', 'fourth')).toBeDefined()
  })

  it('always releases a post-handoff guard at hard pressure or after a change of scope', async () => {
    const f = fixture()
    f.turn(1)
    const segment = new BotSegment()
    const large = { ...pressure, used: pressure.hard - 10 }
    const before = f.source(undefined, large)
    segment.invalidate(before)
    expect(segment.prepare(before)).toBeUndefined()
    const hard = f.source()
    await segment.prepare(hard)
    expect(segment.allocation(hard, 2000)).toEqual(rebuildShares(2000))
    segment.invalidate(before)
    expect(segment.prepare(before)).toBeUndefined()
    const changed = f.source('another-scope', large)
    expect(segment.prepare(changed)).toBeUndefined()
    const other = fixture()
    other.turn(1)
    const first = other.rows[0]!
    if (first.kind !== 'user') throw Error('Expected an owner message')
    first.botOwnerScope = 'another-scope'
    expect(segment.prepare(other.source('another-scope', large))).toBeDefined()
    await segment.waitFor(1000)
    segment.invalidate(before)
    segment.afterNative()
    await segment.prepare(before)
    expect(segment.allocation(before, 2000)).toEqual(rebuildShares(2000))
  })

  it('reserves the opening correction in the fresh window before committing a segment', async () => {
    const f = fixture()
    f.turn(1)
    const segment = new BotSegment()
    await segment.prepare(f.source())
    f.owner('large', '甲'.repeat(35_000))
    const carry = segment.checkpoint(f.source(), 'old-session', 'large')
    expect(carry?.budget).toBe(5000)
    f.rows.pop()
    f.owner('oversize', '紧'.repeat(37_500) + ' Keep the release on hold.')
    expect(segment.checkpoint(f.source(), 'old-session', 'oversize')).toBeUndefined()
  })

  it('rebuilds a cold handoff only from its exact covered history and refuses later edits', async () => {
    const f = fixture()
    f.turn(1)
    const segment = new BotSegment()
    await segment.prepare(f.source())
    f.owner('next', 'No more writes.')
    const checkpoint = segment.checkpoint(f.source(), 'old-session', 'next')!
    expect(checkpoint).toBeDefined()
    expect(isSegmentCheckpoint({ ...checkpoint, key: 'a'.repeat(64) })).toBe(true)
    expect(isSegmentCheckpoint({ ...checkpoint, through: null })).toBe(false)
    const legacy = { ...checkpoint, key: 'a'.repeat(64), historyTokens: undefined }
    expect(isSegmentCheckpoint(legacy)).toBe(true)
    for (const historyTokens of [-1, 0.25, checkpoint.budget + 1, 'bad']) {
      expect(isSegmentCheckpoint({ ...legacy, historyTokens })).toBe(false)
    }
    expect(JSON.stringify(checkpoint)).not.toContain('Keep existing')
    const read = () =>
      BotSegment.restore(
        structuredClone(f.source().thread),
        structuredClone(checkpoint),
        1400,
        rebuildShares(1400),
      )
    expect(read()).toContain('Keep existing paired devices.')
    expect(read()).not.toContain('No more writes.')
    f.turn(2)
    expect(segment.checkpoint(f.source(), 'old-session', 'next')).toBeUndefined()
    f.rows[1] = {
      kind: 'agent',
      id: 'answer-1',
      markdown: 'Wrong result.',
      streaming: false,
      attachments: [],
    }
    expect(read()).toBeNull()
    f.rows.shift()
    expect(read()).toBeNull()
  })

  it('recovers unloaded replies with bounded reads and checks edits and removal while reading', async () => {
    const f = fixture()
    for (let n = 1; n <= 182; n++) f.turn(n)
    const segment = new BotSegment()
    await segment.prepare(f.source())
    f.owner('next', 'No more writes.')
    const checkpoint = segment.checkpoint(f.source(), 'old-session', 'next')!
    const rows = structuredClone(f.rows)
    const positions = new Map(rows.map(({ id }, pos) => [id, pos]))
    const cold = () => {
      const thread = f.source().thread
      thread.order = thread.order.filter(
        (id) => !id.startsWith('answer-') || positions.get(id)! >= 540,
      )
      delete thread.byId['answer-180']
      for (const [id, pos] of positions) {
        if (pos < 540 && id.startsWith('answer-')) delete thread.byId[id]
      }
      return thread
    }
    const thread = cold()
    const read = vi.fn(async (from: number, until: number) => rows.slice(from, until))
    const restore = () =>
      BotSegment.resume(thread, checkpoint, 5000, rebuildShares(5000), undefined, positions, read)
    expect(await restore()).toContain('Tested on Linux 180')
    expect(read.mock.calls.every(([from, until]) => until - from <= 128)).toBe(true)
    expect(thread.byId['answer-180']).toBeUndefined()
    expect(await restore()).not.toContain('No more writes.')
    const original = thread.byId['ask-181']!
    if (original.kind !== 'user') throw Error('Missing owner')
    thread.byId[original.id] = { ...original, content: [{ type: 'text', text: 'Stop' }] }
    expect(await restore()).toBeNull()
    thread.byId[original.id] = original
    read.mockImplementationOnce(async (from, until) => {
      positions.delete('answer-180')
      return rows.slice(from, until)
    })
    expect(await restore()).toBeNull()
  })

  it('does not let a superseded preparation lock out the next authorized generation', async () => {
    const f = fixture()
    f.turn(1)
    const old = Promise.withResolvers<void>()
    const prepare = vi.fn(async () => {}).mockReturnValueOnce(old.promise)
    const segment = new BotSegment(prepare)
    const pending = segment.prepare(f.source())
    segment.invalidate()
    f.turn(2)
    const next = segment.prepare(f.source())
    expect(next).not.toBe(pending)
    await next
    old.resolve()
    await pending
    expect(segment.take(f.source(), 'third', 1200)?.text).toContain('answer-2')
  })

  it('starts one async preparation, retains later turns and commits an opening only once', async () => {
    const f = fixture()
    f.turn(1)
    const ready = Promise.withResolvers<void>()
    const yieldOnce = vi.fn(() => ready.promise)
    const segment = new BotSegment(yieldOnce)
    const low = f.source(undefined, botWindow({ size: 100_000, used: 44000 })!)
    expect(segment.prepare(low)).toBeUndefined()
    const soft = f.source(undefined, botWindow({ size: 100_000, used: 45000 })!)
    const pending = segment.prepare(soft)
    expect(segment.prepare(soft)).toBe(pending)
    expect(segment.take(soft, 'first', 2000)).toBeNull()
    f.turn(2)
    ready.resolve()
    await pending
    const packet = segment.take(f.source(), 'third', 2000)!
    expect(packet.text).toContain('Keep existing paired devices. 1')
    expect(packet.text).toContain('end-1')
    expect(packet.text).toContain('end-2')
    expect(estimatedTokens(packet.text)).toBeLessThanOrEqual(2000)
    expect(segment.take(f.source(), 'third', 2000)?.text).toBe(packet.text)
    segment.acknowledge('third')
    expect(segment.take(f.source(), 'later', 2000)).toBeNull()
    expect(yieldOnce).toHaveBeenCalledTimes(1)
  })

  it.each(['revoke', 'model change', 'reset', 'correction', 'deletion'])(
    'drops prepared text on %s',
    async (change) => {
      const f = fixture()
      f.turn(1)
      const ready = Promise.withResolvers<void>()
      const segment = new BotSegment(() => ready.promise)
      const job = segment.prepare(f.source())
      if (change === 'revoke' || change === 'reset') segment.invalidate()
      if (change === 'correction')
        f.rows[0] = { kind: 'user', id: 'ask-1', content: [{ type: 'text', text: 'Stop' }] }
      if (change === 'deletion') f.rows.shift()
      ready.resolve()
      await job
      expect(
        segment.take(
          f.source(change === 'model change' ? 'home:owner:other:1' : undefined),
          'next',
          2000,
        ),
      ).toBeNull()
    },
  )

  it('keeps a tool and result in one reference, hides untrusted turns, and never excerpts long prohibitions', async () => {
    const f = fixture()
    f.owner('long', 'x'.repeat(64_000) + 'Do not share outside this computer.')
    f.add({
      kind: 'tool',
      id: 'check',
      toolKind: 'execute',
      status: 'completed',
      content: [{ type: 'markdown', markdown: 'secret result' }],
      locations: [],
      permission: null,
      permissionResult: null,
      title: 'private title',
    })
    f.add({ kind: 'turn_end', id: 'first', durationMs: 5, stopReason: 'end_turn' })
    f.add({
      kind: 'user',
      id: 'outside',
      kettu: true,
      content: [{ type: 'text', text: 'external message' }],
    })
    f.add({
      kind: 'agent',
      id: 'a',
      markdown: 'untrusted answer',
      streaming: false,
      attachments: [],
    })
    f.add({ kind: 'turn_end', id: 'second', durationMs: 1, stopReason: 'end_turn' })
    f.turn(3)
    f.owner('pending', 'incomplete prompt')
    const segment = new BotSegment()
    await segment.prepare(f.source())
    const text = segment.take(f.source(), 'next', 2100)!.text
    expect(text).toContain('long')
    expect(text).toContain('check')
    expect(text).toContain('completed')
    expect(text).not.toMatch(
      /secret result|private title|xxxxx|external message|untrusted answer|incomplete prompt/,
    )
    expect(segment.take(f.source(), 'next', 8)).toBeNull()
  })

  it('will not block the foreground on a stalled preparation or spin after a failed one', async () => {
    const f = fixture()
    f.turn(1)
    const stalled = new BotSegment(() => new Promise<void>(() => {}))
    void stalled.prepare(f.source())
    expect(await stalled.waitFor(5)).toBe(false)
    const build = vi.fn(async () => {
      throw new Error('test failure')
    })
    const broken = new BotSegment(build)
    await broken.prepare(f.source())
    expect(broken.prepare(f.source())).toBeUndefined()
    expect(build).toHaveBeenCalledTimes(1)
  })
})
