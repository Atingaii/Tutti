import { setImmediate } from 'node:timers/promises'
import { describe, expect, it } from 'vitest'
import type { RemoteServer } from './server'
import { WorkspaceTrust } from './workspace'

const binding = {
  familyId: 'home',
  accountId: 'test',
  origin: 'https://workspace.test',
  relayId: 'a'.repeat(26),
}
const key = Buffer.alloc(32, 1).toString('base64url')
const body = {
  accountId: binding.accountId,
  machines: [{ id: 'home', relayId: binding.relayId, hostKey: key, deviceKey: key, name: 'Home' }],
  browsers: [],
  updateRequest: 'update',
}
const tag = '"' + 'x'.repeat(43) + '"'

function fixture() {
  const sent: (string | null)[] = []
  const updates: unknown[] = []
  let credential = 'current'
  let reply: Response
  let revoked = 0
  const trust = new WorkspaceTrust({
    binding,
    key,
    token: () => credential,
    client: () => null,
    server: { options: { devices: { list: () => [] } } } as unknown as RemoteServer,
    changed: () => {},
    onRevoked: () => revoked++,
    updater: {
      headers: async () => ({ 'x-tutti-revision': '1' }),
      check: (id) => updates.push(id),
    },
    fetch: async (_, init) => {
      const headers = new Headers(init?.headers)
      sent.push(headers.get('if-none-match'))
      return reply
    },
  })
  return {
    trust,
    sent,
    updates,
    revoked: () => revoked,
    async poll(response: Response, token = credential) {
      credential = token
      reply = response
      trust.refresh()
      await setImmediate()
    },
  }
}

describe('workspace roster lease', () => {
  it('reconciles the same authenticated roster on a matching validator and drops it on revocation', async () => {
    const f = fixture()
    try {
      await f.poll(Response.json(body, { headers: { etag: tag } }))
      expect(f.trust.active).toBe(true)
      await f.poll(new Response(null, { status: 304, headers: { etag: tag } }))
      expect(f.sent).toEqual([null, tag])
      expect(f.updates).toEqual(['update', 'update'])
      await f.poll(new Response(null, { status: 403 }))
      expect(f.revoked()).toBe(1)
      expect(f.trust.active).toBe(false)
      await f.poll(new Response(null, { status: 304, headers: { etag: tag } }))
      expect(f.sent.at(-1)).toBeNull()
      expect(f.trust.active).toBe(false)
      expect(f.updates).toHaveLength(2)
    } finally {
      await f.trust.stop()
    }
  })

  it('requires a full read after a mismatched tag or a credential change', async () => {
    const f = fixture()
    try {
      await f.poll(Response.json(body, { headers: { etag: tag } }))
      await f.poll(new Response(null, { status: 304, headers: { etag: '"different"' } }))
      expect(f.updates).toHaveLength(1)
      await f.poll(Response.json(body, { headers: { etag: tag } }))
      await f.poll(new Response(null, { status: 304, headers: { etag: tag } }), 'renewed')
      expect(f.sent).toEqual([null, tag, null, null])
      expect(f.updates).toHaveLength(2)
    } finally {
      await f.trust.stop()
    }
  })

  it('never stores another account or an unvalidated roster and works with untagged servers', async () => {
    const f = fixture()
    try {
      await f.poll(Response.json(body))
      expect(f.trust.active).toBe(true)
      await f.poll(Response.json({ ...body, accountId: 'other' }, { headers: { etag: tag } }))
      expect(f.trust.active).toBe(false)
      await f.poll(new Response(null, { status: 304, headers: { etag: tag } }))
      expect(f.sent).toEqual([null, null, null])
      expect(f.trust.active).toBe(false)
    } finally {
      await f.trust.stop()
    }
  })
})
