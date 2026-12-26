import { expect, it } from 'vitest'
import { WorkspaceBridge } from './workspace-bridge'
import type { Transport } from './transport'

function frame(kind: number, id: number, ...bytes: number[]): Uint8Array {
  const b = new Uint8Array(5 + bytes.length)
  b[0] = kind
  new DataView(b.buffer).setUint32(1, id)
  b.set(bytes, 5)
  return b
}

function setup(write?: (frame: Uint8Array) => Promise<void>) {
  const sent: Uint8Array[] = []
  const streams: Transport[] = []
  const state = { closed: 0, failed: 0 }
  const bridge = new WorkspaceBridge({
    send: async (packet) => {
      sent.push(packet)
      await write?.(packet)
    },
    accept: (transport) => streams.push(transport),
    removed: () => {
      state.closed++
    },
    failed: () => {
      state.failed++
    },
  })
  const open = (id: number) => {
    expect(bridge.receive(frame(1, id))).toBe(true)
    return streams[streams.length - 1]!
  }
  return { bridge, streams, sent, state, open }
}
const tick = () => new Promise<void>((resolve) => setTimeout(resolve, 0))

it('preserves encrypted messages before a receiver is ready and isolates pause and close', async () => {
  const { bridge, sent, open, state } = setup()
  const a = open(1),
    b = open(2)
  const left: number[] = [],
    right: number[] = []
  bridge.receive(frame(2, 1, 11))
  a.pause()
  a.onMessage((p) => left.push(...p))
  b.onMessage((p) => right.push(...p))
  bridge.receive(frame(2, 1, 12))
  bridge.receive(frame(2, 2, 22))
  expect(left).toEqual([])
  expect(right).toEqual([22])
  a.resume()
  expect(left).toEqual([11, 12])
  let ended = 0
  a.onClose(() => ended++)
  a.close()
  a.close()
  await tick()
  expect(ended).toBe(1)
  expect(sent).toEqual([frame(3, 1)])
  expect(bridge.receive(frame(2, 1, 15))).toBe(true)
  expect(bridge.receive(frame(2, 2, 21))).toBe(true)
  expect(right).toEqual([22, 21])
  expect(bridge.size).toBe(1)
  expect(state.closed).toBe(1)
  expect(bridge.receive(frame(3, 2))).toBe(true)
  expect(bridge.size).toBe(0)
  expect(state.closed).toBe(2)
  expect(state.failed).toBe(0)
})

it('gives only consumed credit and closes only an over-budget connection', async () => {
  const { bridge, open, sent } = setup()
  const a = open(1),
    b = open(2)
  let count = 0
  a.onMessage(() => {
    if (++count === 7) a.pause()
  })
  for (let i = 0; i < 32; i++) bridge.receive(frame(2, 1, i))
  expect(sent.length).toBe(0)
  a.resume()
  await tick()
  expect(count).toBe(32)
  expect(sent).toEqual(Array.from({ length: 4 }, () => frame(4, 1)))
  a.pause()
  for (let i = 0; i < 33; i++) bridge.receive(frame(2, 1, i))
  b.send(Uint8Array.of(31))
  await b.drained()
  expect(bridge.size).toBe(1)
  expect(sent.slice(-2)).toEqual([frame(3, 1), frame(2, 2, 31)])
  bridge.stop()
})

it('serializes writes without stalling unrelated sessions on exhausted credit', async () => {
  const first = Promise.withResolvers<void>()
  let inflight = 0
  let max = 0
  const { bridge, open, sent } = setup(async () => {
    max = Math.max(++inflight, max)
    await first.promise
    inflight--
  })
  const a = open(1),
    b = open(2)
  for (let i = 0; i < 40; i++) a.send(Uint8Array.of(i))
  b.send(Uint8Array.of(88))
  let drained = false
  const done = a.drained().then(() => (drained = true))
  expect(a.buffered()).toBe(40)
  first.resolve()
  await b.drained()
  await tick()
  expect(max).toBe(1)
  expect(sent.findIndex((v) => v[4] === 2)).toBeLessThan(3)
  expect(sent.length).toBe(33)
  expect(a.buffered()).toBe(8)
  expect(drained).toBe(false)
  bridge.receive(frame(4, 1))
  await done
  expect(sent.filter((v) => v[4] === 1).map((v) => v[5])).toEqual(
    Array.from({ length: 40 }, (_, i) => i),
  )
  expect(a.buffered()).toBe(0)
  bridge.stop()
})

it('never recycles a route and wakes all listeners on control loss, including blocked drains', async () => {
  const { open, bridge, sent } = setup()
  const a = open(9)
  expect(bridge.receive(frame(1, 9))).toBe(false)
  expect(bridge.receive(frame(1, 0))).toBe(false)
  expect(bridge.receive(frame(2, 10, 1))).toBe(false)
  expect(bridge.receive(frame(4, 9, 8))).toBe(false)
  expect(bridge.receive(new Uint8Array(4))).toBe(false)
  expect(bridge.receive(frame(2, 9))).toBe(false)
  expect(bridge.receive(frame(5, 9))).toBe(false)
  for (let i = 0; i < 40; i++) a.send(Uint8Array.of(i))
  const waiting = a.drained()
  await tick()
  let seen = 0
  a.onClose(() => seen++)
  bridge.stop()
  bridge.stop()
  a.onClose(() => seen++)
  await waiting
  await tick()
  expect(seen).toBe(2)
  expect(sent.length).toBe(32)
  expect(bridge.receive(frame(1, 10))).toBe(false)
})

it('closes the old bridge once and does not replay a failed write', async () => {
  const { open, bridge, sent, state } = setup(async () => {
    throw new Error('offline')
  })
  const a = open(1),
    b = open(2)
  a.send(Uint8Array.of(1))
  b.send(Uint8Array.of(2))
  await Promise.all([a.drained(), b.drained()])
  expect(state.failed).toBe(1)
  expect(bridge.size).toBe(0)
  expect(sent.length).toBe(1)
})
