import assert from 'node:assert/strict'
import { createHash, createPrivateKey, generateKeyPairSync, randomBytes, sign } from 'node:crypto'
import { once } from 'node:events'
import { mkdtemp, rm } from 'node:fs/promises'
import { request } from 'node:http'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { DatabaseSync } from 'node:sqlite'
import { test } from 'node:test'
import vectors from '../../src/shared/remote/relay-vectors.json' with { type: 'json' }
import { createAccountService } from './account-service.mjs'

const ORIGIN = 'https://workspace.example.test'
const VERIFY_SECRET = 'synthetic-workspace-verify-secret-for-tests'
const PASSWORD = 'correct horse battery staple'
const API = '/api/workspace'
const DEFAULT_PREFERENCES = { memoryEnabled: true, syncMemory: true }
const UUID = /^[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}$/

async function start(t, options = {}) {
  const sent = []
  const registration = {
    key: 'a'.repeat(64),
    sitekey: 'public-key',
    secret: 'server-key',
    send: async (message) => {
      sent.push(message)
    },
    verify: async (url, { body }) => {
      assert.equal(url, 'https://challenges.cloudflare.com/turnstile/v0/siteverify')
      assert.equal(body.get('secret'), 'server-key')
      assert.equal(body.get('remoteip'), '127.0.0.1')
      const token = body.get('response')
      return Response.json({
        success: token !== 'invalid',
        hostname: token === 'wrong-host' ? 'elsewhere.test' : 'workspace.example.test',
        action: token === 'wrong-action' ? 'login' : token === 'reset' ? 'reset' : 'signup',
      })
    },
    ...options.registration,
  }
  const server = createAccountService({
    origin: ORIGIN,
    verifySecret: VERIFY_SECRET,
    ...options,
    registration: options.registration === null ? undefined : registration,
  })
  server.listen(0, '127.0.0.1')
  await once(server, 'listening')
  const url = `http://127.0.0.1:${server.address().port}`
  const close = () =>
    new Promise((resolve, reject) => {
      server.close((error) => (error ? reject(error) : resolve()))
    })
  t.after(() => server.listening && close())

  async function call(path, { method = 'GET', cookie, token, origin, headers, body } = {}) {
    const res = await fetch(url + path, {
      method,
      headers: {
        ...(cookie && { cookie }),
        ...(token && { authorization: `Bearer ${token}` }),
        ...(origin && { origin }),
        ...(body !== undefined &&
          !(body instanceof URLSearchParams) && {
            'content-type': 'application/json',
          }),
        ...headers,
      },
      body: body === undefined || body instanceof URLSearchParams ? body : JSON.stringify(body),
    })
    return {
      status: res.status,
      body: res.status === 304 ? await res.text() : await res.json(),
      headers: res.headers,
    }
  }

  const browserWrite = (suffix, options = {}) =>
    call(API + suffix, {
      method: 'POST',
      origin: ORIGIN,
      ...options,
    })
  const issue = (email, turnstile = 'valid') =>
    browserWrite('/registration-code', { body: { email, turnstile } })
  async function credentials(email) {
    const result = await issue(email)
    assert.equal(result.status, 200)
    assert.match(sent.at(-1).code, /^[0-9]{6}$/)
    return {
      email,
      password: PASSWORD,
      challengeId: result.body.challengeId,
      code: sent.at(-1).code,
    }
  }
  async function register(email) {
    const result = await browserWrite('/register', { body: await credentials(email) })
    assert.equal(result.status, 200)
    return { ...result.body, cookie: result.headers.get('set-cookie').split(';')[0] }
  }
  async function enrollment(cookie) {
    const result = await browserWrite('/enrollments', { cookie, body: {} })
    assert.equal(result.status, 200)
    return result.body
  }
  const enroll = (body) => call(API + '/enroll', { method: 'POST', body })
  const relayToken = (token) => call('/api/v1/relay/token', { method: 'POST', token })
  const verifyRelay = (token, secret = VERIFY_SECRET) =>
    call('/internal/verify', {
      token,
      headers: { 'x-relay-verify-secret': secret },
    })
  const roster = (token) => call(API + '/roster', { token })
  const oauth = (suffix, fields) =>
    call('/api/oauth/' + suffix, {
      method: 'POST',
      body: new URLSearchParams({ client_id: 'kettu-daemon', ...fields }),
    })
  const refresh = (value, fields) =>
    oauth('token', {
      grant_type: 'refresh_token',
      refresh_token: value,
      ...fields,
    })
  const revoke = (value) => oauth('revoke', { token: value, token_type_hint: 'refresh_token' })
  return {
    url,
    close,
    call,
    browserWrite,
    register,
    issue,
    credentials,
    sent,
    enrollment,
    enroll,
    relayToken,
    verifyRelay,
    roster,
    refresh,
    revoke,
  }
}

const publicX25519 = () => generateKeyPairSync('x25519').publicKey.export({ format: 'jwk' }).x

function identity(name, vector = true) {
  let privateKey, relayKey, relayId
  if (vector) {
    const { seed, publicKey, id } = vectors.key
    privateKey = createPrivateKey({
      format: 'jwk',
      key: { kty: 'OKP', crv: 'Ed25519', x: publicKey, d: seed },
    })
    relayKey = publicKey
    relayId = id
  } else {
    const keys = generateKeyPairSync('ed25519')
    privateKey = keys.privateKey
    relayKey = keys.publicKey.export({ format: 'jwk' }).x
    const raw = Buffer.from(relayKey, 'base64url')
    const bits = Array.from(createHash('sha256').update(raw).digest().subarray(0, 16))
      .map((byte) => byte.toString(2).padStart(8, '0'))
      .join('')
    relayId = (bits + '00')
      .match(/.{5}/g)
      .map((chunk) => 'abcdefghijklmnopqrstuvwxyz234567'[parseInt(chunk, 2)])
      .join('')
  }
  const hostKey = publicX25519()
  const deviceKey = publicX25519()
  return (token, changes = {}) => {
    const body = { token, relayId, relayKey, hostKey, deviceKey, name, ...changes }
    const proof = JSON.stringify([
      'kettu-workspace/enroll/1',
      body.token,
      body.relayId,
      body.relayKey,
      body.hostKey,
      body.deviceKey,
      body.name,
    ])
    return { ...body, signature: sign(null, Buffer.from(proof), privateKey).toString('base64url') }
  }
}

test('browser writes require the exact Origin and login replaces its cookie and session', async (t) => {
  const api = await start(t)
  const body = { email: '  Alice@EXAMPLE.Test ', password: PASSWORD }
  for (const origin of ['', 'null', ORIGIN + '/', ORIGIN + '.other.test']) {
    assert.equal((await api.browserWrite('/register', { origin, body })).status, 403)
  }

  const first = await api.register(body.email)
  assert.match(first.account.id, UUID)
  assert.match(first.sessionId, UUID)
  assert.deepEqual(first.account, {
    id: first.account.id,
    email: 'alice@example.test',
    name: null,
    avatarUrl: null,
  })
  assert.equal((await api.browserWrite('/register', { body })).status, 422)
  assert.equal(
    (await api.browserWrite('/login', { body: { ...body, password: 'wrong password' } })).status,
    401,
  )
  assert.equal(
    (await api.browserWrite('/login', { origin: 'https://other.test', body })).status,
    403,
  )

  const signedIn = await api.browserWrite('/login', { cookie: first.cookie, body })
  assert.equal(signedIn.status, 200)
  assert.deepEqual(signedIn.body.account, first.account)
  assert.notEqual(signedIn.body.sessionId, first.sessionId)
  const header = signedIn.headers.get('set-cookie')
  const [cookie, ...attributes] = header.split('; ').map((part) => part.trim())
  assert.match(cookie, /^__Host-tutti-workspace=[A-Za-z0-9_-]{43}$/)
  assert.notEqual(cookie, first.cookie)
  assert.ok(
    ['Path=/', 'HttpOnly', 'Secure', 'SameSite=Strict'].every((flag) => attributes.includes(flag)),
  )
  assert.ok(!attributes.some((attribute) => /^Domain=/i.test(attribute)))
  assert.equal(signedIn.headers.get('cache-control'), 'no-store')
  assert.equal((await api.call(API, { cookie: first.cookie })).status, 401)
  assert.equal(
    (await api.call(API, { cookie: `__Host-tutti-workspace=${signedIn.body.sessionId}` })).status,
    401,
  )
  assert.deepEqual((await api.call(API, { cookie })).body, {
    ...signedIn.body,
    preferences: DEFAULT_PREFERENCES,
    machines: [],
  })

  const relay = await api.browserWrite('/relay-token', { cookie })
  assert.equal(relay.status, 200)
  assert.equal((await api.verifyRelay(relay.body.token)).body.familyId, signedIn.body.sessionId)
  assert.equal((await api.browserWrite('/logout', { cookie, origin: '' })).status, 403)
  const logout = await api.browserWrite('/logout', { cookie })
  assert.equal(logout.status, 200)
  assert.match(logout.headers.get('set-cookie'), /Max-Age=0/)
  assert.equal((await api.call(API, { cookie })).status, 401)
  assert.equal((await api.verifyRelay(relay.body.token)).status, 401)
})

test('conditional workspace reads recheck session, activity, preferences and machine access', async (t) => {
  const api = await start(t, { bootstrapAdmin: 'owner@example.test', release: async () => 100 })
  const user = await api.register('owner@example.test')
  const { cookie, sessionId } = user
  const poll = (headers, auth = cookie) =>
    api.call(API, { cookie: auth, headers: { 'x-tutti-client': 'web', ...headers } })
  const read = (result) => ({
    'x-tutti-directory': result.headers.get('x-tutti-directory'),
    'if-none-match': result.headers.get('etag'),
  })
  const first = await poll({ 'x-tutti-directory': '1' })
  const tags = read(first)
  assert.match(tags['if-none-match'], /^"[\w-]{43}"$/)
  assert.equal(tags['x-tutti-directory'], tags['if-none-match'])
  const hit = await poll({ ...tags, 'x-tutti-version': '0.1.132' })
  assert.equal(hit.status, 304)
  assert.equal(hit.body, '')
  assert.deepEqual(read(hit), tags)
  assert.equal(hit.headers.get('cache-control'), 'no-store')
  const headers = { 'x-tutti-session': sessionId }
  const panel = await api.browserWrite('/manage', { cookie, headers, body: { action: 'overview' } })
  assert.deepEqual(panel.body.versions, [{ client: 'web', version: '0.1.132', count: 1 }])
  for (const invalid of [
    { 'if-none-match': tags['if-none-match'] },
    { ...tags, 'x-tutti-directory': '1' },
    { ...tags, 'x-tutti-directory': 'other' },
    { ...tags, 'if-none-match': '*' },
    { ...tags, 'if-none-match': 'W/' + tags['if-none-match'] },
    { ...tags, 'if-none-match': tags['if-none-match'] + ', "other"' },
  ]) {
    assert.deepEqual((await poll(invalid)).body, first.body)
  }
  assert.equal((await poll({ ...tags, 'x-tutti-session': 'other' })).status, 401)
  const other = await api.browserWrite('/login', {
    body: { identifier: user.account.email, password: PASSWORD },
  })
  const session = await poll(tags, other.headers.get('set-cookie').split(';')[0])
  assert.equal(session.body.sessionId, other.body.sessionId)
  assert.notEqual(read(session)['x-tutti-directory'], tags['x-tutti-directory'])

  await api.browserWrite('/preferences', { method: 'PUT', cookie, headers, body: { fontSize: 12 } })
  const prefs = await poll(tags)
  assert.equal(prefs.body.preferences.fontSize, 12)
  const machine = (await api.enroll(identity('Host')((await api.enrollment(cookie)).token))).body
  const added = await poll(read(prefs))
  assert.equal(added.body.machines[0].id, machine.familyId)
  await api.call(API + '/roster', {
    token: machine.access_token,
    headers: { 'x-tutti-revision': '100' },
  })
  const updated = await poll(read(added))
  assert.equal(updated.body.updates[machine.familyId].state, 'current')
  await api.browserWrite('/machines/' + machine.familyId, { method: 'DELETE', cookie })
  const removed = await poll(read(updated))
  assert.deepEqual(removed.body.machines, [])
  await api.browserWrite('/logout', { cookie })
  assert.equal((await poll(read(removed))).status, 401)
})

test('machine and browser rosters are tenant-scoped and browser keys are immutable', async (t) => {
  const api = await start(t)
  const alice = await api.register('alice@example.test')
  const bob = await api.register('bob@example.test')
  const aliceKey = publicX25519()
  const bobKey = publicX25519()
  const aliceDevice = { method: 'PUT', cookie: alice.cookie, body: { key: aliceKey } }
  assert.equal((await api.browserWrite('/device-key', { ...aliceDevice, origin: '' })).status, 403)
  assert.equal((await api.browserWrite('/device-key', aliceDevice)).status, 200)
  assert.equal((await api.browserWrite('/device-key', aliceDevice)).status, 200)
  assert.equal(
    (
      await api.browserWrite('/device-key', {
        ...aliceDevice,
        body: { key: aliceKey + '=' },
      })
    ).status,
    400,
  )
  assert.equal(
    (
      await api.browserWrite('/device-key', {
        ...aliceDevice,
        body: { key: bobKey },
      })
    ).status,
    409,
  )
  assert.equal(
    (
      await api.browserWrite('/device-key', {
        ...aliceDevice,
        cookie: bob.cookie,
        body: { key: bobKey },
      })
    ).status,
    200,
  )

  const aliceProof = identity('Alice desktop')((await api.enrollment(alice.cookie)).token)
  const bobProof = identity('Bob desktop', false)((await api.enrollment(bob.cookie)).token)
  const aliceMachine = await api.enroll(aliceProof)
  const bobMachine = await api.enroll(bobProof)
  assert.equal(aliceMachine.status, 200)
  assert.equal(bobMachine.status, 200)
  const { familyId: aliceId, access_token: aliceAccess } = aliceMachine.body
  const { familyId: bobId, access_token: bobAccess } = bobMachine.body

  const entry = (id, { relayId, name, hostKey, deviceKey }) => ({
    id,
    relayId,
    name,
    hostKey,
    deviceKey,
  })
  const aliceEntry = entry(aliceId, aliceProof)
  const bobEntry = entry(bobId, bobProof)
  for (const [tenant, token, machine, key] of [
    [alice, aliceAccess, aliceEntry, aliceKey],
    [bob, bobAccess, bobEntry, bobKey],
  ]) {
    assert.deepEqual((await api.call(API, { cookie: tenant.cookie })).body, {
      account: tenant.account,
      sessionId: tenant.sessionId,
      preferences: DEFAULT_PREFERENCES,
      machines: [machine],
    })
    assert.deepEqual((await api.roster(token)).body, {
      accountId: tenant.account.id,
      machines: [machine],
      browsers: [{ id: tenant.sessionId, key }],
    })
  }
  assert.equal((await api.call(API + '/roster', { cookie: alice.cookie })).status, 401)
  assert.equal((await api.call(API, { token: aliceAccess })).status, 401)
  assert.equal(
    (
      await api.browserWrite('/machines/' + aliceId, {
        method: 'DELETE',
        cookie: bob.cookie,
      })
    ).status,
    404,
  )
  assert.equal(
    (
      await api.browserWrite('/machines/' + aliceId, {
        method: 'DELETE',
        cookie: alice.cookie,
        origin: '',
      })
    ).status,
    403,
  )
  const patched = await api.call('/api/v1/me/clients/current', {
    method: 'PATCH',
    token: aliceAccess,
    body: { name: 'Renamed desktop', version: '1.0' },
  })
  assert.equal(patched.status, 200)
  assert.equal((await api.roster(aliceAccess)).body.machines[0].name, 'Renamed desktop')
  assert.equal((await api.browserWrite('/logout', { cookie: alice.cookie })).status, 200)
  assert.deepEqual((await api.roster(aliceAccess)).body.browsers, [])
})

test('a conditional roster still checks the caller, current keys and grant deadlines', async (t) => {
  const directory = await mkdtemp(join(tmpdir(), 'tutti-roster-'))
  t.after(() => rm(directory, { recursive: true, force: true }))
  const store = join(directory, 'workspace.sqlite')
  let time = Date.now()
  const api = await start(t, { store, now: () => time, release: async () => 100 })
  const alice = await api.register('alice@example.test')
  const host = identity('Desk')
  const { access_token: token, familyId } = (
    await api.enroll(host((await api.enrollment(alice.cookie)).token))
  ).body
  const poll = (etag, auth = token, revision = '100') =>
    api.call(API + '/roster', {
      token: auth,
      headers: { 'x-tutti-revision': revision, ...(etag && { 'if-none-match': etag }) },
    })
  const first = await poll()
  const tag = first.headers.get('etag')
  assert.ok(tag)
  const hit = await poll(tag)
  assert.equal(hit.status, 304)
  assert.equal(hit.body, '')
  assert.equal(hit.headers.get('etag'), tag)
  assert.equal(hit.headers.get('cache-control'), 'no-store')
  assert.equal((await poll(tag, token + 'x')).status, 401)
  assert.equal((await poll(tag, (await api.relayToken(token)).body.token)).status, 401)
  assert.equal((await poll(tag, token, '99')).status, 200)
  assert.equal((await poll(tag)).status, 304)

  const key = publicX25519()
  await api.browserWrite('/device-key', { method: 'PUT', cookie: alice.cookie, body: { key } })
  const changed = await poll(tag)
  assert.equal(changed.status, 200)
  assert.deepEqual(changed.body.browsers, [{ id: alice.sessionId, key }])
  const db = new DatabaseSync(store)
  t.after(() => db.close())
  db.prepare('UPDATE sessions SET expires_at=? WHERE id=?').run(time + 1000, alice.sessionId)
  const fresh = changed.headers.get('etag')
  assert.equal((await poll(fresh)).status, 304)
  time += 1000
  assert.deepEqual((await poll(fresh)).body.browsers, [])
  db.prepare('UPDATE machines SET name=? WHERE id=?').run('New name', familyId)
  const renamed = await poll(tag)
  assert.equal(renamed.body.machines[0].name, 'New name')
  const last = renamed.headers.get('etag')
  db.prepare('UPDATE workspace_members SET disabled=1 WHERE account_id=?').run(alice.account.id)
  assert.equal((await poll(last)).status, 401)
  db.prepare('UPDATE workspace_members SET disabled=0 WHERE account_id=?').run(alice.account.id)
  assert.equal((await poll(last)).status, 304)
  time += 15 * 60_000
  assert.equal((await poll(last)).status, 401)
})

test('only the exact current membership can omit keys while a daemon job changes', async (t) => {
  let time = Date.now()
  const api = await start(t, { now: () => time, release: async () => 100 })
  const user = await api.register('account@example.test')
  const host = (await api.enroll(identity('Linux')((await api.enrollment(user.cookie)).token))).body
  const poll = (match, members, revision = '90') =>
    api.call(API + '/roster', {
      token: host.access_token,
      headers: {
        'x-tutti-revision': revision,
        ...(match && { 'if-none-match': match }),
        ...(members && { 'x-tutti-members': members }),
      },
    })
  const first = await poll(null, null, '100')
  const membersTag = first.headers.get('etag')
  const [next, concurrent] = await Promise.all([
    poll(membersTag, membersTag),
    poll(membersTag, membersTag),
  ])
  const full = await poll(membersTag)
  const rosterTag = full.headers.get('etag')
  assert.match(full.body.updateRequest, UUID)
  assert.equal(next.status, 200)
  assert.equal(next.headers.get('cache-control'), 'no-store')
  assert.deepEqual(next.body, {
    membersTag,
    rosterTag,
    changes: { updateRequest: full.body.updateRequest },
  })
  assert.deepEqual(concurrent.body, next.body)
  assert.equal((await poll(rosterTag, membersTag)).status, 304)
  assert.deepEqual((await poll(null, membersTag)).body, full.body)
  assert.deepEqual((await poll('*', membersTag)).body, full.body)
  assert.deepEqual((await poll(membersTag, 'invalid')).body, full.body)
  assert.deepEqual((await poll(rosterTag, membersTag, '100')).body, {
    membersTag,
    rosterTag: membersTag,
    changes: {},
  })

  const key = publicX25519()
  await api.browserWrite('/device-key', { method: 'PUT', cookie: user.cookie, body: { key } })
  const changed = await poll(membersTag, membersTag, '100')
  assert.deepEqual(changed.body.browsers, [{ id: user.sessionId, key }])
  const fresh = changed.headers.get('etag')
  await api.browserWrite('/logout', { cookie: user.cookie })
  assert.deepEqual((await poll(fresh, fresh, '100')).body.browsers, [])
  time += 15 * 60_000
  assert.equal((await poll(membersTag, membersTag)).status, 401)
})

test('browser session limits release expired sessions without restoring their credentials', async (t) => {
  const testStart = Date.now()
  let time = testStart
  const api = await start(t, { now: () => time })
  const email = 'alice@example.test'
  const original = await api.register(email)
  const login = () => api.browserWrite('/login', { body: { email, password: PASSWORD } })
  time += 10 * 60_000
  for (let index = 0; index < 19; index++) {
    if (index === 10) time += 10 * 60_000
    assert.equal((await login()).status, 200)
  }
  const full = await login()
  assert.equal(full.status, 409)
  assert.equal(full.body.error, 'device_limit')

  time = testStart + 7 * 24 * 60 * 60_000
  assert.equal((await api.call(API, { cookie: original.cookie })).status, 401)
  assert.equal((await login()).status, 200)
})

test('enrollment verifies the full proof and redeems each unexpired token once', async (t) => {
  let time = Date.now()
  const api = await start(t, { now: () => time })
  const { cookie } = await api.register('alice@example.test')
  const { token, expiresAt } = await api.enrollment(cookie)
  const proof = identity('Desk')(token)
  assert.ok(expiresAt > time && expiresAt <= time + 10 * 60_000)
  assert.equal((await api.enroll({ ...proof, relayId: 'aaaaaaaaaaaaaaaaaaaaaaaaaa' })).status, 400)
  assert.equal((await api.enroll({ ...proof, hostKey: proof.hostKey + '=' })).status, 400)
  assert.equal((await api.enroll({ ...proof, name: 'Changed after signing' })).status, 401)
  assert.equal((await api.enroll({ ...proof, deviceKey: publicX25519() })).status, 401)
  const also = identity('Other desk', false)(token)
  const attempts = await Promise.all([api.enroll(proof), api.enroll(also)])
  assert.deepEqual(attempts.map((attempt) => attempt.status).sort(), [200, 401])
  const result = attempts.find((attempt) => attempt.status === 200).body
  assert.match(result.familyId, UUID)
  assert.equal((await api.roster(result.access_token)).body.machines.length, 1)
  assert.equal((await api.enroll(proof)).status, 401)
  assert.equal((await api.enroll(also)).status, 401)

  const expired = await api.enrollment(cookie)
  time = expired.expiresAt
  assert.equal((await api.enroll(identity('Late desk', false)(expired.token))).status, 401)
})

test('removal and re-enrollment preserve ownership and invalidate prior credentials', async (t) => {
  const api = await start(t)
  const alice = await api.register('alice@example.test')
  const bob = await api.register('bob@example.test')
  const proof = identity('Desk')
  const original = proof((await api.enrollment(alice.cookie)).token)
  const first = await api.enroll(original)
  assert.equal(first.status, 200)
  const { familyId, access_token: access, refresh_token: refresh } = first.body
  const initialRelay = (await api.relayToken(access)).body
  assert.equal((await api.verifyRelay(initialRelay.token)).status, 200)
  const renewed = await api.refresh(refresh)
  assert.equal(renewed.status, 200)
  assert.equal(renewed.body.refresh_token, refresh)
  assert.equal((await api.call('/api/v1/me', { token: renewed.body.access_token })).status, 200)
  assert.equal((await api.refresh(refresh, { client_id: 'kettu-web' })).status, 400)

  const copiedKey = identity('Another desk', false)
  const anotherJoin = (await api.enrollment(alice.cookie)).token
  assert.equal(
    (await api.enroll(copiedKey(anotherJoin, { hostKey: original.hostKey }))).status,
    409,
  )
  assert.equal(
    (await api.enroll(copiedKey(anotherJoin, { deviceKey: original.deviceKey }))).status,
    409,
  )

  assert.equal(
    (
      await api.browserWrite('/machines/' + familyId, {
        method: 'DELETE',
        cookie: alice.cookie,
      })
    ).status,
    200,
  )
  assert.deepEqual((await api.call(API, { cookie: alice.cookie })).body.machines, [])
  assert.equal((await api.roster(access)).status, 401)
  assert.equal((await api.roster(renewed.body.access_token)).status, 401)
  assert.equal((await api.relayToken(access)).status, 401)
  assert.equal((await api.verifyRelay(initialRelay.token)).status, 401)
  assert.equal((await api.refresh(refresh)).body.error, 'invalid_grant')
  assert.equal((await api.enroll(proof((await api.enrollment(bob.cookie)).token))).status, 409)

  const fresh = await api.enrollment(alice.cookie)
  assert.equal((await api.enroll(proof(fresh.token, { hostKey: publicX25519() }))).status, 409)
  assert.equal((await api.enroll(proof(fresh.token, { deviceKey: publicX25519() }))).status, 409)
  const second = await api.enroll(proof(fresh.token))
  assert.equal(second.status, 200)
  assert.equal(second.body.familyId, familyId)
  assert.notEqual(second.body.refresh_token, refresh)
  assert.equal((await api.roster(access)).status, 401)
  assert.equal((await api.verifyRelay(initialRelay.token)).status, 401)
  assert.equal((await api.revoke(refresh)).status, 200)
  assert.equal((await api.roster(second.body.access_token)).status, 200)
  const nextRelay = (await api.relayToken(second.body.access_token)).body.token
  assert.equal((await api.revoke(second.body.refresh_token)).status, 200)
  assert.equal((await api.revoke(second.body.refresh_token)).status, 200)
  assert.equal((await api.roster(second.body.access_token)).status, 401)
  assert.equal((await api.verifyRelay(nextRelay)).status, 401)
  assert.equal((await api.refresh(second.body.refresh_token)).body.error, 'invalid_grant')
})

test('online verification requires a signed relay grant and offsets its expiry by five minutes', async (t) => {
  let time = Date.now()
  const api = await start(t, { now: () => time })
  const alice = await api.register('alice@example.test')
  const proof = identity('Desk')((await api.enrollment(alice.cookie)).token)
  const {
    body: { familyId, access_token: access },
  } = await api.enroll(proof)
  const grant = await api.relayToken(access)
  assert.equal(grant.status, 200)
  const { token, expiresAt } = grant.body
  const [prefix, payload, signature] = token.split('.')
  assert.equal(prefix, 'kr1')
  assert.equal(Buffer.from(signature, 'base64url').length, 64)
  const claims = JSON.parse(Buffer.from(payload, 'base64url').toString('utf8'))
  assert.equal(claims.a, alice.account.id)
  assert.equal(claims.f, familyId)
  assert.equal(claims.i, time)
  assert.equal(claims.e, time + 90_000)
  assert.equal(expiresAt, claims.e)
  assert.equal((await api.call('/internal/verify', { token })).status, 401)
  assert.equal((await api.verifyRelay(token, VERIFY_SECRET + 'x')).status, 401)
  assert.equal((await api.verifyRelay(access)).status, 401)
  assert.equal((await api.roster(token)).status, 401)
  assert.equal(
    (await api.verifyRelay([prefix, payload, randomBytes(64).toString('base64url')].join('.')))
      .status,
    401,
  )
  const altered = Buffer.from(JSON.stringify({ ...claims, a: 'other-account' })).toString(
    'base64url',
  )
  assert.equal((await api.verifyRelay([prefix, altered, signature].join('.'))).status, 401)

  time = expiresAt - 1
  const verified = await api.verifyRelay(token)
  assert.equal(verified.status, 200)
  assert.deepEqual(verified.body, {
    accountId: alice.account.id,
    familyId,
    expiresAt: expiresAt - 300_000,
  })
  time = expiresAt
  assert.equal((await api.verifyRelay(token)).status, 401)
  assert.equal((await api.roster(access)).status, 200)
  time = claims.i + 900_000
  assert.equal((await api.roster(access)).status, 401)
})

test('browser sessions, machine credentials and verification survive reopening the store', async (t) => {
  const directory = await mkdtemp(join(tmpdir(), 'kettu-account-service-test-'))
  t.after(() => rm(directory, { recursive: true, force: true }))
  const store = join(directory, 'workspace.sqlite')
  const first = await start(t, { store })
  const alice = await first.register('alice@example.test')
  const proof = identity('Desk')
  const joined = await first.enroll(proof((await first.enrollment(alice.cookie)).token))
  const relay = await first.relayToken(joined.body.access_token)
  await first.close()

  const second = await start(t, { store })
  assert.equal(
    (await second.call(API, { cookie: alice.cookie })).body.machines[0].id,
    joined.body.familyId,
  )
  assert.equal((await second.verifyRelay(relay.body.token)).status, 200)
  const refreshed = await second.refresh(joined.body.refresh_token)
  assert.equal(refreshed.status, 200)
  assert.equal((await second.roster(refreshed.body.access_token)).body.accountId, alice.account.id)
})

function partialRequest(url, chunk) {
  return new Promise((resolve, reject) => {
    const req = request(
      url + API + '/register',
      {
        method: 'POST',
        headers: { origin: ORIGIN, 'content-type': 'application/json' },
      },
      (res) => {
        res.on('error', reject)
        res.resume()
        res.on('end', () => resolve(res.statusCode))
      },
    )
    req.once('error', reject)
    req.write(chunk)
  })
}

test('declared and streaming oversized bodies and stalled bodies are rejected', async (t) => {
  const api = await start(t, { bodyTimeoutMs: 200 })
  const body = { email: 'alice@example.test', password: PASSWORD }
  assert.equal(
    (
      await api.browserWrite('/register', {
        body,
        headers: { 'content-type': 'text/plain' },
      })
    ).status,
    415,
  )
  assert.equal(
    (
      await api.browserWrite('/register', {
        body: { ...body, padding: 'x'.repeat(10_000) },
      })
    ).status,
    413,
  )
  assert.equal(await partialRequest(api.url, 'x'.repeat(10_000)), 413)
  assert.equal(await partialRequest(api.url, '{'), 408)
  await api.register(body.email)
})

test('password work is bounded and normalized-email attempts are rate-limited', async (t) => {
  const api = await start(t)
  const tries = await Promise.all(
    Array.from({ length: 5 }, (_, index) =>
      api.browserWrite('/login', {
        body: { email: `user${index}@example.test`, password: PASSWORD },
      }),
    ),
  )
  assert.ok(tries.some((attempt) => attempt.status === 503))

  const limited = await Promise.all(
    Array.from({ length: 11 }, (_, index) =>
      api.browserWrite('/login', {
        body: {
          email: index % 2 ? '  Other@Example.Test ' : 'other@example.test',
          password: PASSWORD,
        },
      }),
    ),
  )
  assert.equal(limited.filter((attempt) => attempt.status === 429).length, 1)
  assert.ok(
    Number(limited.find((attempt) => attempt.status === 429).headers.get('retry-after')) > 0,
  )
})

test('forwarding headers on the TCP listener cannot reset the request limit', async (t) => {
  const api = await start(t)
  for (let index = 0; index < 600; index++) {
    assert.equal((await api.call(API)).status, 401)
  }
  const response = await api.call(API, {
    headers: { 'x-real-ip': '192.0.2.1', 'x-forwarded-for': '192.0.2.2' },
  })
  assert.equal(response.status, 429)
})

test('signing out cancels only the enrollment commands issued by that session', async (t) => {
  const api = await start(t)
  const email = 'issuer@example.com'
  const { cookie } = await api.register(email)
  const second = await api.browserWrite('/login', { body: { email, password: PASSWORD } })
  const another = second.headers.get('set-cookie').split(';')[0]
  const removed = await api.enrollment(cookie)
  const retained = await api.enrollment(another)
  await api.browserWrite('/logout', { cookie })
  const proof = identity('workstation')
  assert.equal((await api.enroll(proof(removed.token))).status, 401)
  assert.equal((await api.enroll(proof(retained.token))).status, 200)
})

test('changing a password rotates the session, revokes pending commands and keeps machines', async (t) => {
  const api = await start(t)
  const email = 'security@example.com'
  const { cookie, sessionId } = await api.register(email)
  const password = 'a completely new password'
  const body = { currentPassword: PASSWORD, password }
  const login = (password) => api.browserWrite('/login', { body: { email, password } })
  const other = (await login(PASSWORD)).headers.get('set-cookie').split(';')[0]
  const relay = await api.browserWrite('/relay-token', { cookie: other })
  const issued = await api.enrollment(other)
  const pending = await api.enrollment(cookie)
  const proof = identity('workstation')
  const machine = await api.enroll(proof(issued.token))
  assert.equal(machine.status, 200)
  const change = (options) => api.browserWrite('/password', { cookie, body, ...options })
  assert.equal((await change({ origin: '' })).status, 403)
  assert.equal((await change({ body: { ...body, currentPassword: 'incorrect' } })).status, 403)
  assert.equal((await change({ body: { ...body, password: 'short' } })).status, 400)
  assert.equal((await api.call(API, { cookie: other })).status, 200)
  const changed = await change({})
  assert.equal(changed.status, 200)
  const fresh = changed.headers.get('set-cookie').split(';')[0]
  assert.notEqual(fresh, cookie)
  const snapshot = await api.call(API, { cookie: fresh })
  assert.equal(snapshot.body.sessionId, sessionId)
  assert.equal(snapshot.body.machines[0].id, machine.body.familyId)
  assert.equal((await api.call(API, { cookie })).status, 401)
  assert.equal((await api.call(API, { cookie: other })).status, 401)
  assert.equal((await api.verifyRelay(relay.body.token)).status, 401)
  assert.equal((await api.enroll(proof(pending.token))).status, 401)
  assert.equal((await login(PASSWORD)).status, 401)
  assert.equal((await login(password)).status, 200)
})

test('a stale tab cannot operate with the cookie from a replacement session', async (t) => {
  const api = await start(t)
  const old = await api.register('earlier@example.com')
  const current = await api.register('replacement@example.com')
  const write = (sessionId) =>
    api.browserWrite('/enrollments', {
      cookie: current.cookie,
      headers: { 'x-tutti-session': sessionId },
      body: {},
    })
  assert.equal((await write(old.sessionId)).status, 401)
  assert.equal((await write(current.sessionId)).status, 200)
})

test('registration requires a valid, correctly scoped Turnstile check and mailbox proof', async (t) => {
  const api = await start(t)
  const email = 'alice@example.test'
  const submit = (body) => api.browserWrite('/register', { body })
  assert.equal((await submit({ email, password: PASSWORD })).status, 422)
  for (const token of ['', 'invalid', 'wrong-host', 'wrong-action', 'x'.repeat(2049)]) {
    assert.equal((await api.issue(email, token)).status, 403)
  }
  for (const invalid of [
    '-X@example.test',
    'a@example.test\r\nBcc:bad@example.test',
    'a,b@example.test',
    'a@bad..test',
    'a@bad.test,cc',
  ]) {
    assert.equal((await api.issue(invalid)).status, 400)
  }
  assert.equal(api.sent.length, 0)
  const body = await api.credentials(' Alice@Example.test ')
  assert.equal(api.sent[0].email, email)
  assert.equal((await api.issue(email)).status, 429)
  assert.equal((await submit({ ...body, email: 'bob@example.test' })).status, 422)
  assert.equal(
    (await submit({ ...body, challengeId: randomBytes(32).toString('base64url') })).status,
    422,
  )
  const results = await Promise.all([submit(body), submit(body)])
  assert.deepEqual(results.map((r) => r.status).sort(), [200, 422])
  assert.equal((await submit(body)).status, 422)
})

test('a replacement invalidates the old code, five errors or five minutes invalidate the new code', async (t) => {
  let clock = Date.now()
  const api = await start(t, { now: () => clock })
  const submit = (body) => api.browserWrite('/register', { body })
  const email = 'proof@example.test'
  const first = await api.credentials(email)
  clock += 60000
  const next = await api.credentials(email)
  assert.equal((await submit(first)).status, 422)
  const wrong = next.code === '000001' ? '000002' : '000001'
  for (let i = 0; i < 5; i++) assert.equal((await submit({ ...next, code: wrong })).status, 422)
  assert.equal((await submit(next)).status, 422)
  clock += 60000
  const last = await api.credentials(email)
  clock += 300000
  assert.equal((await submit(last)).status, 422)
  assert.equal((await submit(await api.credentials(email))).status, 200)
})

test('registration fails closed on missing setup, verification outage or queue failure', async (t) => {
  const email = 'fail@example.test'
  const missing = await start(t, { registration: null })
  assert.equal((await missing.issue(email)).status, 503)
  assert.equal(
    (await missing.browserWrite('/register', { body: { email, password: PASSWORD } })).status,
    503,
  )
  const outage = await start(t, {
    registration: {
      verify: async () => {
        throw new Error('offline')
      },
    },
  })
  assert.equal((await outage.issue(email)).status, 503)
  assert.equal(outage.sent.length, 0)
  const mail = await start(t, {
    registration: {
      send: async () => {
        throw new Error('unavailable')
      },
    },
  })
  assert.equal((await mail.issue(email)).status, 503)
  assert.equal((await mail.issue(email)).status, 503)
})

test('signup codes survive restart, cannot replace an existing account, and do not change login', async (t) => {
  const folder = await mkdtemp(join(tmpdir(), 'tutti-code-'))
  t.after(() => rm(folder, { recursive: true, force: true }))
  const store = join(folder, 'accounts.sqlite')
  let time = Date.now()
  const first = await start(t, { store, now: () => time })
  const email = 'account@example.test'
  const body = await first.credentials(email)
  await first.close()
  const second = await start(t, { store, now: () => time })
  assert.equal((await second.issue(email)).status, 429)
  const result = await second.browserWrite('/register', { body })
  assert.equal(result.status, 200)
  time += 60000
  const replacement = { ...(await second.credentials(email)), password: 'a different password' }
  assert.equal((await second.browserWrite('/register', { body: replacement })).status, 409)
  assert.equal((await second.browserWrite('/register', { body: replacement })).status, 422)
  const login = await second.browserWrite('/login', { body: { email, password: PASSWORD } })
  assert.equal(login.body.account.id, result.body.account.id)
})

function requestReset(api, email, turnstile = 'reset') {
  return api.browserWrite('/reset-code', { body: { email, turnstile } })
}

const replacement = 'a different long password'
async function resetProof(api, email) {
  const result = await requestReset(api, email)
  assert.equal(result.status, 200)
  const message = api.sent.at(-1)
  assert.equal(message.purpose, 'reset')
  assert.equal(message.email, email)
  return { email, password: replacement, code: message.code, challengeId: result.body.challengeId }
}

test('password recovery separates actions and purposes without exposing account membership', async (t) => {
  const api = await start(t)
  const email = 'reset@example.test'
  await api.register(email)
  assert.equal(
    (await api.browserWrite('/reset-code', { origin: '', body: { email, turnstile: 'reset' } }))
      .status,
    403,
  )
  for (const token of ['', 'wrong-host', 'valid', 'invalid'])
    assert.equal((await requestReset(api, email, token)).status, 403)
  assert.equal((await api.issue(email, 'reset')).status, 403)
  const absent = 'absent@example.test'
  const unknown = await requestReset(api, absent)
  assert.equal(unknown.status, 200)
  assert.deepEqual(Object.keys(unknown.body), ['challengeId'])
  assert.match(unknown.body.challengeId, /^[\w-]{43}$/)
  assert.equal(api.sent.length, 1)
  assert.equal((await requestReset(api, absent)).status, 429)
  const proof = await resetProof(api, email)
  assert.equal((await requestReset(api, email)).status, 429)
  const signup = await api.credentials(email)
  assert.equal((await api.browserWrite('/reset-password', { body: signup })).status, 422)
  assert.equal((await api.browserWrite('/register', { body: proof })).status, 422)
  assert.equal(
    (await api.browserWrite('/reset-password', { body: { ...proof, email: absent } })).status,
    422,
  )
  assert.equal(
    (await api.browserWrite('/reset-password', { body: { ...proof, password: 'short' } })).status,
    400,
  )
  assert.equal(
    (await api.browserWrite('/reset-password', { body: { ...proof, password: PASSWORD } })).status,
    400,
  )
  assert.equal((await api.browserWrite('/reset-password', { body: proof })).status, 200)
})

test('reset is atomic, signs out every browser, cancels unused enrollments and preserves machines', async (t) => {
  const api = await start(t)
  const email = 'alice@example.test'
  const { cookie, account } = await api.register(email)
  const other = await api.register('bob@example.test')
  const login = (password) => api.browserWrite('/login', { body: { email, password } })
  const second = (await login(PASSWORD)).headers.get('set-cookie').split(';')[0]
  const relay = await api.browserWrite('/relay-token', { cookie })
  const proof = identity('workstation')
  const machine = await api.enroll(proof((await api.enrollment(cookie)).token))
  const pending = await api.enrollment(second)
  const body = await resetProof(api, email)
  const submit = () => api.browserWrite('/reset-password', { body })
  const results = await Promise.all([submit(), submit()])
  assert.deepEqual(results.map((r) => r.status).sort(), [200, 422])
  assert.ok(results.every((r) => !r.headers.has('set-cookie')))
  assert.equal((await submit()).status, 422)
  for (const session of [cookie, second])
    assert.equal((await api.call(API, { cookie: session })).status, 401)
  assert.equal((await api.verifyRelay(relay.body.token)).status, 401)
  assert.equal((await api.enroll(proof(pending.token))).status, 401)
  assert.equal((await api.call(API, { cookie: other.cookie })).status, 200)
  assert.equal((await login(PASSWORD)).status, 401)
  const signedIn = await login(replacement)
  assert.equal(signedIn.body.account.id, account.id)
  const current = await api.call(API, { cookie: signedIn.headers.get('set-cookie').split(';')[0] })
  assert.equal(current.body.machines[0].id, machine.body.familyId)
  assert.equal((await api.refresh(machine.body.refresh_token)).status, 200)
})

test('reset codes expire on resend, wrong attempts, timeout and authenticated password change', async (t) => {
  let time = Date.now()
  const api = await start(t, { now: () => time })
  const email = 'recovery@example.test'
  const { cookie } = await api.register(email)
  const submit = (body) => api.browserWrite('/reset-password', { body })
  const first = await resetProof(api, email)
  time += 60000
  const next = await resetProof(api, email)
  assert.equal((await submit(first)).status, 422)
  for (let i = 0; i < 5; i++)
    assert.equal(
      (await submit({ ...next, code: next.code === '999999' ? '000000' : '999999' })).status,
      422,
    )
  assert.equal((await submit(next)).status, 422)
  time += 60000
  const expired = await resetProof(api, email)
  time += 300000
  assert.equal((await submit(expired)).status, 422)
  const stale = await resetProof(api, email)
  assert.equal(
    (
      await api.browserWrite('/password', {
        cookie,
        body: { currentPassword: PASSWORD, password: 'other password' },
      })
    ).status,
    200,
  )
  assert.equal((await submit(stale)).status, 422)
})

test('a pre-verification account requires mailbox proof from its own signed-in session before recovery', async (t) => {
  const folder = await mkdtemp(join(tmpdir(), 'tutti-legacy-'))
  t.after(() => rm(folder, { recursive: true, force: true }))
  const store = join(folder, 'accounts.sqlite')
  let time = Date.now()
  const first = await start(t, { store, now: () => time })
  const email = 'legacy@example.test'
  const { cookie } = await first.register(email)
  await first.close()
  const db = new DatabaseSync(store)
  db.exec('DROP TABLE recovery_mailboxes')
  db.close()
  const api = await start(t, { store, now: () => time })
  const status = async () => (await api.call(API, { cookie })).body.needsEmailVerification
  assert.equal(await status(), true)
  assert.equal((await requestReset(api, email)).status, 200)
  assert.equal(api.sent.length, 0)
  const send = (options) =>
    api.browserWrite('/verify-email-code', { body: { email: 'not-mine@example.test' }, ...options })
  assert.equal((await send({})).status, 401)
  const issue = await send({ cookie })
  assert.equal(issue.status, 200)
  assert.equal(api.sent[0].email, email)
  assert.equal(api.sent[0].purpose, 'verify')
  const body = { challengeId: issue.body.challengeId, code: api.sent[0].code }
  const verify = (cookie) => api.browserWrite('/verify-email', { cookie, body })
  const login = await api.browserWrite('/login', { body: { email, password: PASSWORD } })
  assert.equal((await verify(login.headers.get('set-cookie').split(';')[0])).status, 422)
  assert.equal(
    (await api.browserWrite('/reset-password', { body: { ...body, email, password: replacement } }))
      .status,
    422,
  )
  assert.equal((await verify(cookie)).status, 200)
  assert.equal((await verify(cookie)).status, 422)
  assert.equal(await status(), undefined)
  time += 60000
  const reset = await resetProof(api, email)
  assert.equal((await api.browserWrite('/reset-password', { body: reset })).status, 200)
})

test('a verified signup can use either its case-insensitive username or its email', async (t) => {
  const api = await start(t)
  const email = 'named@example.test'
  const body = { ...(await api.credentials(email)), username: '  你好_Dev-9  ' }
  assert.equal((await api.browserWrite('/register', { body: { ...body, code: '' } })).status, 422)
  const first = await api.browserWrite('/register', { body })
  assert.equal(first.status, 200)
  assert.equal(first.body.account.username, '你好_Dev-9')
  const login = (identifier, password = PASSWORD) =>
    api.browserWrite('/login', { body: { identifier, password } })
  for (const identifier of ['  你好_dEV-9 ', email.toUpperCase()]) {
    const r = await login(identifier)
    assert.equal(r.status, 200)
    assert.deepEqual(r.body.account, first.body.account)
    const cookie = r.headers.get('set-cookie').split(';')[0]
    assert.deepEqual((await api.call(API, { cookie })).body.account, first.body.account)
  }
  const denied = await login('你好_dev-9', 'different secret')
  assert.equal(denied.status, 401)
  assert.deepEqual((await login('unknown')).body, denied.body)
  assert.equal((await login('named')).status, 401)
})

test('username validation and uniqueness are atomic and leave signup codes usable on conflict', async (t) => {
  const api = await start(t)
  const sign = (body, username) => api.browserWrite('/register', { body: { ...body, username } })
  const a = await api.credentials('one@example.test')
  const b = await api.credentials('two@example.test')
  for (const invalid of [
    false,
    {},
    'a',
    'mail@example.test',
    'two words',
    'x'.repeat(25),
    'x/y',
    '_name',
  ]) {
    const r = await sign(a, invalid)
    assert.equal(r.status, 400)
    assert.equal(r.body.error, 'invalid_username')
  }
  const results = await Promise.all([sign(a, 'Alice'), sign(b, 'ALICE')])
  const loser = results.findIndex((r) => r.status === 409)
  assert.notEqual(loser, -1)
  assert.equal(results[loser].body.error, 'username_taken')
  assert.equal(results[1 - loser].status, 200)
  assert.equal((await sign([a, b][loser], 'Other')).status, 200)
})

test('an existing account can set its own username once with a current session and password', async (t) => {
  const api = await start(t)
  const first = await api.register('first@example.test')
  const other = await api.register('other@example.test')
  const set = (cookie, sessionId, username, currentPassword = PASSWORD) =>
    api.browserWrite('/username', {
      cookie,
      headers: { 'x-kettu-session': sessionId },
      body: { username, currentPassword },
    })
  assert.equal((await set(undefined, first.sessionId, 'Alice')).status, 401)
  assert.equal((await set(other.cookie, first.sessionId, 'Alice')).status, 401)
  assert.equal((await set(first.cookie, first.sessionId, 'Alice', 'invalid password')).status, 403)
  assert.equal((await set(first.cookie, first.sessionId, 'Alice')).status, 200)
  assert.equal((await set(other.cookie, other.sessionId, 'alice')).status, 409)
  assert.equal((await set(first.cookie, first.sessionId, 'Bob')).status, 409)
  assert.equal((await api.call(API, { cookie: first.cookie })).body.account.username, 'Alice')
  assert.equal((await api.call(API, { cookie: other.cookie })).body.account.username, undefined)
  const byName = await api.browserWrite('/login', {
    body: { identifier: 'alice', password: PASSWORD },
  })
  assert.equal(byName.body.account.id, first.account.id)
  const byMail = await api.browserWrite('/login', {
    body: { email: first.account.email, password: PASSWORD },
  })
  assert.deepEqual(byName.body.account, byMail.body.account)
})

test('password limits are shared between email and username for the same account', async (t) => {
  const api = await start(t)
  const email = 'limits@example.test'
  const body = { ...(await api.credentials(email)), username: 'DevOne' }
  assert.equal((await api.browserWrite('/register', { body })).status, 200)
  const login = (identifier) =>
    api.browserWrite('/login', { body: { identifier, password: 'wrong secret' } })
  for (let i = 0; i < 10; i++) assert.equal((await login(i % 2 ? 'devone' : email)).status, 401)
  assert.equal((await login('DevOne')).status, 429)
  assert.equal((await login(email)).status, 429)
})

test('migration binds each browser origin to its own host and emails use the canonical site', async (t) => {
  const previousOrigin = 'https://previous.example.test'
  const api = await start(t, {
    previousOrigin,
    registration: {
      verify: async (_, { body }) =>
        Response.json({
          success: true,
          hostname: body.get('response'),
          action: 'signup',
        }),
    },
  })
  const signup = (host, origin, turnstile) =>
    new Promise((resolve, reject) => {
      const req = request(
        api.url + API + '/registration-code',
        {
          method: 'POST',
          headers: { host, origin, 'content-type': 'application/json' },
        },
        (res) => {
          res.resume()
          res.on('end', () => resolve(res.statusCode))
        },
      )
      req.on('error', reject)
      req.end(JSON.stringify({ email: 'demo@example.test', turnstile }))
    })
  const old = new URL(previousOrigin).host
  const current = new URL(ORIGIN).host
  assert.equal(await signup(old, ORIGIN, current), 403)
  assert.equal(await signup(current, previousOrigin, old), 403)
  assert.equal(await signup(old, previousOrigin, current), 403)
  assert.equal(await signup(old, previousOrigin, old), 200)
  assert.equal(api.sent[0].origin, ORIGIN)
  assert.throws(
    () =>
      createAccountService({
        origin: ORIGIN,
        previousOrigin: 'http://insecure.test',
        verifySecret: VERIFY_SECRET,
      }),
    /previous origin/i,
  )
})

test('Tutti rotates legacy cookies and checks both generations of tab identity', async (t) => {
  const api = await start(t)
  const email = 'migration@example.test'
  const first = await api.register(email)
  assert.match(first.cookie, /^__Host-tutti-workspace=/)
  const legacy = first.cookie.replace('__Host-tutti-workspace=', '__Host-kettu-workspace=')
  assert.equal((await api.call(API, { cookie: legacy })).status, 200)
  assert.equal((await api.call(API, { cookie: legacy + '; ' + first.cookie })).status, 401)
  for (const headers of [
    { 'x-tutti-session': 'wrong' },
    { 'x-kettu-session': 'wrong' },
    { 'x-tutti-session': first.sessionId, 'x-kettu-session': 'wrong' },
  ]) {
    assert.equal((await api.call(API, { cookie: legacy, headers })).status, 401)
  }
  const login = await api.browserWrite('/login', {
    cookie: legacy,
    body: { email, password: PASSWORD },
  })
  const cookies = login.headers.getSetCookie()
  assert.match(cookies[0], /^__Host-tutti-workspace=/)
  assert.match(cookies[1], /^__Host-kettu-workspace=; Path=\/; Max-Age=0;/)
  assert.equal((await api.call(API, { cookie: legacy })).status, 401)
})

test('mobile mail tickets are single-use, short-lived and tied to the address, site and action', async (t) => {
  let time = Date.now()
  let checks = 0
  const api = await start(t, {
    now: () => time,
    registration: {
      verify: async () => {
        checks++
        return Response.json({ success: false })
      },
    },
  })
  const headers = {
    'user-agent': 'Mozilla/5.0 (iPhone) Mobile/15E148',
    'sec-fetch-site': 'same-origin',
  }
  const email = 'mobile@example.test'
  const issue = (purpose = 'signup', options = {}) =>
    api.browserWrite('/mobile-ticket', { headers, body: { email, purpose }, ...options })
  const submit = (ticket, address = email, route = '/registration-code', client = headers) =>
    api.browserWrite(route, { headers: client, body: { email: address, mobileTicket: ticket } })
  assert.equal((await issue('signup', { headers: {} })).status, 403)
  assert.equal((await issue('signup', { origin: 'https://foreign.example' })).status, 403)
  assert.equal(
    (await issue('signup', { headers: { ...headers, 'sec-fetch-site': 'cross-site' } })).status,
    403,
  )
  assert.equal((await submit('bogus')).status, 403)
  const { ticket } = (await issue()).body
  assert.ok(ticket)
  assert.equal((await submit(ticket, 'other@example.test')).status, 403)
  assert.equal((await submit(ticket, email, '/reset-code')).status, 403)
  assert.equal((await submit(ticket, email, '/registration-code', {})).status, 403)
  assert.equal((await submit(ticket)).status, 200)
  assert.equal((await submit(ticket)).status, 403)
  const expired = (await issue('reset')).body.ticket
  time += 61_000
  assert.equal((await submit(expired, email, '/reset-code')).status, 403)
  assert.equal((await submit((await issue('reset')).body.ticket, email, '/reset-code')).status, 200)
  assert.equal(checks, 0)
  assert.equal(api.sent.length, 1)
  assert.equal((await api.issue('desktop@example.test', 'invalid')).status, 403)
  assert.equal(checks, 1)
})

test('update requests are owner-only, expire and target exactly one reporting daemon', async (t) => {
  let time = Date.now()
  const api = await start(t, { now: () => time, release: async () => 100 })
  const alice = await api.register('alice@example.test')
  const bob = await api.register('bob@example.test')
  const add = async (name) =>
    (await api.enroll(identity(name)((await api.enrollment(alice.cookie)).token))).body
  const a = await add('First')
  const b = await add('Second')
  const poll = (host, revision = 90, result, waiting) =>
    api.call(API + '/roster', {
      token: host.access_token,
      headers: {
        'x-tutti-revision': String(revision),
        ...(result && { 'x-tutti-result': result }),
        ...(waiting && { 'x-tutti-wait': waiting }),
      },
    })
  const request = (user) =>
    api.browserWrite('/update-computer', { cookie: user.cookie, body: { id: a.familyId } })
  const list = async () => (await api.call(API, { cookie: alice.cookie })).body.updates
  assert.equal((await request(alice)).status, 409)
  await poll(a)
  await poll(b, 100)
  assert.equal((await request(bob)).status, 404)
  assert.equal((await request(alice)).status, 200)
  assert.equal((await poll(b, 100)).body.updateRequest, undefined)
  const id = (await poll(a)).body.updateRequest
  assert.match(id, /^[0-9a-f-]{36}$/)
  assert.equal((await poll(a)).body.updateRequest, id)
  await poll(a, 90, undefined, '100:terminal')
  assert.equal((await list())[a.familyId].waiting, 'terminal')
  for (const invalid of ['99:terminal', '100:private', '100:tool:/etc/info']) {
    await poll(a, 90, undefined, invalid)
    assert.equal((await list())[a.familyId].waiting, undefined)
  }
  assert.equal((await poll(a, 90, id + ':deferred')).body.updateRequest, undefined)
  assert.equal((await list())[a.familyId].state, 'deferred')
  time += 31_000
  assert.equal((await request(alice)).status, 409)
  await poll(a)
  assert.equal((await request(alice)).status, 200)
  await poll(a, 100)
  assert.equal((await list())[a.familyId].state, 'current')
  assert.equal((await request(alice)).status, 409)
})

test('signed hosts automatically check newer releases without a browser or a terminal claim', async (t) => {
  let time = Date.now()
  let target = 100
  const receipts = []
  const api = await start(t, {
    now: () => time,
    release: async () => target,
    onUpdateStatus: (receipt) => receipts.push(receipt),
  })
  const user = await api.register('account@example.test')
  const host = (await api.enroll(identity('Linux')((await api.enrollment(user.cookie)).token))).body
  const signal = async (revision, result) =>
    (
      await api.call(API + '/roster', {
        token: host.access_token,
        headers: {
          'x-tutti-revision': String(revision),
          ...(result && { 'x-tutti-result': result }),
        },
      })
    ).body.updateRequest
  for (const revision of [0, 'invalid', 100, 100, 101])
    assert.equal(await signal(revision), undefined)
  const receipt = (revision) =>
    createHash('sha256')
      .update(revision + '/' + host.familyId)
      .digest('hex')
      .slice(0, 16)
  assert.deepEqual(receipts, [{ target: 100, state: 'current', receipt: receipt(100) }])
  const first = await signal(90)
  assert.match(first, /^[0-9a-f-]{36}$/)
  assert.equal(await signal(90), first)
  assert.equal(await signal(90, first + ':deferred'), undefined)
  time += 20_000
  assert.equal(await signal(90, first + ':deferred'), undefined)
  time += 11_000
  const next = await signal(90, first + ':deferred')
  assert.ok(next && next !== first)
  assert.equal(await signal(90, next + ':failed'), undefined)
  time += 60_000
  assert.equal(await signal(90), undefined)
  target = 102
  time += 6_000
  const latest = await signal(90)
  assert.ok(latest && latest !== next)
  assert.deepEqual(
    receipts.map((entry) => entry.state),
    ['current', 'pending', 'deferred', 'pending', 'failed', 'pending'],
  )
  assert.equal(await signal(102), undefined)
  assert.equal(await signal(102), undefined)
  assert.deepEqual(receipts.slice(5), [
    { target: 102, state: 'pending', receipt: receipt(102) },
    { target: 102, state: 'current', receipt: receipt(102) },
  ])
  target = null
  time += 6_000
  assert.equal(await signal(90), undefined)
})

test('a failed installer read never delivers an outstanding update or a matching validator', async (t) => {
  let time = Date.now()
  let missing = false
  const api = await start(t, {
    now: () => time,
    release: async () => {
      if (missing) throw new Error('Unavailable')
      return 100
    },
  })
  const user = await api.register('account@example.test')
  const host = (await api.enroll(identity('Linux')((await api.enrollment(user.cookie)).token))).body
  const poll = (tag) =>
    api.call(API + '/roster', {
      token: host.access_token,
      headers: { 'x-tutti-revision': '90', ...(tag && { 'if-none-match': tag }) },
    })
  const pending = await poll()
  assert.match(pending.body.updateRequest, UUID)
  const tag = pending.headers.get('etag')
  missing = true
  time += 6000
  const outage = await poll(tag)
  assert.equal(outage.status, 200)
  assert.equal(outage.body.updateRequest, undefined)
  missing = false
  time += 6000
  assert.equal((await poll()).body.updateRequest, pending.body.updateRequest)
})

test('only the owning session can claim a legacy update once and report its own failure', async (t) => {
  const api = await start(t, {
    release: async () => 100,
    releaseKey: async () => 'a'.repeat(59) + '=',
  })
  const owner = await api.register('alice@example.test')
  const other = await api.register('bob@example.test')
  const host = (await api.enroll(identity('Old')((await api.enrollment(owner.cookie)).token))).body
  const request = (user, extra = {}) =>
    api.browserWrite('/update-computer', {
      cookie: user.cookie,
      body: { id: host.familyId, ...extra },
    })
  await api.roster(host.access_token)
  assert.equal((await request(other, { legacy: 'terminal' })).status, 404)
  assert.equal((await request(owner)).status, 409)
  const result = await request(owner, { legacy: 'terminal' })
  assert.equal(result.status, 200)
  assert.equal(result.body.origin, ORIGIN)
  assert.match(result.body.job, UUID)
  assert.equal((await request(owner, { legacy: 'terminal' })).body.job, undefined)
  assert.equal((await api.roster(host.access_token)).body.updateRequest, undefined)
  assert.equal((await request(owner, { failed: 'another job' })).status, 409)
  assert.equal((await request(owner, { failed: result.body.job })).status, 200)
  const updates = (await api.call(API, { cookie: owner.cookie })).body.updates
  assert.equal(updates[host.familyId].state, 'failed')
})

test('a native sign-in binds only the new session and returns that account’s directory', async (t) => {
  const api = await start(t)
  const email = 'mobile@example.test'
  const me = await api.register(email)
  const machine = await api.enroll(identity('North')((await api.enrollment(me.cookie)).token))
  const deviceKey = randomBytes(32).toString('base64url')
  const login = (key) =>
    api.browserWrite('/login', { body: { identifier: email, password: PASSWORD, deviceKey: key } })
  assert.equal((await login('malformed')).status, 400)
  const result = await login(deviceKey)
  assert.equal(result.status, 200)
  assert.deepEqual(result.body.preferences, DEFAULT_PREFERENCES)
  assert.deepEqual(
    result.body.machines.map((row) => row.name),
    ['North'],
  )
  assert.equal((await api.roster(machine.body.access_token)).body.browsers.length, 1)
  const cookie = result.headers.get('set-cookie').split(';')[0]
  const rebind = await api.browserWrite('/device-key', {
    method: 'PUT',
    cookie,
    body: { key: randomBytes(32).toString('base64url') },
  })
  assert.equal(rebind.status, 409)
})

test('account preferences persist between logins, merge fields and reject local paths and secrets', async (t) => {
  const api = await start(t)
  const me = await api.register('prefs@example.test')
  const other = await api.register('other@example.test')
  const save = (body, id = me.sessionId) =>
    api.browserWrite('/preferences', {
      method: 'PUT',
      cookie: me.cookie,
      headers: { 'X-Tutti-Session': id },
      body,
    })
  assert.equal((await save({ fontSize: 12 }, other.sessionId)).status, 401)
  for (const bad of [
    { shellPath: '/bin/x' },
    { fontSize: 999 },
    { apiKey: 'no' },
    { indicators: ['anything'] },
    { fromComputer: true },
  ]) {
    assert.equal((await save(bad)).status, 400)
  }
  assert.equal((await save({ fontSize: 12, ctrlCopyPaste: true })).status, 200)
  assert.equal((await save({ tokenUnit: 'kmb' })).status, 200)
  const again = await api.browserWrite('/login', {
    body: { identifier: me.account.email, password: PASSWORD },
  })
  const read = async (cookie) => (await api.call(API, { cookie })).body.preferences
  assert.deepEqual(await read(again.headers.get('set-cookie').split(';')[0]), {
    ...DEFAULT_PREFERENCES,
    fontSize: 12,
    ctrlCopyPaste: true,
    tokenUnit: 'kmb',
  })
  assert.deepEqual(await read(other.cookie), DEFAULT_PREFERENCES)
})

test('memory defaults apply to existing accounts without overriding either switch', async (t) => {
  const dir = await mkdtemp(join(tmpdir(), 'tutti-memory-defaults-'))
  t.after(() => rm(dir, { recursive: true, force: true }))
  const store = join(dir, 'accounts.sqlite')
  const api = await start(t, { store })
  const me = await api.register('memory@example.test')
  const db = new DatabaseSync(store)
  t.after(() => db.close())
  const read = async (cookie) => (await api.call(API, { cookie })).body.preferences
  assert.deepEqual(await read(me.cookie), DEFAULT_PREFERENCES)
  for (const overrides of [{ fontSize: 13 }, { memoryEnabled: false }, { syncMemory: false }]) {
    db.prepare('INSERT OR REPLACE INTO preferences VALUES (?, ?)').run(
      me.account.id,
      JSON.stringify(overrides),
    )
    assert.deepEqual(await read(me.cookie), { ...DEFAULT_PREFERENCES, ...overrides })
  }
  const updated = await api.browserWrite('/preferences', {
    cookie: me.cookie,
    method: 'PUT',
    headers: { 'X-Tutti-Session': me.sessionId },
    body: { memoryEnabled: false },
  })
  const disabled = { memoryEnabled: false, syncMemory: false }
  assert.deepEqual(updated.body, disabled)
  const login = await api.browserWrite('/login', {
    body: { identifier: me.account.email, password: PASSWORD },
  })
  assert.deepEqual(await read(login.headers.get('set-cookie').split(';')[0]), disabled)
})

test('memory sync isolates accounts by default and respects an explicit opt-out', async (t) => {
  const api = await start(t)
  const a = await api.register('memory-a@example.test')
  const b = await api.register('memory-b@example.test')
  const write = (user, body, id = user.sessionId) =>
    api.browserWrite('/memory-index', {
      cookie: user.cookie,
      headers: { 'X-Tutti-Session': id },
      body,
    })
  const change = { removed: 'a'.repeat(64), restored: '' }
  const toggle = (syncMemory) =>
    api.browserWrite('/preferences', {
      cookie: a.cookie,
      method: 'PUT',
      headers: { 'X-Tutti-Session': a.sessionId },
      body: { syncMemory },
    })
  assert.equal((await write(a, {})).status, 200)
  assert.deepEqual((await toggle(false)).body, { memoryEnabled: true, syncMemory: false })
  assert.equal((await write(a, change)).status, 409)
  assert.equal((await write(b, {})).status, 200)
  assert.deepEqual((await toggle(true)).body, DEFAULT_PREFERENCES)
  assert.equal((await write(a, change, b.sessionId)).status, 401)
  assert.equal((await write(a, { ...change, body: 'secret' })).status, 400)
  assert.equal((await write(a, { ...change, removed: 'secret' })).status, 400)
  assert.equal((await write(a, change)).status, 200)
  assert.deepEqual((await write(a, {})).body.retired, [change.removed])
  assert.deepEqual((await write(b, {})).body.retired, [])
  assert.deepEqual((await write(a, { removed: '', restored: change.removed })).body.retired, [])
})

test('sidebar sync accepts only machine IDs owned by the signed-in account', async (t) => {
  const api = await start(t)
  const owner = await api.register('owner@example.test')
  const other = await api.register('other@example.test')
  const add = async (name) =>
    (await api.enroll(identity(name, false)((await api.enrollment(owner.cookie)).token))).body
      .familyId
  const first = await add('First')
  const second = await add('Second')
  const save = (user, body) =>
    api.browserWrite('/sidebar', {
      cookie: user.cookie,
      body,
      method: 'PUT',
      headers: { 'X-Tutti-Session': user.sessionId },
    })
  const layout = { machines: [second, first], projectSort: 'activity' }
  assert.equal((await save(other, layout)).status, 400)
  assert.equal((await save(owner, { machines: [first, first] })).status, 400)
  assert.equal((await save(owner, { path: '/private' })).status, 400)
  assert.equal((await save(owner, layout)).status, 200)
  assert.equal((await save(owner, { projectSort: 'manual' })).status, 200)
  const snapshot = (await api.call(API, { cookie: owner.cookie })).body
  assert.deepEqual(snapshot.sidebarLayout, { ...layout, projectSort: 'manual' })
  assert.deepEqual(snapshot.preferences, DEFAULT_PREFERENCES)
  assert.deepEqual(
    snapshot.machines.map((m) => m.id),
    layout.machines,
  )
  assert.equal((await api.call(API, { cookie: other.cookie })).body.sidebarLayout, undefined)
})

test('workspace administration is server-authorized, scoped and revokes disabled sessions', async (t) => {
  const app = await start(t, { bootstrapAdmin: 'owner@example.test' })
  const owner = await app.register('owner@example.test')
  const member = await app.register('user@example.test')
  const manage = (user, body, extra = {}) =>
    app.browserWrite('/manage', {
      cookie: user.cookie,
      headers: { 'x-tutti-session': user.sessionId },
      body,
      ...extra,
    })
  assert.equal((await manage(member, { action: 'overview' })).status, 403)
  assert.equal((await manage(owner, { action: 'overview' }, { headers: {} })).status, 401)
  assert.equal(
    (await manage(owner, { action: 'overview' }, { origin: 'https://other.example' })).status,
    403,
  )
  const panel = await manage(owner, { action: 'overview' })
  assert.equal(panel.status, 200)
  assert.equal(panel.body.users.length, 2)
  assert.equal(panel.body.users.find((u) => u.id === owner.account.id).role, 'admin')
  assert.equal(JSON.stringify(panel.body).includes(owner.sessionId), false)
  assert.equal(
    (await manage(owner, { action: 'role', id: owner.account.id, role: 'user' })).status,
    409,
  )
  assert.equal(
    (await manage(owner, { action: 'limit', id: member.account.id, limit: 1 })).status,
    200,
  )
  const machine = identity('host1', false)
  const linked = await app.enroll(machine((await app.enrollment(member.cookie)).token))
  assert.equal(linked.status, 200)
  assert.equal(
    (await app.enroll(identity('host2', false)((await app.enrollment(member.cookie)).token)))
      .status,
    409,
  )
  assert.equal(
    (await manage(owner, { action: 'disable', id: member.account.id, disabled: true })).status,
    200,
  )
  assert.equal((await app.call(API, { cookie: member.cookie })).status, 401)
  assert.equal((await app.roster(linked.body.access_token)).status, 401)
  assert.equal(
    (
      await app.browserWrite('/login', {
        body: { identifier: member.account.email, password: PASSWORD },
      })
    ).status,
    401,
  )
  assert.equal(
    (await manage(owner, { action: 'disable', id: member.account.id, disabled: false })).status,
    200,
  )
  assert.equal(
    (
      await app.browserWrite('/login', {
        body: { identifier: member.account.email, password: PASSWORD },
      })
    ).status,
    200,
  )
  assert.equal((await app.call(API, { cookie: member.cookie })).status, 401)
})

test('only administrators can use the market and submissions cannot claim official origin', async (t) => {
  const app = await start(t, { bootstrapAdmin: 'owner@example.test' })
  const owner = await app.register('owner@example.test'),
    user = await app.register('member@example.test')
  const run = (u, body) =>
    app.browserWrite('/manage', {
      cookie: u.cookie,
      headers: { 'x-tutti-session': u.sessionId },
      body,
    })
  const post = {
    action: 'submit',
    name: 'Test skill',
    kind: 'skill',
    description: 'Test entry',
    url: 'https://github.com/example/demo',
    version: '1.0.0',
    official: true,
  }
  for (const body of [post, { action: 'catalog' }, { action: 'official' }]) {
    assert.equal((await run(user, body)).status, 403)
  }
  assert.equal((await run(owner, { ...post, url: 'javascript:void(0)' })).status, 400)
  const entry = await run(owner, post)
  assert.equal(entry.status, 200)
  const id = entry.body.id
  assert.equal((await run(user, { action: 'review', id, state: 'published' })).status, 403)
  assert.equal(
    (await run(owner, { action: 'role', id: user.account.id, role: 'admin' })).status,
    200,
  )
  assert.equal((await run(user, { action: 'catalog' })).body.items.length, 0)
  assert.equal((await run(owner, { action: 'review', id, state: 'published' })).status, 200)
  const catalog = (await run(owner, { action: 'catalog' })).body
  assert.equal(catalog.items.length, 1)
  assert.equal(catalog.items[0].official, false)
  assert.equal((await run(owner, { action: 'review', id, state: 'hidden' })).status, 200)
  assert.equal((await run(user, { action: 'catalog' })).body.items.length, 0)
  assert.equal(
    (await run(owner, { action: 'role', id: user.account.id, role: 'user' })).status,
    200,
  )
  assert.equal((await run(user, { action: 'catalog' })).status, 403)
})

test('a released computer cannot carry its prior keys over to another account', async (t) => {
  const app = await start(t)
  const user = await app.register('old@example.test'),
    next = await app.register('next@example.test')
  const host = identity('shared', false)
  await app.enroll(host((await app.enrollment(user.cookie)).token))
  const { id } = (await app.call(API, { cookie: user.cookie })).body.machines[0]
  const unbind = (u, confirm) =>
    app.browserWrite('/manage', {
      cookie: u.cookie,
      headers: { 'x-tutti-session': u.sessionId },
      body: { action: 'unbindOwn', id, confirm },
    })
  assert.equal((await unbind(next, id)).status, 404)
  assert.equal((await unbind(user, '')).status, 400)
  assert.equal((await unbind(user, id)).status, 200)
  const token = (await app.enrollment(next.cookie)).token
  assert.equal((await app.enroll(host(token))).body.error, 'fresh_identity_required')
  assert.equal((await app.enroll(identity('shared', false)(token))).status, 200)
})

test('signup requires a single-use invite when enabled, without locking out existing users', async (t) => {
  const app = await start(t, { bootstrapAdmin: 'admin@example.test' })
  const admin = await app.register('admin@example.test')
  const manage = (body) =>
    app.browserWrite('/manage', {
      cookie: admin.cookie,
      headers: { 'x-tutti-session': admin.sessionId },
      body,
    })
  const email = 'join@example.test'
  const credentials = await app.credentials(email)
  const policy = {
    action: 'policy',
    registration: 'invite',
    maintenance: false,
    limit: 10,
    announcement: '',
  }
  assert.equal((await manage(policy)).status, 200)
  assert.equal((await app.issue('new@example.test')).status, 403)
  assert.equal((await app.browserWrite('/register', { body: credentials })).status, 403)
  const { invite } = (await manage({ action: 'invite' })).body
  assert.equal(
    (await app.browserWrite('/register', { body: { ...credentials, invite } })).status,
    200,
  )
  assert.equal(
    (
      await app.browserWrite('/registration-code', {
        body: { turnstile: 'valid', email: 'another@example.test', invite },
      })
    ).status,
    403,
  )
  assert.equal((await manage({ ...policy, registration: 'closed' })).status, 200)
  assert.equal((await app.call(API, { cookie: admin.cookie })).status, 200)
})

test('the public import accepts only explicitly official public entries', async () => {
  const { officialItems } = await import('./management.mjs')
  const item = {
    id: 'abc',
    name: 'a',
    description: 'b',
    kind: 'theme',
    official: true,
    visibility: 'public',
    mine: true,
  }
  assert.deepEqual(
    officialItems([
      item,
      { ...item, official: 'true' },
      { ...item, visibility: 'private' },
      { ...item, official: false },
      null,
    ]),
    [{ id: 'abc', name: 'a', description: 'b', kind: 'theme', version: '' }],
  )
})

test('a reset requested by an administrator sends proof to the member only', async (t) => {
  const api = await start(t, { bootstrapAdmin: 'owner@example.test' })
  const admin = await api.register('owner@example.test'),
    member = await api.register('member@example.test')
  const run = (u, body) =>
    api.browserWrite('/manage', {
      cookie: u.cookie,
      headers: { 'x-tutti-session': u.sessionId },
      body,
    })
  const body = { action: 'reset', id: member.account.id, language: 'zh-CN' }
  assert.equal((await run(member, body)).status, 403)
  const result = await run(admin, body)
  assert.equal(result.status, 200)
  assert.deepEqual(result.body, {})
  const mail = api.sent.at(-1)
  assert.equal(mail.email, member.account.email)
  assert.match(mail.resetChallenge, /^[A-Za-z0-9_-]{43}$/)
  const reset = await api.browserWrite('/reset-password', {
    body: {
      email: mail.email,
      code: mail.code,
      challengeId: mail.resetChallenge,
      password: PASSWORD + '!',
    },
  })
  assert.equal(reset.status, 200)
  assert.equal((await api.call(API, { cookie: member.cookie })).status, 401)
  assert.equal((await api.call(API, { cookie: admin.cookie })).status, 200)
})

test('role changes apply to an existing session and the management API rejects a missing tab binding', async (t) => {
  const api = await start(t, { bootstrapAdmin: 'owner@example.test' })
  const admin = await api.register('owner@example.test'),
    member = await api.register('member@example.test')
  const run = (u, body) =>
    api.browserWrite('/manage', {
      cookie: u.cookie,
      headers: { 'x-tutti-session': u.sessionId },
      body,
    })
  assert.equal(
    (await api.browserWrite('/manage', { cookie: admin.cookie, body: { action: 'overview' } }))
      .status,
    401,
  )
  for (const role of ['admin', 'user']) {
    assert.equal((await run(admin, { action: 'role', role, id: member.account.id })).status, 200)
    assert.equal((await run(member, { action: 'overview' })).status, role === 'admin' ? 200 : 403)
    assert.equal(
      Boolean((await api.call(API, { cookie: member.cookie })).body.admin),
      role === 'admin',
    )
  }
})

function oauthFixture() {
  let id = 17
  const oauth = {
    github: { id: 'test', secret: 'local-only' },
    google: { id: 'web', secret: 'local-only', androidId: 'android' },
    async fetch(url, options) {
      assert.equal(options.redirect, 'error')
      if (url === 'https://github.com/login/oauth/access_token') {
        assert.ok(options.body.get('code_verifier'))
        return Response.json({ access_token: 'dummy' })
      }
      assert.equal(options.headers.Authorization, 'Bearer dummy')
      if (url === 'https://api.github.com/user') return Response.json({ id, login: 'tester' })
      assert.equal(url, 'https://api.github.com/user/emails')
      return Response.json([{ email: 'user@example.com', primary: true, verified: true }])
    },
  }
  return {
    oauth,
    change: () => {
      id++
    },
  }
}

async function authorization(app, options = {}) {
  const verifier = randomBytes(32).toString('base64url')
  const challenge = createHash('sha256').update(verifier).digest('base64url')
  const { sessionId, cookie, ...rest } = options
  const opened = await app.browserWrite('/oauth/start', {
    cookie,
    headers: sessionId ? { 'x-tutti-session': sessionId } : {},
    body: { provider: 'github', client: 'web', action: 'login', challenge, ...rest },
  })
  assert.equal(opened.status, 200)
  const url = new URL(opened.body.url)
  assert.equal(url.hostname, 'github.com')
  assert.equal(url.searchParams.get('scope'), 'user:email')
  assert.equal(url.searchParams.get('code_challenge'), challenge)
  const state = url.searchParams.get('state')
  const callback = app.url + API + '/oauth/github/callback?code=fake&state=' + state
  const flowCookie = opened.headers.get('set-cookie')?.split(';')[0]
  const result = await fetch(callback, {
    redirect: 'manual',
    headers: flowCookie ? { cookie: flowCookie } : {},
  })
  assert.equal(result.status, 303)
  if (options.popup)
    assert.ok(result.headers.get('location').startsWith('/login#tutti-link=' + state + '='))
  const ticket = result.headers.get('location').split('=').at(-1)
  const finish = (patch = {}) =>
    app.browserWrite('/oauth/finish', {
      cookie,
      headers: sessionId ? { 'x-tutti-session': sessionId } : {},
      body: { verifier, ticket, ...patch },
    })
  return { callback, finish, ticket }
}

test('binds only after reauthentication and never merges by matching email', async (t) => {
  const fixture = oauthFixture()
  const app = await start(t, fixture)
  const user = await app.register('user@example.com')
  const headers = { 'x-tutti-session': user.sessionId }
  const same = await authorization(app)
  assert.equal((await same.finish()).status, 409)
  const linked = await authorization(app, {
    cookie: user.cookie,
    sessionId: user.sessionId,
    action: 'link',
    password: PASSWORD,
  })
  assert.equal((await linked.finish()).status, 200)
  const fresh = await authorization(app)
  const login = await fresh.finish()
  assert.equal(login.body.account.id, user.account.id)
  assert.equal((await fresh.finish()).status, 400)
  fixture.change()
  assert.equal((await (await authorization(app)).finish()).status, 409)
  assert.equal(
    (
      await app.browserWrite('/oauth/unlink', {
        cookie: user.cookie,
        headers,
        body: { provider: 'github', password: 'bad' },
      })
    ).status,
    403,
  )
  assert.equal(
    (
      await app.browserWrite('/oauth/unlink', {
        cookie: user.cookie,
        headers,
        body: { provider: 'github', password: PASSWORD },
      })
    ).status,
    200,
  )
})
test('isolates app handoffs, consumes login receipts once, and rejects invalid profile images', async (t) => {
  const app = await start(t, oauthFixture())
  const login = await authorization(app, { action: 'register' })
  const registered = await login.finish()
  assert.equal(registered.status, 200)
  const cookie = registered.headers.get('set-cookie').split(';')[0]
  const headers = { 'x-tutti-session': registered.body.sessionId }
  const write = (body) => app.browserWrite('/profile', { cookie, headers, body })
  assert.equal(
    (await write({ name: 'New name', avatarUrl: 'data:image/svg+xml;base64,AAAA' })).status,
    400,
  )
  assert.equal((await write({ name: 'New name', avatarUrl: null })).status, 200)
  assert.equal((await app.call(API, { cookie })).body.account.name, 'New name')
  const blocked = await authorization(app, { client: 'app' })
  assert.equal(
    (await blocked.finish({ verifier: randomBytes(32).toString('base64url') })).status,
    400,
  )
  const appLogin = await authorization(app, { client: 'app' })
  const installed = await appLogin.finish({ deviceKey: publicX25519() })
  assert.equal(installed.body.account.id, registered.body.account.id)
  assert.equal((await appLogin.finish()).status, 400)
})

test('checks Google issuer, signature, audience, nonce, device client and proof before opening a session', async (t) => {
  const keys = generateKeyPairSync('rsa', { modulusLength: 2048 })
  let idToken
  const app = await start(t, {
    oauth: {
      google: {
        id: 'web',
        secret: 'dummy',
        desktopId: 'desktop',
        desktopSecret: 'dummy',
        androidId: 'android',
      },
      async fetch(url, options) {
        assert.equal(options.redirect, 'error')
        if (url === 'https://www.googleapis.com/oauth2/v3/certs')
          return Response.json({
            keys: [
              { ...keys.publicKey.export({ format: 'jwk' }), kid: 'a', alg: 'RS256', use: 'sig' },
            ],
          })
        assert.equal(url, 'https://oauth2.googleapis.com/token')
        assert.ok(options.body.get('code_verifier'))
        return Response.json({ id_token: idToken })
      },
    },
  })
  const jwt = (nonce, patch) => {
    const encode = (value) => Buffer.from(JSON.stringify(value)).toString('base64url')
    const iat = Math.floor(Date.now() / 1000)
    const part =
      encode({ alg: 'RS256', kid: 'a' }) +
      '.' +
      encode({
        nonce,
        sub: '123456',
        iss: 'https://accounts.google.com',
        aud: 'web',
        email: 'user@gmail.com',
        email_verified: true,
        iat,
        exp: iat + 600,
        ...patch,
      })
    return part + '.' + sign('sha256', Buffer.from(part), keys.privateKey).toString('base64url')
  }
  async function open(client, action = 'login') {
    const verifier = randomBytes(32).toString('base64url')
    const challenge = createHash('sha256').update(verifier).digest('base64url')
    const start = await app.browserWrite('/oauth/start', {
      body: { client, provider: 'google', challenge, action, port: 24530 },
    })
    assert.equal(start.status, 200)
    const { state, url, nonce } = start.body
    const finish = (body) =>
      app.browserWrite('/oauth/finish', { body: { ticket: state, verifier, ...body } })
    return {
      state,
      nonce: nonce ?? new URL(url).searchParams.get('nonce'),
      finish,
      cookie: start.headers.get('set-cookie')?.split(';')[0],
    }
  }
  const web = await open('web', 'register')
  const callback = app.url + API + '/oauth/google/callback?code=one&state=' + web.state
  assert.equal((await fetch(callback, { redirect: 'manual' })).status, 403)
  const redirected = await fetch(callback, { redirect: 'manual', headers: { cookie: web.cookie } })
  assert.equal(redirected.status, 303)
  assert.equal(
    (await fetch(callback, { redirect: 'manual', headers: { cookie: web.cookie } })).status,
    400,
  )
  idToken = jwt(web.nonce, { picture: 'https://lh3.googleusercontent.com.invalid/a/photo' })
  const user = await web.finish({ ticket: redirected.headers.get('Location').split('=').at(-1) })
  assert.equal(user.status, 200)
  assert.equal(JSON.stringify(user.body).includes(idToken), false)
  const cookie = user.headers.get('set-cookie').split(';')[0]
  const photo = async () => (await app.call(API, { cookie })).body.identities[0].pictureKey
  assert.equal(await photo(), undefined)

  for (const patch of [
    { aud: 'other' },
    { iss: 'foreign' },
    { nonce: 'wrong' },
    { exp: 0 },
    { azp: 'unknown' },
  ]) {
    const pending = await open('android')
    const rejected = await pending.finish({ idToken: jwt(pending.nonce, patch) })
    assert.equal(rejected.status, 401)
    assert.equal(rejected.headers.get('set-cookie'), null)
  }
  const bad = await open('android')
  assert.equal((await bad.finish({ idToken: jwt(bad.nonce) + 'xxx' })).status, 401)
  const android = await open('android')
  const result = await android.finish({
    idToken: jwt(android.nonce, {
      azp: 'android',
      email: 'changed@gmail.com',
      picture: 'https://lh3.googleusercontent.com/a/valid=s96-c',
    }),
    deviceKey: publicX25519(),
  })
  assert.equal(result.body.account.id, user.body.account.id)
  const googleKey = await photo()
  assert.match(googleKey, /^[\w-]{43}$/)
  assert.equal(JSON.stringify(result.body).includes('googleusercontent.com'), false)

  assert.equal((await android.finish({ idToken: jwt(android.nonce) })).status, 400)
  const desktop = await open('desktop')
  idToken = jwt(desktop.nonce, { aud: 'desktop' })
  assert.equal((await desktop.finish({ code: 'two' })).body.account.id, user.body.account.id)
  assert.equal(await photo(), googleKey)
})

test('a pending social registration cannot bypass a policy change or claim a reserved admin email', async (t) => {
  const app = await start(t, { ...oauthFixture(), bootstrapAdmin: 'owner@example.test' })
  const admin = await app.register('owner@example.test')
  const pending = await authorization(app, { action: 'register' })
  const control = (body) =>
    app.browserWrite('/manage', {
      cookie: admin.cookie,
      headers: { 'x-tutti-session': admin.sessionId },
      body,
    })
  const policy = {
    action: 'policy',
    registration: 'closed',
    limit: 5,
    maintenance: false,
    announcement: '',
  }
  assert.equal((await control(policy)).status, 200)
  assert.equal((await pending.finish()).status, 403)
  assert.equal((await control({ action: 'overview' })).body.users.length, 1)
  const other = await start(t, { ...oauthFixture(), bootstrapAdmin: 'user@example.com' })
  assert.equal((await (await authorization(other, { action: 'register' })).finish()).status, 409)
})

test('imports only a bound identity photo and protects a manual choice against late imports', async (t) => {
  const fixture = oauthFixture()
  const read = fixture.oauth.fetch
  let downloads = 0
  fixture.oauth.fetch = async (url, options) => {
    if (!String(url).includes('avatars.githubusercontent.com')) return read(url, options)
    assert.equal(String(url), 'https://avatars.githubusercontent.com/u/17?s=192')
    assert.equal(options.redirect, 'error')
    assert.equal(new Headers(options.headers).has('Authorization'), false)
    downloads++
    if (downloads === 2)
      return new Response('untrusted', { headers: { 'Content-Type': 'image/svg+xml' } })
    if (downloads === 3)
      return new Response('large', {
        headers: { 'Content-Type': 'image/jpeg', 'Content-Length': '9999999' },
      })
    return new Response(Buffer.from([137, 80, 78, 71, 13, 10, 26, 10, 0, 0, 0, 0]), {
      headers: { 'Content-Type': 'image/png' },
    })
  }
  const app = await start(t, fixture)
  const user = await app.register('user@example.com')
  const { cookie, sessionId } = user
  const headers = { 'x-tutti-session': sessionId }
  const snapshot = async () => (await app.call(API, { cookie })).body
  const post = (path, body) => app.browserWrite(path, { cookie, headers, body })
  const link = await authorization(app, {
    cookie,
    sessionId,
    action: 'link',
    password: PASSWORD,
    popup: true,
  })
  const redirect = await link.finish()
  assert.equal(redirect.status, 200)
  const key = (await snapshot()).identities[0].pictureKey
  assert.match(key, /^[\w-]{43}$/)
  const input = { provider: 'github', pictureKey: key }
  const image = async () =>
    fetch(app.url + API + '/profile/avatar', {
      method: 'POST',
      headers: { cookie, ...headers, Origin: ORIGIN, 'Content-Type': 'application/json' },
      body: JSON.stringify(input),
    })
  assert.equal((await post('/profile/avatar', { ...input, provider: 'google' })).status, 409)
  assert.equal((await post('/profile/avatar', { ...input, pictureKey: 'wrong' })).status, 409)
  assert.equal((await app.browserWrite('/profile/avatar', { cookie, body: input })).status, 401)
  assert.equal(downloads, 0)
  const sample = await image()
  assert.equal(sample.status, 200)
  assert.equal(sample.headers.get('content-type'), 'image/png')
  await sample.arrayBuffer()
  assert.equal((await image()).status, 502)
  assert.equal((await image()).status, 502)
  const jpeg = (n) => {
    const data = Buffer.alloc(36, n)
    Buffer.from([255, 216, 255, 192, 0, 17, 8, 0, 96, 0, 96]).copy(data)
    data.writeUInt16BE(0xffd9, 34)
    return 'data:image/jpeg;base64,' + data.toString('base64')
  }
  const imported = { avatarOrigin: 'github', pictureKey: key, avatarUrl: jpeg(1) }
  const automatic = () => post('/profile', { ...imported, automatic: true })
  assert.equal((await post('/profile', { name: 'Z', avatarUrl: null })).status, 200)
  assert.equal((await automatic()).status, 200)
  assert.equal((await snapshot()).account.name, 'Z')
  assert.equal((await snapshot()).account.avatarUrl, jpeg(1))
  assert.equal((await post('/profile', { name: 'User', avatarUrl: jpeg(2) })).status, 200)
  assert.equal((await automatic()).status, 409)
  assert.equal((await snapshot()).account.avatarUrl, jpeg(2))
  assert.equal((await post('/profile', { ...imported, name: 'New' })).status, 200)
  assert.equal((await snapshot()).avatarOrigin, 'github')
  assert.equal((await snapshot()).hasCustomAvatar, true)
  assert.equal(
    (await post('/oauth/unlink', { provider: 'github', password: PASSWORD })).status,
    200,
  )
  assert.equal((await snapshot()).account.avatarUrl, jpeg(2))
  assert.equal((await image()).status, 409)
  assert.equal(
    (await post('/profile', { name: 'User', avatarOrigin: 'none', avatarUrl: null })).status,
    200,
  )
  assert.equal((await snapshot()).avatarOrigin, 'none')
  assert.equal((await snapshot()).hasCustomAvatar, false)
})

test('relay admission is single-use, operator-only and scoped per node and tenant', async (t) => {
  let clock = Date.now()
  const api = await start(t, { bootstrapAdmin: 'owner@example.test', now: () => clock })
  const admin = await api.register('owner@example.test')
  const member = await api.register('member@example.test')
  const manage = (user, body) =>
    api.browserWrite('/manage', {
      cookie: user.cookie,
      headers: { 'x-tutti-session': user.sessionId },
      body,
    })
  const add = { action: 'relayCreate', label: 'east', name: 'East', priority: 20 }
  const connect = (token, secret) =>
    api.call(API + '/relay-nodes/claim', {
      method: 'POST',
      token,
      body: { secret, domain: 'east.relay.sparkon.cn' },
    })
  const secret = randomBytes(32).toString('base64url')
  assert.equal((await manage(member, add)).status, 403)
  for (const label of ['127.0.0.1', 'x.example.org', 'bad/path', '-bad', 'a\n', 'a;id']) {
    assert.equal((await manage(admin, { ...add, label })).status, 400)
  }
  const { token, id } = (await manage(admin, add)).body
  assert.match(token, /^[\w-]{43}$/)
  assert.equal((await manage(admin, add)).status, 409)
  const claim = await connect(token, secret)
  assert.equal(claim.status, 200)
  assert.equal(claim.body.domain, 'east.relay.sparkon.cn')
  assert.equal((await connect(token, secret)).status, 401)
  const beat = (token) =>
    api.call(API + '/relay-nodes/heartbeat', {
      method: 'POST',
      token,
      body: { version: '0.1.8', ready: true, connections: 2, bytes: 25, load: 0.3, memory: 512 },
    })
  assert.equal((await beat(token)).status, 401)
  const grant = async (user = member) =>
    (await api.browserWrite('/relay-token', { cookie: user.cookie, body: {} })).body
  assert.equal((await grant()).relays, undefined)
  assert.equal((await beat(secret)).status, 200)
  const signHost = identity('Host')
  const proof = signHost((await api.enrollment(member.cookie)).token)
  const machine = (await api.enroll(proof)).body
  const directory = (previous) =>
    api.call(API, {
      cookie: member.cookie,
      headers: {
        'x-tutti-directory': previous?.headers.get('x-tutti-directory') ?? '1',
        ...(previous && { 'if-none-match': previous.headers.get('etag') }),
      },
    })
  const before = await directory()
  const roster = await api.call(API + '/roster', {
    token: machine.access_token,
    headers: {
      'x-tutti-legs': JSON.stringify({
        [id]: 15,
        main: 245,
        active: { [id]: 3, main: 1, fake: 5 },
      }),
    },
  })
  const delta = await directory(before)
  const full = await directory()
  const jsonTag = (value) =>
    '"' + createHash('sha256').update(JSON.stringify(value)).digest('base64url') + '"'
  const { relays, mainLegs, ...stable } = full.body
  const directoryTag = jsonTag(stable)
  const snapshotTag = jsonTag(full.body)
  assert.equal(directoryTag, before.headers.get('x-tutti-directory'))
  assert.equal(directoryTag, full.headers.get('x-tutti-directory'))
  assert.equal(snapshotTag, full.headers.get('etag'))
  assert.notEqual(snapshotTag, before.headers.get('etag'))
  assert.deepEqual(mainLegs, { [proof.relayId]: 245 })
  assert.equal(delta.status, 200)
  assert.equal(delta.headers.has('etag'), false)
  assert.equal(delta.headers.get('cache-control'), 'no-store')
  assert.deepEqual(delta.body, { directoryTag, snapshotTag, relays, mainLegs })
  assert.equal((await directory(full)).status, 304)
  const statistics = (await manage(admin, { action: 'relayList' })).body
  assert.equal(statistics.nodes[0].active, 3)
  assert.equal(statistics.primaryActive, 1)
  const sibling = (
    await api.enroll(identity('Peer', false)((await api.enrollment(member.cookie)).token))
  ).body
  const expanded = await directory(full)
  assert.equal(expanded.body.machines.length, 2)
  const isolated = (
    await api.enroll(identity('Other', false)((await api.enrollment(admin.cookie)).token))
  ).body
  const peers = await api.roster(sibling.access_token)
  assert.deepEqual(peers.body.mainLegs, { [proof.relayId]: 245 })
  assert.deepEqual(peers.body.relays[0].hosts, { [proof.relayId]: 15 })
  assert.equal(peers.body.relays[0].online, true)
  assert.deepEqual(roster.body.relays[0].hosts, {})
  assert.deepEqual(roster.body.mainLegs, {})
  const foreign = await api.roster(isolated.access_token)
  assert.deepEqual(foreign.body.relays[0].hosts, {})
  assert.deepEqual(foreign.body.mainLegs, {})
  assert.notEqual(peers.body.relays[0].token, roster.body.relays[0].token)
  assert.equal((await manage(member, { action: 'relayList' })).status, 403)
  assert.equal(
    (
      await manage(admin, {
        action: 'relayUpdate',
        id,
        priority: 20,
        enabled: true,
        bulk: true,
        draining: true,
      })
    ).status,
    200,
  )
  assert.equal((await grant()).relays, undefined)
  const cleared = await directory(expanded)
  assert.deepEqual(cleared.body, {
    directoryTag: expanded.headers.get('x-tutti-directory'),
    snapshotTag: expanded.headers.get('x-tutti-directory'),
    relays: [],
    mainLegs: {},
  })
  const drain = await api.roster(sibling.access_token)
  assert.deepEqual(drain.body.relays[0].hosts, {})
  assert.equal(drain.body.relays[0].online, false)
  assert.notEqual(drain.headers.get('etag'), peers.headers.get('etag'))
  assert.equal(
    (
      await manage(admin, {
        action: 'relayUpdate',
        id,
        priority: 20,
        enabled: true,
        draining: false,
      })
    ).status,
    200,
  )
  const relay = (await grant()).relays[0]
  assert.equal(relay.bulk, true)
  assert.equal(relay.penaltyMs, 0)
  assert.equal(relay.active, undefined)
  assert.equal(relay.hosts[proof.relayId], 15)
  assert.equal((await grant()).mainLegs[proof.relayId], 245)
  assert.deepEqual((await grant(admin)).mainLegs, {})
  await api.call(API + '/roster', {
    token: machine.access_token,
    headers: { 'x-tutti-legs': '{}' },
  })
  assert.deepEqual((await grant()).relays[0].hosts, {})
  assert.deepEqual((await grant(admin)).relays[0].hosts, {})
  assert.notEqual(roster.body.relays[0].token, relay.token)
  assert.equal((await api.verifyRelay(relay.token)).status, 401)
  const { createPublicKey, verify } = await import('node:crypto')
  const key = createPublicKey({
    format: 'jwk',
    key: { kty: 'OKP', crv: 'Ed25519', x: claim.body.publicKey },
  })
  const [, payload, signature] = relay.token.split('.')
  assert.ok(
    verify(
      null,
      Buffer.from('kettu-relay-token/1\n' + payload),
      key,
      Buffer.from(signature, 'base64url'),
    ),
  )
  const panel = await manage(admin, { action: 'relayList' })
  assert.equal(panel.body.nodes[0].connections, 2)
  for (const v of [secret, token, relay.token, 'PRIVATE KEY'])
    assert.ok(!JSON.stringify(panel.body).includes(v))
  const poll = (token, tag) =>
    api.call(API + '/roster', {
      token,
      headers: {
        'if-none-match': tag,
        'x-tutti-legs': JSON.stringify({ [id]: 23, main: 56 }),
      },
    })
  const current = await api.roster(machine.access_token)
  const tag = current.headers.get('etag')
  clock += 10_000
  assert.equal((await poll(machine.access_token, tag)).status, 304)
  assert.equal((await grant()).relays[0].hosts[proof.relayId], 23)
  clock += 46_000
  const rotated = await poll(machine.access_token, tag)
  assert.equal(rotated.status, 200)
  assert.notEqual(rotated.body.relays[0].token, current.body.relays[0].token)
  clock += 1000
  const next = (await api.enroll(signHost((await api.enrollment(member.cookie)).token))).body
  assert.deepEqual((await grant()).relays[0].hosts, {})
  const prior = rotated.headers.get('etag')
  assert.equal((await poll(machine.access_token, prior)).status, 401)
  const rebound = await poll(next.access_token, prior)
  assert.equal(rebound.status, 200)
  assert.notEqual(rebound.body.relays[0].token, rotated.body.relays[0].token)
  assert.equal(
    (await manage(admin, { action: 'relayUpdate', id, enabled: false, priority: 10 })).status,
    200,
  )
  assert.equal((await grant()).relays, undefined)
  assert.equal((await api.roster(next.access_token)).body.relays, undefined)
  assert.equal((await manage(admin, { action: 'relayDelete', id })).status, 200)
  assert.equal((await beat(secret)).status, 401)
  const pending = (await manage(admin, add)).body
  clock += 601000
  assert.equal((await connect(pending.token, secret)).status, 401)
})

test('only enrolled public IPv4 relays enter the browser connection policy', async (t) => {
  const api = await start(t, { bootstrapAdmin: 'owner@example.test' })
  const admin = await api.register('owner@example.test')
  const manage = async (body) =>
    api.browserWrite('/manage', {
      cookie: admin.cookie,
      headers: { 'x-tutti-session': admin.sessionId },
      body,
    })
  const add = (address) =>
    manage({ action: 'relayCreate', mode: 'ip', address, name: 'West', priority: 50 })
  const policy = async (cookie = admin.cookie) =>
    fetch(api.url + API + '/relay-network', { headers: { cookie } })
  assert.equal((await policy('')).status, 401)
  for (const ip of [
    '127.0.0.1',
    '10.0.0.1',
    '169.254.169.254',
    '100.64.0.1',
    '172.31.0.1',
    '192.168.1.2',
    '203.0.113.2',
    '1.1.1.1:444',
    '1.1.1.1/',
    '1.01.1.1',
    '224.0.0.1',
    '::1',
  ]) {
    assert.equal((await add(ip)).status, 400, ip)
  }
  const address = '8.8.8.8'
  const {
    body: { id, token },
  } = await add(address)
  assert.match(token, /^[\w-]{43}$/)
  assert.equal((await add(address)).status, 409)
  const secret = randomBytes(32).toString('base64url')
  const claim = (domain, grant = token) =>
    api.call(API + '/relay-nodes/claim', {
      method: 'POST',
      token: grant,
      body: { secret, domain },
      headers: { 'x-real-ip': '8.8.4.4' },
    })
  const prepare = (token) =>
    api.call(API + '/relay-nodes/prepare', { method: 'POST', token, body: {} })
  assert.equal((await prepare(secret)).status, 401)
  assert.equal((await prepare(token)).body.domain, address)
  assert.equal((await claim('1.1.1.1')).status, 401)
  assert.equal((await claim(address)).body.domain, address)
  assert.equal((await claim(address)).status, 401)
  assert.equal((await prepare(token)).status, 401)
  assert.doesNotMatch((await policy()).headers.get('content-security-policy'), /8\.8\.8\.8/)
  const beat = await api.call(API + '/relay-nodes/heartbeat', {
    method: 'POST',
    token: secret,
    body: { ready: true, version: '0.1.8' },
  })
  assert.equal(beat.status, 200)
  const headers = (await policy()).headers
  const csp = headers.get('content-security-policy')
  assert.match(csp, /default-src 'none'/)
  assert.ok(csp.includes('wss://8.8.8.8/v1/hosts/'))
  assert.ok(csp.includes('https://8.8.8.8/v1/ping'))
  assert.ok(!csp.includes('*'))
  assert.match(headers.get('cache-control'), /no-store/)
  const grant = await api.browserWrite('/relay-token', { cookie: admin.cookie, body: {} })
  assert.equal(grant.body.relays[0].url, 'https://' + address)
  assert.equal(
    (await manage({ action: 'relayUpdate', id, priority: 50, enabled: false })).status,
    200,
  )
  assert.doesNotMatch((await policy()).headers.get('content-security-policy'), /8\.8\.8\.8/)
  const auto = await add('')
  assert.equal(auto.status, 200)
  assert.equal((await prepare(auto.body.token)).body.domain, 'auto')
  // The test listener is loopback and cannot supply a public address even with spoofed forwarding headers.
  assert.equal((await claim('auto', auto.body.token)).status, 400)
})

test('market refresh follows only public cursors and publishes complete snapshots atomically', async () => {
  const { createMarketMirror } = await import('./management.mjs')
  let now = 100000
  const row = {
    id: 'a',
    name: 'A',
    description: 'x',
    kind: 'theme',
    official: true,
    visibility: 'public',
  }
  const calls = []
  const replies = []
  const mirror = createMarketMirror({
    now: () => now,
    request: async (url, options) => {
      assert.equal(url.origin, 'https://www.kettu.sh')
      assert.equal(url.pathname, '/api/v1/marketplace/directory')
      assert.equal(options.redirect, 'error')
      assert.equal(options.credentials, 'omit')
      calls.push(url.searchParams.get('cursor'))
      return Response.json(replies.shift())
    },
  })
  replies.push(
    { items: [row, { ...row, id: 'private', visibility: 'private' }], next: 'opaque+/=' },
    {
      items: [row, { ...row, id: 'b', version: '1.2.3', kind: 'mcp-server', official: false }],
      next: null,
    },
  )
  const [first, same] = await Promise.all([mirror(), mirror()])
  assert.deepEqual(first, same)
  assert.deepEqual(calls, [null, 'opaque+/='])
  assert.deepEqual(
    first.items.map((i) => i.id),
    ['a', 'b'],
  )
  assert.equal(first.items[1].kind, 'mcp')
  assert.equal(first.items[1].official, false)
  assert.equal(first.stale, false)
  now += 61000
  replies.push({ items: [], next: 'a' }, { items: [], next: 'a' })
  const stale = await mirror()
  assert.equal(stale.stale, true)
  assert.equal(stale.checkedAt, first.checkedAt)
  assert.deepEqual(stale.items, first.items)
  now += 61000
  replies.push({ items: [{ ...row, id: 'c' }], next: null })
  const replaced = await mirror()
  assert.deepEqual(
    replaced.items.map((i) => i.id),
    ['c'],
  )
  assert.equal(replaced.stale, false)
  assert.equal(replaced.checkedAt, now)
})

test('a failed initial marketplace sync is distinct from an empty successful response', async () => {
  const { createMarketMirror } = await import('./management.mjs')
  const mirror = createMarketMirror({
    request: async () => Response.json({ items: [], next: 'https://example.test/' }),
  })
  assert.deepEqual(await mirror(), { items: [], checkedAt: null, stale: true })
})

test('signed-in workspaces can read the public mirror without access to market administration', async (t) => {
  let calls = 0
  const app = await start(t, {
    marketRequest: async (url, options) => {
      calls++
      assert.equal(url.origin, 'https://www.kettu.sh')
      assert.equal(new Headers(options.headers).has('authorization'), false)
      return Response.json({
        items: [
          {
            id: 'pack',
            name: 'Pack',
            kind: 'avatar-pack',
            handle: 'kettu-labs',
            description: 'Avatar',
            visibility: 'public',
            official: true,
            callerSecret: 'private',
          },
          {
            id: 'sample-card',
            name: 'Sample',
            kind: 'card',
            handle: 'author',
            description: 'Shows a schedule',
            visibility: 'public',
            official: false,
            page: 'not part of the directory',
          },
          { id: 'local', name: 'Draft', kind: 'skill', visibility: 'private', official: true },
          {
            id: 'community',
            name: 'Repo',
            kind: 'skill',
            description: 'A',
            visibility: 'public',
            official: false,
            handle: 'someone',
            version: '1.2.0',
            locales: { 'zh-CN': { title: '中文', private: 'hidden' } },
          },
        ],
      })
    },
  })
  const u = await app.register('member@example.test')
  const read = (session) =>
    app.browserWrite('/market-directory', {
      cookie: u.cookie,
      headers: { 'x-tutti-session': session },
      body: {},
    })
  assert.equal((await read('wrong')).status, 401)
  assert.equal(calls, 0)
  const res = await read(u.sessionId)
  assert.equal(res.status, 200)
  assert.equal(JSON.stringify(res.body).includes('not part of the directory'), false)
  assert.deepEqual(
    res.body.items.map((i) => [i.id, i.official]),
    [
      ['pack', true],
      ['sample-card', false],
      ['community', false],
    ],
  )
  assert.deepEqual(res.body.items.find((i) => i.id === 'community').locales, {
    'zh-CN': { title: '中文' },
  })
  assert.equal('callerSecret' in res.body.items[0], false)
  assert.equal(
    (
      await app.browserWrite('/manage', {
        cookie: u.cookie,
        headers: { 'x-tutti-session': u.sessionId },
        body: { action: 'directory' },
      })
    ).status,
    403,
  )
  assert.equal(calls, 1)
})

test('signing out during a market read withholds the pending response', async (t) => {
  let resume
  const pending = new Promise((resolve) => {
    resume = resolve
  })
  let requested
  const loading = new Promise((resolve) => {
    requested = resolve
  })
  const api = await start(t, {
    marketRequest: async () => {
      requested()
      await pending
      return Response.json({ items: [], total: 0 })
    },
  })
  const { sessionId, cookie } = await api.register('member@example.test')
  const read = api.browserWrite('/market-directory', {
    cookie,
    headers: { 'x-tutti-session': sessionId },
    body: {},
  })
  await loading
  const logout = await api.browserWrite('/logout', { cookie })
  resume()
  assert.equal(logout.status, 200)
  assert.equal((await read).status, 401)
})

test('a short directory or a changing total cannot replace the saved snapshot', async () => {
  const { createMarketMirror } = await import('./management.mjs')
  const db = new DatabaseSync(':memory:')
  let time = 1_000_000
  const item = {
    id: 'one',
    name: 'One',
    kind: 'skill',
    official: true,
    visibility: 'public',
    description: 'Safe',
  }
  const pages = [
    { items: [item], total: 1 },
    { items: [item], total: 2, next: 'next' },
    { items: [], total: 2 },
    { items: [item], total: 2, next: 'next' },
    { items: [], total: 1 },
    { items: [] },
    { items: [item], total: 2, next: 'next' },
    { items: [item], total: 2 },
  ]
  const request = async () => Response.json(pages.shift())
  try {
    const read = createMarketMirror({ now: () => time, db, request })
    const initial = await read()
    assert.equal(initial.stale, false)
    for (let i = 0; i < 4; i++) {
      time += 300_000
      const current = await read()
      assert.deepEqual(current, { ...initial, stale: true })
    }
    const restarted = createMarketMirror({
      now: () => time,
      db,
      request: async () => Response.error(),
    })
    assert.deepEqual(await restarted(), { ...initial, stale: true })
  } finally {
    db.close()
  }
})

test('the market cache refreshes without open pages and stops before closing storage', async (t) => {
  const { createMarketMirror } = await import('./management.mjs')
  const db = new DatabaseSync(':memory:')
  t.mock.timers.enable({ apis: ['setTimeout', 'Date'], now: 1_000_000 })
  let calls = 0
  let lastSignal
  let complete
  let skew = 0
  const read = createMarketMirror({
    db,
    now: () => Date.now() - skew,
    request: async (_url, { signal }) => {
      lastSignal = signal
      calls++
      if (calls === 3)
        await new Promise((resolve) => {
          complete = resolve
        })
      return Response.json({
        total: 1,
        items: [
          {
            id: 'item',
            name: 'Item',
            description: 'Public',
            kind: 'workflow',
            official: false,
            visibility: 'public',
            version: 'v' + calls,
          },
        ],
      })
    },
  })
  try {
    assert.equal(calls, 0)
    read.start()
    read.start()
    await new Promise((resolve) => setImmediate(resolve))
    assert.equal(calls, 1)
    assert.equal((await read()).items[0].version, 'v1')
    t.mock.timers.tick(300_000)
    await new Promise((resolve) => setImmediate(resolve))
    assert.equal(calls, 2)
    assert.equal((await read()).items[0].version, 'v2')
    skew = 600_000
    t.mock.timers.tick(300_000)
    assert.equal(calls, 3)
    const current = read()
    read.stop()
    assert.equal(lastSignal.aborted, true)
    complete()
    assert.equal((await current).items[0].version, 'v2')
    t.mock.timers.tick(600_000)
    assert.equal(calls, 3)
    assert.equal(
      JSON.parse(db.prepare('SELECT items FROM public_market_snapshot').get().items)[0].version,
      'v2',
    )
  } finally {
    db.close()
  }
})

test('the public index remains readable during a stalled background refresh', async (t) => {
  const { createMarketMirror } = await import('./management.mjs')
  t.mock.timers.enable({ apis: ['Date', 'setTimeout'], now: 10_000_000 })
  let n = 0
  let finish
  const read = createMarketMirror({
    request: async () => {
      n++
      if (n === 2)
        await new Promise((r) => {
          finish = r
        })
      return Response.json({
        items: [
          {
            id: 'a',
            kind: 'skill',
            official: false,
            visibility: 'public',
            description: 'ok',
            name: 'A',
            version: String(n),
          },
        ],
      })
    },
  })
  read.start()
  try {
    const first = await read()
    assert.equal(first.items[0].version, '1')
    t.mock.timers.tick(300_000)
    assert.equal(n, 2)
    const during = await read.visible()
    assert.deepEqual(during, first)
    finish()
    assert.equal((await read()).items[0].version, '2')
    assert.equal(n, 2)
  } finally {
    read.stop()
  }
})

test('public avatar samples are version bound and a read cannot install or choose a URL', async (t) => {
  const bytes = Buffer.from('<svg viewBox="0 0 256 256"><circle cx="128" cy="128" r="64"/></svg>')
  const path = '/api/v1/marketplace/listings/abcdefgh23/versions/1.0.0/files/assets/one.svg'
  const hash = createHash('sha256').update(bytes).digest('hex')
  const idle = { url: path, type: 'image/svg+xml', sha256: hash, extra: 'unused metadata' }
  const data = {
    id: 'abcdefgh23',
    name: 'Test',
    handle: 'user',
    description: 'A sample',
    slug: 'test',
    official: false,
    visibility: 'public',
    kind: 'avatar-pack',
    version: '1.0.0',
    avatarPack: {
      count: 1,
      sample: [
        {
          name: 'One',
          id: 'one',
          mode: 'fullBleed',
          states: {
            idle,
            working: { ...idle, url: 'https://other.example.test/one.svg' },
            needs: { ...idle, url: path.replace('1.0.0', '2.0.0') },
            paused: { ...idle, url: path.replace('one.svg', 'two.svg'), sha256: 'b'.repeat(64) },
          },
        },
      ],
    },
  }
  let seen = 0
  const app = await start(t, {
    marketRequest: async (url, init) => {
      assert.equal(init.credentials, 'omit')
      assert.equal(init.redirect, 'error')
      assert.equal(new Headers(init.headers).has('authorization'), false)
      const target = new URL(url)
      assert.equal(target.origin, 'https://www.kettu.sh')
      if (target.pathname.endsWith('/directory')) return Response.json({ items: [data] })
      assert([path, path.replace('one.svg', 'two.svg')].includes(target.pathname))
      seen++
      return new Response(bytes)
    },
  })
  const member = await app.register('viewer@example.test')
  const run = (endpoint, body, session = member.sessionId) =>
    app.browserWrite(endpoint, {
      cookie: member.cookie,
      headers: { 'x-tutti-session': session },
      body,
    })
  const show = (over) =>
    run('/market-avatar', { id: data.id, version: data.version, hash, ...over })
  const directory = await run('/market-directory', {})
  assert.equal(directory.body.items[0].avatarPack, undefined)
  const full = await run('/market-directory', { avatars: true })
  const info = full.body.items[0].avatarPack
  assert.equal(info.sample[0].states.idle.sha256, hash)
  assert(!JSON.stringify(info).includes('unused metadata'))
  assert.deepEqual(Object.keys(info.sample[0].states), ['idle', 'paused'])
  assert.equal(
    (await run('/market-avatar', { id: data.id, version: data.version, hash }, 'wrong')).status,
    401,
  )
  assert.equal((await show({ url: 'https://other.example.test' })).status, 400)
  assert.equal((await show({ id: 'abcdefgh24' })).status, 404)
  assert.equal((await show({ version: '2.0.0' })).status, 404)
  assert.equal(seen, 0)
  const [one, two] = await Promise.all([show(), show()])
  assert.equal(one.status, 200)
  assert.deepEqual(one.body, { type: idle.type, data: bytes.toString('base64') })
  assert.deepEqual(two.body, one.body)
  assert.equal((await show()).status, 200)
  assert.equal(seen, 1)
  assert.equal((await show({ hash: 'b'.repeat(64) })).status, 404)
  assert.equal(seen, 2)
})
