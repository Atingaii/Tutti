import assert from 'node:assert/strict'
import { Buffer } from 'node:buffer'
import { mkdtemp, rm } from 'node:fs/promises'
import { createServer } from 'node:http'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import process from 'node:process'
import { DatabaseSync } from 'node:sqlite'
import { URLSearchParams } from 'node:url'
import { createAccountService } from '../../tools/workspace/account-service.mjs'
import {
  api,
  origin,
  verifySecret,
  directory,
  market,
  user,
  token,
  id,
  seed,
  listen,
  close,
  testWorker,
} from './fixture.mjs'

const { fetch, AbortSignal } = globalThis
globalThis.fetch = (url, options) => {
  assert.equal(new globalThis.URL(url).hostname, '127.0.0.1')
  return fetch(url, options)
}
const owner = user(1)
const member = user(2)
const refreshToken = 'kwr_' + token('2/refresh')
const manage = api + '/manage'
const basic = {
  id: 'theme',
  kind: 'theme',
  official: true,
  visibility: 'public',
  name: 'Blue',
  description: 'Colors',
}
const pages = [
  {
    items: [
      basic,
      { ...basic, id: 'private', visibility: 'private' },
      { id: '\ud801' },
      { id: '\ud802' },
      { ...basic, id: 'future', kind: 'unknown' },
      { ...basic, id: 'unspecified', official: 1 },
      { ...basic, id: 'pack', kind: 'avatar-pack' },
      null,
    ],
    total: 9,
    next: 'x+/=_-',
  },
  {
    items: [
      {
        ...basic,
        name: 'a'.repeat(99) + '🌐',
        description: '🦊'.repeat(241),
        handle: 'h'.repeat(81),
        version: 'v'.repeat(33),
        slug: 's'.repeat(103),
        category: 'c'.repeat(51),
        updatedAt: 'd'.repeat(41),
        theme: { modes: ['dark', 'unknown', 'dark', 'light'] },
        tags: [null, 1, 'long'.repeat(17), '🦊'.repeat(32), ...Array(25).fill('tag')],
        locales: {
          'zh-CN': { name: '颜色', private: 'hidden' },
          en: { title: 'Color', description: 'Blue' },
          'bad!': { title: 'bad' },
          fr: [],
          ...Object.fromEntries(Array.from({ length: 21 }, (_, i) => ['unused' + i, {}])),
          ja: { title: 'outside limit' },
          1: {},
        },
        installs: 123,
        callerSecret: 'hidden',
      },
      { ...basic, id: 'mcp', kind: 'mcp-server', official: false, installs: 2 ** 53, tags: [] },
      { ...basic, id: 'custom', kind: 'card', official: false, page: 'not part of the catalog' },
    ],
    total: 9,
  },
]

async function request(base, path, headers = {}, data, status = 200) {
  const body = data instanceof URLSearchParams ? data : JSON.stringify(data)
  const res = await fetch(base + path, {
    signal: AbortSignal.timeout(8000),
    method: body === undefined ? 'GET' : 'POST',
    headers: {
      origin,
      ...(typeof body === 'string' && { 'content-type': 'application/json' }),
      ...headers,
    },
    body,
  })
  const text = await res.text()
  assert.equal(res.status, status, path + ' ' + text.slice(0, 160))
  assert.equal(res.headers.get('content-type'), 'application/json; charset=utf-8')
  assert.equal(res.headers.get('cache-control'), 'no-store')
  assert.equal(res.headers.get('x-content-type-options'), 'nosniff')
  assert.equal(Number(res.headers.get('content-length')), Buffer.byteLength(text))
  return JSON.parse(text)
}

async function accountChecks(base) {
  const deny = async (path, headers, body, status, error) =>
    assert.deepEqual(await request(base, path, headers, body, status), { error })
  await deny(market, {}, {}, 401, 'unauthorized')
  await deny(market, { cookie: owner.cookie }, {}, 401, 'unauthorized')
  await deny(market, { ...member, cookie: owner.cookie }, {}, 401, 'unauthorized')
  await deny(market, { ...owner, 'x-kettu-session': 'wrong' }, {}, 401, 'unauthorized')
  await deny(market, { ...owner, origin: 'https://other.example.test' }, {}, 403, 'invalid_origin')
  await deny(market, owner, [], 400, 'invalid_request')
  await deny(market, owner, { large: 'x'.repeat(8192) }, 413, 'body_too_large')
  await deny(market, owner, undefined, 404, 'not_found')
  for (const action of ['directory', 'official', 'overview']) {
    await deny(manage, member, { action }, 403, 'forbidden')
    await deny(manage, { cookie: owner.cookie }, { action }, 401, 'unauthorized')
  }
  const overview = await request(base, manage, owner, { action: 'overview' })
  assert.equal(overview.users.length, 2)
  assert.equal(overview.devices.length, 2)
  assert.deepEqual(await request(base, api + '/oauth/providers'), {
    providers: [],
    android: false,
    desktop: false,
  })
  assert.deepEqual(await request(base, api + '/registration'), { registration: 'open' })
  for (const action of ['signup', 'reset']) {
    await deny(api + '/' + action + '-check', {}, undefined, 503, 'registration_unavailable')
  }
  const grant = await request(
    base,
    '/api/oauth/token',
    {},
    new URLSearchParams({
      client_id: 'kettu-daemon',
      grant_type: 'refresh_token',
      refresh_token: refreshToken,
    }),
  )
  assert.equal(grant.refresh_token, refreshToken)
  const auth = { authorization: 'Bearer ' + grant.access_token }
  const roster = await request(base, api + '/roster', auth)
  assert.deepEqual(roster, {
    accountId: id(2),
    machines: [
      {
        id: id(22),
        relayId: 'relay-2',
        name: 'Computer 2',
        hostKey: token('2/host'),
        deviceKey: token('2/device'),
      },
    ],
    browsers: [{ id: id(12), key: token('2/browser') }],
  })
  assert.deepEqual((await request(base, api, member)).machines, roster.machines)
  await deny(api + '/roster', owner, undefined, 401, 'invalid_token')
  const relay = await request(base, '/api/v1/relay/token', auth, {})
  const headers = { authorization: 'Bearer ' + relay.token }
  await deny('/internal/verify', headers, undefined, 401, 'unauthorized')
  const claims = await request(base, '/internal/verify', {
    ...headers,
    'x-relay-verify-secret': verifySecret,
  })
  assert.deepEqual(claims, {
    accountId: id(2),
    familyId: id(22),
    expiresAt: relay.expiresAt - 300000,
  })
}

async function exercise(dir, mode, other, upstream) {
  const store = join(dir, mode.marketExecutable ? 'native.sqlite' : 'node.sqlite')
  let time = 1_000_000
  const start = async (config, warmMarket = false) => {
    const server = createAccountService({
      origin,
      store,
      verifySecret,
      now: () => time,
      ...config,
      warmMarket,
    })
    const base = await listen(server)
    return { server, base }
  }
  let { server, base } = await start(mode)
  const db = new DatabaseSync(store)
  const row = () => db.prepare('SELECT * FROM public_market_snapshot').get()
  const read = () => request(base, market, member, {})
  const admin = (action) => request(base, manage, owner, { action })
  const replies = upstream.replies
  const results = []
  try {
    seed(db, time)
    await accountChecks(base)
    assert.deepEqual(upstream.calls.splice(0), [])
    replies.push({ status: 503 })
    assert.deepEqual(await read(), { checkedAt: null, items: [], stale: true })
    assert.equal(row(), undefined)
    time += 15_000
    replies.push(...pages)
    const [first, same, mirrored] = await Promise.all([read(), read(), admin('directory')])
    assert.deepEqual(first, same)
    assert.deepEqual(first, mirrored)
    assert.deepEqual(upstream.calls.splice(0), [
      directory,
      directory,
      directory + '?cursor=x%2B%2F%3D_-',
    ])
    assert.equal(first.stale, false)
    assert.equal(first.checkedAt, time)
    assert.deepEqual(
      first.items.map((i) => i.id),
      ['theme', 'pack', 'mcp', 'custom'],
    )
    assert.equal(first.items[0].name, 'a'.repeat(99) + '\ud83c')
    assert.deepEqual(first.items[0].modes, ['light', 'dark'])
    assert.deepEqual(first.items[0].locales, {
      'zh-CN': { title: '颜色' },
      en: { title: 'Color', description: 'Blue' },
      fr: {},
    })
    assert.equal(first.items[0].tags.length, 20)
    assert.equal(first.items[2].kind, 'mcp')
    assert.equal(first.items[3].kind, 'card')
    assert.equal('page' in first.items[3], false)
    assert.equal(first.items[2].installs, null)
    assert.ok(!JSON.stringify(first).includes('hidden'))
    const official = await admin('official')
    assert.deepEqual(official.items, [
      {
        id: 'theme',
        name: first.items[0].name,
        description: '🦊'.repeat(240),
        kind: 'theme',
        version: 'v'.repeat(32),
      },
    ])
    assert.deepEqual(await read(), first)
    db.prepare("UPDATE workspace_members SET role='user' WHERE account_id=?").run(id(1))
    assert.deepEqual(await request(base, manage, owner, { action: 'official' }, 403), {
      error: 'forbidden',
    })
    db.prepare("UPDATE workspace_members SET role='admin' WHERE account_id=?").run(id(1))
    db.prepare('UPDATE workspace_members SET disabled=1 WHERE account_id=?').run(id(2))
    assert.deepEqual(await request(base, market, member, {}, 401), { error: 'unauthorized' })
    db.prepare('UPDATE workspace_members SET disabled=0 WHERE account_id=?').run(id(2))
    const saved = row()
    assert.equal(saved.checked_at, time)
    assert.equal(saved.items, JSON.stringify(first.items))
    results.push(first, official, saved)
    time += 44_999
    assert.deepEqual(await read(), first)
    assert.deepEqual(upstream.calls, [])
    time++
    const stale = { ...first, stale: true }
    let retry = 15_000
    for (const failure of [
      [{ status: 302 }],
      [{ raw: '{' }],
      [{ items: [basic], total: 2 }],
      [{ items: [basic, { id: '\ud801' }, { id: '\ud802' }], total: 2 }],
      [
        { items: [basic], total: 1, next: 'other' },
        { items: [], total: 2 },
      ],
      [
        { items: [basic], next: 'repeat' },
        { items: [], next: 'repeat' },
      ],
      [{ items: [basic], next: 'https://bad.example.test' }],
      [{ items: [basic], next: '' }],
      [{ items: [basic], total: '1' }],
      [{ items: [{ ...basic, name: 23 }] }],
      [{ items: [] }],
      [{ items: [basic], next: 'more' }, { status: 500 }],
    ]) {
      replies.push(...failure)
      assert.deepEqual(await read(), stale)
      assert.equal(upstream.calls.splice(0).length, failure.length)
      assert.deepEqual(await admin('official'), { ...official, stale: true })
      time += retry - 1
      assert.deepEqual(await read(), stale)
      assert.deepEqual(upstream.calls, [])
      assert.deepEqual(row(), saved)
      time++
      retry = Math.min(retry * 2, 300_000)
    }
    db.exec(
      "CREATE TRIGGER blocked BEFORE INSERT ON public_market_snapshot BEGIN SELECT RAISE(ABORT,'busy'); END",
    )
    replies.push({ items: [], total: 0 })
    assert.deepEqual(await read(), stale)
    assert.deepEqual(row(), saved)
    db.exec('DROP TRIGGER blocked')
    await close(server)
    ;({ server, base } = await start(other))
    replies.push({ status: 503 })
    assert.deepEqual(await read(), stale)
    assert.deepEqual(row(), saved)
    await accountChecks(base)
    time += 15_000
    replies.push({ items: [], total: 0 })
    assert.deepEqual(await read(), { items: [], stale: false, checkedAt: time })
    assert.equal(row().items, '[]')
    results.push(row())
    const blocked = { started: Promise.withResolvers(), stopped: Promise.withResolvers() }
    replies.push(blocked)
    time += 45_000
    const slow = read()
    await blocked.started.promise
    const prior = { items: [], stale: false, checkedAt: time - 45_000 }
    assert.deepEqual(await read(), prior)
    assert.deepEqual(await slow, prior)
    await close(server)
    await blocked.stopped.promise
    const started = Promise.withResolvers()
    const stopped = Promise.withResolvers()
    replies.push({ started, stopped })
    ;({ server, base } = await start(mode, true))
    await started.promise
    assert.deepEqual(await read(), { ...prior, stale: true })
    await close(server)
    await stopped.promise
    assert.equal(row().items, '[]')
    ;({ server, base } = await start({ marketExecutable: join(dir, 'missing-worker') }))
    assert.deepEqual(await read(), { ...prior, stale: true })
    assert.equal(row().items, '[]')
    await close(server)
    ;({ server, base } = await start({
      ...mode,
      registration: {
        key: 'a'.repeat(64),
        sitekey: 'test-sitekey',
        secret: 'test-secret',
        send: () => assert.fail('challenge frame must not send mail'),
      },
    }))
    for (const action of ['signup', 'reset']) {
      const res = await fetch(base + api + '/' + action + '-check')
      assert.equal(res.status, 200)
      assert.equal(res.headers.get('x-frame-options'), 'SAMEORIGIN')
      assert.equal(res.headers.get('cache-control'), 'no-store')
      const html = await res.text()
      const nonce = /<script nonce="([^"]+)"/.exec(html)[1]
      assert.ok(res.headers.get('content-security-policy').includes("'nonce-" + nonce + "'"))
      assert.ok(html.includes("sitekey:'test-sitekey',action:'" + action + "'"))
    }
    assert.deepEqual(replies, [])
    results.push(upstream.calls.splice(0))
    return results
  } finally {
    await close(server)
    db.close()
  }
}

const dir = await mkdtemp(join(tmpdir(), 'tutti-account-'))
const replies = []
const calls = []
const site = createServer((req, res) => {
  calls.push(req.url)
  assert.equal(req.method, 'GET')
  assert.equal(req.headers.accept, 'application/json')
  assert.equal(req.headers['cache-control'], 'no-cache')
  assert.equal(req.headers.cookie, undefined)
  assert.equal(req.headers.authorization, undefined)
  const page = replies.shift()
  assert.ok(page, 'unexpected market request')
  if (page.started) {
    res.on('close', () => page.stopped.resolve())
    page.started.resolve()
    return
  }
  res.setHeader('Set-Cookie', 'private=never-forward')
  if (page.status === 302) res.setHeader('Location', '/unexpected-redirect')
  res.writeHead(page.status ?? 200, { 'content-type': 'application/json' })
  res.end(page.raw ?? JSON.stringify(page))
})
try {
  const base = await listen(site)
  const marketExecutable = await testWorker(dir, site.address().port, process.argv[2])
  const legacy = {
    marketRequest(url, options) {
      assert.equal(url.origin, 'https://www.kettu.sh')
      assert.equal(options.credentials, 'omit')
      assert.equal(options.redirect, 'error')
      return fetch(base + url.pathname + url.search, options)
    },
  }
  const native = { marketExecutable }
  assert.throws(() => createAccountService({ origin, verifySecret, marketExecutable: 'relative' }))
  assert.throws(() => createAccountService({ origin, verifySecret, ...legacy, ...native }))
  const upstream = { calls, replies }
  const expected = await exercise(dir, legacy, native, upstream)
  const actual = await exercise(dir, native, legacy, upstream)
  assert.deepEqual(actual, expected)
  process.stdout.write(
    'Both account modes passed HTTP, upstream, retry, restart and SQLite checks.\n',
  )
} finally {
  globalThis.fetch = fetch
  site.closeAllConnections()
  await close(site)
  await rm(dir, { recursive: true, force: true })
}
