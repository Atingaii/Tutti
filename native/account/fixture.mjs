import assert from 'node:assert/strict'
import { Buffer } from 'node:buffer'
import { execFile } from 'node:child_process'
import { createHash } from 'node:crypto'
import { once } from 'node:events'
import { symlink } from 'node:fs/promises'
import { join, resolve } from 'node:path'
import { promisify } from 'node:util'

const origin = 'https://workspace.example.test'
const verifySecret = 'synthetic-account-verification-secret'
const api = '/api/workspace'
const directory = '/api/v1/marketplace/directory'
const market = api + '/market-directory'
const digest = (value) => createHash('sha256').update(value).digest()
const token = (seed) => digest(seed).toString('base64url')
const id = (n) => '00000000-0000-0000-0000-' + String(n).padStart(12, '0')
const user = (n) => ({
  cookie: '__Host-tutti-workspace=' + token(n + '/session'),
  'x-tutti-session': id(n + 10),
})

async function listen(server) {
  server.listen(0, '127.0.0.1')
  await once(server, 'listening')
  return 'http://127.0.0.1:' + server.address().port
}

async function close(server) {
  if (!server.listening) return
  const closed = once(server, 'close')
  server.close()
  await closed
}

function seed(db, now) {
  for (const n of [1, 2]) {
    db.prepare('INSERT INTO accounts VALUES (?,?,?,?)').run(
      id(n),
      n + '@example.test',
      digest(n + '/salt'),
      digest(n + '/password'),
    )
    db.prepare('INSERT INTO workspace_members (account_id,role) VALUES (?,?)').run(
      id(n),
      n === 1 ? 'admin' : 'user',
    )
    db.prepare('INSERT INTO sessions VALUES (?,?,?,?,?)').run(
      id(n + 10),
      id(n),
      digest(token(n + '/session')),
      now + 86_400_000,
      token(n + '/browser'),
    )
    db.prepare('INSERT INTO machines VALUES (?,?,?,?,?,?,?,?,?)').run(
      id(n + 20),
      id(n),
      'relay-' + n,
      token(n + '/relay'),
      token(n + '/host'),
      token(n + '/device'),
      'Computer ' + n,
      digest('kwr_' + token(n + '/refresh')),
      id(n + 30),
    )
  }
}

export function seedRoster(db, now, size) {
  seed(db, now)
  const relayId = (key) => {
    const bits = Array.from(digest(Buffer.from(key, 'base64url')).subarray(0, 16))
      .map((byte) => byte.toString(2).padStart(8, '0'))
      .join('')
    return (bits + '00')
      .match(/.{5}/g)
      .map((chunk) => 'abcdefghijklmnopqrstuvwxyz234567'[parseInt(chunk, 2)])
      .join('')
  }
  db.prepare('UPDATE machines SET relay_id=? WHERE id=?').run(relayId(token('2/relay')), id(22))
  const put = db.prepare('INSERT INTO machines VALUES (?,?,?,?,?,?,?,?,?)')
  for (let i = 1; i < size; i++) {
    const key = token('rk' + i)
    put.run(
      id(100 + i),
      id(2),
      relayId(key),
      key,
      token('h' + i),
      token('d' + i),
      'Workstation ' + i,
      digest(String(i)),
      id(200 + i),
    )
  }
}

export async function testWorker(dir, port, binary) {
  const path = resolve(binary)
  const { stdout } = await promisify(execFile)(path, ['-test.list=^TestAccountService$'])
  assert.match(stdout, /^TestAccountService\s*$/)
  const executable = join(dir, 'market-' + port)
  await symlink(path, executable)
  return executable
}

export { api, origin, verifySecret, directory, market, user, token, id, seed, listen, close }
