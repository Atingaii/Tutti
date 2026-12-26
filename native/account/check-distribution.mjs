import assert from 'node:assert/strict'
import { chmod, mkdtemp, readFile, rename, rm, symlink, writeFile } from 'node:fs/promises'
import { tmpdir } from 'node:os'
import { join, resolve } from 'node:path'
import process from 'node:process'
import { DatabaseSync } from 'node:sqlite'
import { setTimeout as delay } from 'node:timers/promises'
import { URLSearchParams } from 'node:url'
import { createAccountService } from '../../tools/workspace/account-service.mjs'
import {
  api,
  origin,
  verifySecret,
  market,
  user,
  seedRoster,
  token,
  id,
  listen,
  close,
} from './fixture.mjs'

const { fetch, AbortSignal } = globalThis
assert.ok(process.argv[2], 'Pass the production account binary path')
const binary = resolve(process.argv[2])
const dir = await mkdtemp(join(tmpdir(), 'tutti-distribution-'))
const installer = join(dir, 'install.sh')
const worker = join(dir, 'worker')
const launches = async () =>
  (await readFile(installer + '.log', 'utf8')).trim().split('\n').map(Number)
const publish = async (revision) => {
  await writeFile(installer + '.new', "revision='" + revision + "'\n")
  await rename(installer + '.new', installer)
}
const items = Array.from({ length: 1000 }, (_, index) => ({
  id: 'item-' + index,
  name: 'Theme ' + index,
  description: Array.from({ length: 5 }, (_, part) => token(index + '/' + part)).join(''),
  kind: 'theme',
  official: index % 2 === 0,
  visibility: 'public',
}))
const counts = {}
async function run(mode, accountExecutable) {
  const time = 1700000000000
  await publish(100)
  const store = join(dir, mode + '.sqlite')
  const states = []
  const server = createAccountService({
    origin,
    verifySecret,
    store,
    installer,
    accountExecutable,
    onDistributionStatus: (state) => states.push(state),
    now: () => time,
    marketRequest: async () => globalThis.Response.json({ items, total: items.length }),
  })
  const db = new DatabaseSync(store)
  try {
    seedRoster(db, time, 40)
    const base = await listen(server)
    const call = async (route, headers, body, status = 200) => {
      const form = body instanceof URLSearchParams
      const result = await fetch(base + route, {
        headers: {
          origin,
          ...headers,
          ...(!form && body && { 'content-type': 'application/json' }),
        },
        method: body ? 'POST' : 'GET',
        body: form ? body : JSON.stringify(body),
        signal: AbortSignal.timeout(5000),
      })
      counts[result.status] = (counts[result.status] ?? 0) + 1
      assert.equal(result.status, status, mode + ' ' + route)
      assert.equal(result.headers.get('cache-control'), 'no-store')
      const text = await result.text()
      if (status === 304) assert.equal(text, '')
      return {
        headers: result.headers,
        tag: result.headers.get('etag'),
        encoded: result.headers.get('content-encoding'),
        text,
        json: text && JSON.parse(text),
      }
    }
    const grant = await call(
      '/api/oauth/token',
      {},
      new URLSearchParams({
        grant_type: 'refresh_token',
        client_id: 'kettu-daemon',
        refresh_token: 'kwr_' + token('2/refresh'),
      }),
    )
    const daemon = { authorization: 'Bearer ' + grant.json.access_token, 'x-tutti-revision': '100' }
    const roster = api + '/roster'
    const member = user(2)
    const read = () => call(roster, daemon)
    const initial = await read()
    assert.equal(initial.json.machines.length, 40)
    const browser = await call(api, member)
    assert.equal(browser.json.updates[id(22)].target, 100)
    assert.deepEqual(browser.json.machines, initial.json.machines)
    const mirror = await call(market, member, {})
    assert.equal(mirror.json.items.length, items.length)
    const compressed = async (get, expected) => {
      for (let i = 0; i < 40; i++) {
        const response = await get()
        assert.equal(response.text, expected)
        if (response.encoded === 'gzip') return response
        await delay(10)
      }
      assert.fail('missing native encoding in ' + mode)
    }
    if (mode === 'go') {
      const encoded = await compressed(read, initial.text)
      assert.notEqual(encoded.tag, initial.tag)
      await call(roster, { ...daemon, 'if-none-match': encoded.tag }, undefined, 304)
      const identity = await call(roster, { ...daemon, 'accept-encoding': 'gzip;q=0' })
      assert.equal(identity.encoded, null)
      assert.equal(identity.text, initial.text)
      const catalog = await compressed(() => call(market, member, {}), mirror.text)
      assert.ok(Number(catalog.headers.get('content-length')) > 64 * 1024)
      const official = await call(api + '/manage', user(1), { action: 'official' })
      assert.equal(official.json.items.length, items.length / 2)
      await compressed(() => call(api + '/manage', user(1), { action: 'official' }), official.text)
      await call(api + '/manage', member, { action: 'official' }, 403)
      const pids = await launches()
      assert.equal(pids.length, 1)
      process.kill(pids[0], 'SIGSTOP')
      await publish(101)
      await Promise.all(
        Array.from({ length: 96 }, async (_, n) => {
          if (n % 3 === 0) assert.equal((await call(api, member)).json.updates[id(22)].target, 101)
          else if (n % 3 === 1)
            await call(roster, { ...daemon, 'if-none-match': initial.tag }, undefined, 304)
          else await call(roster, { ...user(1), 'if-none-match': initial.tag }, undefined, 401)
        }),
      )
      await publish(102)
      assert.equal((await call(api, member)).json.updates[id(22)].target, 102)
      assert.equal((await launches()).length, 1)
      await delay(5100)
      assert.equal((await call(api, member)).json.updates[id(22)].target, 102)
      assert.equal((await launches()).length, 2)
      assert.deepEqual(states, ['ready', 'fallback', 'ready'])
    } else {
      assert.equal((await read()).encoded, null)
      assert.deepEqual(states, mode === 'node' ? [] : ['fallback'])
      await publish(102)
      assert.equal((await call(api, member)).json.updates[id(22)].target, 102)
    }
    await rm(installer)
    assert.equal((await call(api, member)).json.updates, undefined)
    await publish(103)
    assert.equal((await call(api, member)).json.updates[id(22)].target, 103)
    db.prepare('UPDATE machines SET refresh_hash=NULL WHERE id=?').run(id(101))
    const changed = await call(roster, { ...daemon, 'if-none-match': initial.tag })
    assert.equal(changed.json.machines.length, 39)
    assert.notEqual(changed.tag, initial.tag)
    const verify = await call('/api/v1/relay/token', daemon, {})
    const proof = {
      authorization: 'Bearer ' + verify.json.token,
      'x-relay-verify-secret': verifySecret,
    }
    await call('/internal/verify', proof)
    db.prepare('UPDATE workspace_members SET disabled=1 WHERE account_id=?').run(id(2))
    await call('/internal/verify', proof, undefined, 401)
    await call(api, member, undefined, 401)
    await call(market, member, {}, 401)
    await call(roster, { ...daemon, 'if-none-match': changed.tag }, undefined, 401)
    return [initial.text, browser.text, mirror.text, changed.text]
  } finally {
    await close(server)
    db.close()
  }
}

try {
  assert.throws(() => createAccountService({ origin, verifySecret, accountExecutable: 'relative' }))
  await symlink(binary, installer + '.bin')
  await writeFile(worker, '#!/bin/sh\necho $$ >> "$2.log"\nexec "$2.bin" "$@"\n', { mode: 0o700 })
  const expected = await run('node')
  assert.deepEqual(await run('go', worker), expected)
  assert.deepEqual(await run('missing', join(dir, 'absent')), expected)
  await chmod(worker, 0o777)
  assert.deepEqual(await run('untrusted', worker), expected)
  assert.equal((await launches()).length, 2)
  await writeFile(worker, '#!/bin/sh\nprintf "\\377\\377\\377\\377"\n')
  await chmod(worker, 0o700)
  assert.deepEqual(await run('malformed', worker), expected)
  process.stdout.write(JSON.stringify({ counts, errors: 0 }) + '\n')
} finally {
  await rm(dir, { recursive: true, force: true })
}
