import { createHash } from 'node:crypto'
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
  const membership: (string | null)[] = []
  const updates: unknown[] = []
  const routes: unknown[] = []
  let credential = 'current'
  let reply: Response | Promise<Response>
  let revoked = 0
  const trust = new WorkspaceTrust({
    binding,
    key,
    token: () => credential,
    client: () => null,
    server: {
      options: { devices: { list: () => [], withKey: () => true } },
    } as unknown as RemoteServer,
    edges: {
      legs: () => undefined,
      update: (relays: unknown, mainLegs: unknown) => routes.push({ relays, mainLegs }),
    } as unknown as import('./workspace-relays').WorkspaceRelays,
    changed: () => {},
    onRevoked: () => revoked++,
    updater: {
      headers: async () => ({ 'x-tutti-revision': '1' }),
      check: (id) => updates.push(id),
    },
    fetch: async (_, init) => {
      const headers = new Headers(init?.headers)
      sent.push(headers.get('if-none-match'))
      membership.push(headers.get('x-tutti-members'))
      return reply
    },
  })
  return {
    trust,
    sent,
    membership,
    routes,
    updates,
    revoked: () => revoked,
    async poll(response: Response | Promise<Response>, token = credential) {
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

  it('recovers the exact tag after edge compression only for matching full roster bytes', async () => {
    const f = fixture()
    const bytes = JSON.stringify(body)
    const strong = '"' + createHash('sha256').update(bytes).digest('base64url') + '"'
    const headers = { etag: 'W/' + strong }
    try {
      await f.poll(new Response(bytes, { headers }))
      await f.poll(new Response(null, { status: 304, headers: { etag: strong } }))
      expect(f.sent.at(-1)).toBe(strong)
      expect(f.updates).toEqual(['update', 'update'])
      await f.poll(new Response(null, { status: 304, headers }))
      expect(f.updates).toHaveLength(2)
      await f.poll(new Response(bytes + ' ', { headers }))
      expect(f.sent.at(-1)).toBeNull()
      await f.poll(Response.json(body))
      expect(f.sent.at(-1)).toBeNull()
    } finally {
      await f.trust.stop()
    }
  })

  it('keeps exact lease checks but skips membership hints for a quiet pair', async () => {
    const f = fixture()
    const peer = {
      ...body.machines[0]!,
      id: 'peer',
      relayId: 'b'.repeat(26),
      hostKey: Buffer.alloc(32, 3).toString('base64url'),
      deviceKey: Buffer.alloc(32, 4).toString('base64url'),
    }
    const pair = {
      ...body,
      updateRequest: undefined,
      machines: [...body.machines, peer],
      relays: [],
    }
    const full = (etag: string) => Response.json(pair, { headers: { etag } })
    const unchanged = () => new Response(null, { status: 304, headers: { etag: tag } })
    const changed = '"' + 'y'.repeat(43) + '"'
    try {
      await f.poll(full(tag))
      for (let i = 0; i < 4; i++) await f.poll(unchanged())
      expect(f.sent).toEqual([null, tag, tag, tag, tag])
      expect(f.membership.at(-1)).toBeNull()
      await f.poll(full(changed))
      await f.poll(full(tag))
      expect(f.membership.at(-1)).toBeNull()
      await f.poll(unchanged())
      expect(f.membership.at(-1)).toBeTruthy()
      expect(f.trust.active).toBe(true)
    } finally {
      await f.trust.stop()
    }
  })

  it('reuses only membership and replaces all routes and job state on a conditional 200', async () => {
    const f = fixture()
    const rosterTag = '"' + 'y'.repeat(43) + '"'
    const job = '00000000-0000-0000-0000-000000000001'
    try {
      await f.poll(Response.json(body, { headers: { etag: tag } }))
      await f.poll(new Response(null, { status: 304, headers: { etag: tag } }))
      const membersTag = f.membership.at(-1)
      expect(membersTag).toBeTruthy()
      const changes = { relays: [], mainLegs: { peer: 21 }, updateRequest: job }
      await f.poll(Response.json({ membersTag, rosterTag, changes }))
      await f.poll(new Response(null, { status: 304, headers: { etag: rosterTag } }))
      expect(f.routes.slice(-2)).toEqual([
        { relays: [], mainLegs: { peer: 21 } },
        { relays: [], mainLegs: { peer: 21 } },
      ])
      await f.poll(Response.json({ membersTag, rosterTag: membersTag, changes: {} }))
      expect(f.sent).toEqual([null, tag, tag, rosterTag, rosterTag])
      expect(f.updates).toEqual(['update', 'update', job, job, undefined])
      expect(f.routes.at(-1)).toEqual({ relays: undefined, mainLegs: undefined })
      expect(f.trust.active).toBe(true)
    } finally {
      await f.trust.stop()
    }
  })

  it('rejects stale or malformed changes and requires fresh keys on session replacement', async () => {
    const f = fixture()
    const rosterTag = '"' + 'y'.repeat(43) + '"'
    const full = () => Response.json(body, { headers: { etag: tag } })
    try {
      await f.poll(full())
      await f.poll(new Response(null, { status: 304, headers: { etag: tag } }))
      const membersTag = f.membership.at(-1)
      const delta = { membersTag, rosterTag, changes: {} }
      for (const invalid of [
        { ...delta, membersTag: tag },
        { ...delta, rosterTag: 'invalid' },
        { ...delta, changes: null },
        { ...delta, machines: [] },
        { ...delta, changes: { browsers: [] } },
        { ...delta, changes: { mainLegs: {} } },
        { ...delta, changes: { updateRequest: 1 } },
      ]) {
        const before = f.updates.length
        await f.poll(Response.json(invalid))
        expect(f.updates).toHaveLength(before)
        await f.poll(full())
        expect(f.sent.at(-1)).toBeNull()
        expect(f.membership.at(-1)).toBeNull()
      }
      await f.poll(Response.json(delta), 'replacement')
      expect(f.sent.at(-1)).toBeNull()
      expect(f.membership.at(-1)).toBeNull()
      await f.poll(new Response(null, { status: 401 }))
      expect(f.revoked()).toBe(1)
      await f.poll(Response.json(delta))
      expect(f.trust.active).toBe(false)
    } finally {
      await f.trust.stop()
    }
  })

  it('discards an in-flight response if the credential changes and changes back', async () => {
    const f = fixture()
    const delayed = Promise.withResolvers<Response>()
    try {
      await f.poll(Response.json(body, { headers: { etag: tag } }))
      await f.poll(delayed.promise)
      await f.poll(new Response(null, { status: 401 }), 'other')
      await f.poll(Response.json({ ...body, updateRequest: 'fresh' }), 'current')
      delayed.resolve(new Response(null, { status: 304, headers: { etag: tag } }))
      await setImmediate()
      expect(f.sent).toEqual([null, tag, null])
      expect(f.updates).toEqual(['update', 'fresh'])
      expect(f.revoked()).toBe(0)
    } finally {
      delayed.resolve(new Response(null, { status: 500 }))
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
      const noncanonical = 'A'.repeat(42) + 'B'
      await f.poll(
        Response.json(
          { ...body, browsers: [{ id: 'browser', key: noncanonical }] },
          { headers: { etag: tag } },
        ),
      )
      expect(f.trust.active).toBe(false)
      await f.poll(Response.json({ ...body, accountId: 'other' }, { headers: { etag: tag } }))
      expect(f.trust.active).toBe(false)
      await f.poll(new Response(null, { status: 304, headers: { etag: tag } }))
      expect(f.sent).toEqual([null, null, null, null])
      expect(f.trust.active).toBe(false)
    } finally {
      await f.trust.stop()
    }
  })
})
