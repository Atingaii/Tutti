import { describe, expect, it } from 'vitest'
import { PatchPacer } from './patch-pacer'
import type { Patch, PatchBatch } from './thread'

function paced() {
  const sent: PatchBatch[] = []
  const pacer = new PatchPacer((event) => {
    if (event.type === 'session.patches') sent.push(event.batch)
  })
  pacer.setPace(1_000)
  const push = (seq: number, patch: Patch): void =>
    pacer.enqueue({
      type: 'session.patches',
      batch: { sessionId: 'work', epoch: 'e', seq, patches: [patch] },
    })
  return { pacer, sent, push }
}

describe('pacing hidden session updates', () => {
  const text = 'x'.repeat(256 * 1024)
  const large: Patch[] = [
    {
      op: 'entry.add',
      entry: { kind: 'agent', id: 'a', streaming: false, markdown: text, attachments: [] },
    },
    { op: 'entry.update', id: 'b', changes: { content: [{ type: 'text', text }] } },
    { op: 'session.update', changes: { title: text } },
  ]
  for (const patch of large) {
    it('sends a large ' + patch.op + ' without waiting for the clock', () => {
      const { pacer, sent, push } = paced()
      try {
        push(1, patch)
        expect(sent).toHaveLength(1)
        expect(sent[0]?.patches).toEqual([patch])
        expect(pacer.hasPending).toBe(false)
      } finally {
        pacer.dispose()
      }
    })
  }

  it('coalesces small updates but flushes a full batch in sequence', () => {
    const { pacer, sent, push } = paced()
    const markdown = '界'.repeat(66 * 1024)
    try {
      push(1, { op: 'entry.update', id: 'a', changes: { markdown } })
      expect(sent).toHaveLength(0)
      push(2, { op: 'entry.update', id: 'b', changes: { markdown } })
      expect(sent).toHaveLength(1)
      expect(sent[0]).toMatchObject({ epoch: 'e', from: 1, seq: 2, sessionId: 'work' })
      expect(sent[0]?.patches).toEqual([
        { op: 'entry.update', id: 'a', changes: { markdown } },
        { op: 'entry.update', id: 'b', changes: { markdown } },
      ])
      push(3, { op: 'entry.appendText', id: 'a', text: 'more' })
      push(4, { op: 'entry.appendText', id: 'a', text: ' text' })
      expect(pacer.hasPending).toBe(true)
      pacer.setPace(0)
      expect(sent[1]?.patches).toEqual([{ op: 'entry.appendText', id: 'a', text: 'more text' }])
      expect(pacer.hasPending).toBe(false)
    } finally {
      pacer.dispose()
    }
  })
})
