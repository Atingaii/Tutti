import { describe, expect, it, vi } from 'vitest'
import type { ThreadEntry } from '@shared/thread'
import { botWindow, estimatedTokens } from './context-budget'
import { BotSegment, type SegmentSource } from './segment'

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
