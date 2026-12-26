import { spawn } from 'node:child_process'
import {
  createHash,
  createHmac,
  randomInt,
  createPrivateKey,
  createPublicKey,
  generateKeyPairSync,
  randomBytes,
  randomUUID,
  scrypt,
  sign,
  timingSafeEqual,
  verify,
} from 'node:crypto'
import { closeSync, fstatSync, openSync } from 'node:fs'
import { readFile, stat } from 'node:fs/promises'
import { createServer } from 'node:http'
import { isIP } from 'node:net'
import { isAbsolute, resolve } from 'node:path'
import { DatabaseSync } from 'node:sqlite'
import { pathToFileURL } from 'node:url'
import { promisify } from 'node:util'
import { gunzip } from 'node:zlib'
import { relayPool } from './relay-pool.mjs'
import { avatars } from './avatars.mjs'
import { authorization, oauthEnvironment } from './identity.mjs'
import { management, createMarketMirror } from './management.mjs'
import { mailbox, challengeFrame, submitMail, verifyChallenge } from './registration.mjs'

const MINUTE = 60_000
const SESSION_TTL = 7 * 24 * 60 * MINUTE
const ENROLLMENT_TTL = 5 * MINUTE
const GRANT_TTL = 15 * MINUTE
const RELAY_TTL = 90_000
const RELAY_GRACE = 300_000
const BODY_LIMIT = 8 * 1024
const COOKIE = '__Host-tutti-workspace'
const OLD_COOKIE = '__Host-kettu-workspace'
const CLIENT = 'kettu-daemon'
const UUID = /^[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}$/
const MACHINE_PATH = /^DELETE \/api\/workspace\/machines\/([0-9a-f-]{36})$/
const REVOKE_MACHINE = Symbol('revoke machine')
// eslint-disable-next-line no-control-regex
const CONTROL = /[\u0000-\u001f\u007f-\u009f]/u
const SIGNING_CONTEXT = {
  kr1: 'kettu-relay-token/1\n',
  kwa: 'kettu-workspace/access/1\n',
}
const SCRYPT_COST = { N: 2 ** 15, r: 8, p: 3, maxmem: 40 * 1024 * 1024 }
const derivePassword = promisify(scrypt)

function validPassword(value) {
  return (
    typeof value === 'string' &&
    value.isWellFormed() &&
    value.length >= 8 &&
    Buffer.byteLength(value) <= 1024
  )
}

class HttpError extends Error {
  constructor(status, code, headers) {
    super(code)
    this.status = status
    this.headers = headers
  }
}

function fail(status, code, headers) {
  throw new HttpError(status, code, headers)
}

const digest = (value) => createHash('sha256').update(value).digest()
const randomToken = (prefix = '') => prefix + randomBytes(32).toString('base64url')
const profile = ({ id, email, username }) => ({
  id,
  email,
  ...(username ? { username } : {}),
  name: null,
  avatarUrl: null,
})

// Only ASCII letters and Han characters have been admitted, so SQLite NOCASE
// provides the same case equivalence as the login form.
const USERNAME = /^[a-zA-Z0-9\u4e00-\u9fff][a-zA-Z0-9\u4e00-\u9fff_-]{1,23}$/u
function readUsername(value) {
  const username = typeof value === 'string' ? value.trim() : ''
  if (!USERNAME.test(username)) fail(400, 'invalid_username')
  return username
}
const subscription = { status: 'none' }

function decodeKey(value, bytes) {
  if (typeof value !== 'string' || value.length !== Math.ceil((bytes * 8) / 6)) return null
  const decoded = Buffer.from(value, 'base64url')
  return decoded.length === bytes && decoded.toString('base64url') === value ? decoded : null
}

function tokenDigest(token, prefix) {
  return typeof token === 'string' &&
    token.startsWith(prefix) &&
    decodeKey(token.slice(prefix.length), 32)
    ? digest(token)
    : null
}

function relayIdOf(key) {
  const alphabet = 'abcdefghijklmnopqrstuvwxyz234567'
  let id = ''
  let carry = 0
  let bits = 0
  for (const byte of digest(key).subarray(0, 16)) {
    carry = (carry << 8) | byte
    bits += 8
    while (bits >= 5) {
      bits -= 5
      id += alphabet[(carry >>> bits) & 31]
    }
  }
  return id + alphabet[(carry << (5 - bits)) & 31]
}

function validName(name) {
  return (
    typeof name === 'string' &&
    name.isWellFormed() &&
    name.length <= 100 &&
    name.trim().length > 0 &&
    !CONTROL.test(name)
  )
}

function readEnrollment({ token, relayId, relayKey, hostKey, deviceKey, name, signature }) {
  const tokenHash = tokenDigest(token, 'kwe_')
  const rawRelayKey = decodeKey(relayKey, 32)
  const proof = decodeKey(signature, 64)
  if (
    !tokenHash ||
    !rawRelayKey ||
    relayId !== relayIdOf(rawRelayKey) ||
    !decodeKey(hostKey, 32) ||
    !decodeKey(deviceKey, 32) ||
    !validName(name) ||
    !proof
  ) {
    fail(400, 'invalid_enrollment')
  }
  const key = createPublicKey({ format: 'jwk', key: { kty: 'OKP', crv: 'Ed25519', x: relayKey } })
  const message = JSON.stringify([
    'kettu-workspace/enroll/1',
    token,
    relayId,
    relayKey,
    hostKey,
    deviceKey,
    name,
  ])
  if (!verify(null, Buffer.from(message), key, proof)) fail(401, 'invalid_proof')
  return { tokenHash, relayId, relayKey, hostKey, deviceKey, name }
}

function header(request, name) {
  const values = request.headersDistinct[name]
  return values?.length === 1 ? values[0] : undefined
}

function bearer(request) {
  return /^Bearer ([A-Za-z0-9_.-]+)$/i.exec(header(request, 'authorization') ?? '')?.[1]
}

function cookieHash(request) {
  let token
  for (const field of (request.headers.cookie ?? '').split(';')) {
    const pair = field.trim()
    const [key] = pair.split('=', 1)
    if (key !== COOKIE && key !== OLD_COOKIE) continue
    if (token !== undefined) return null
    token = pair.slice(key.length + 1)
  }
  return tokenDigest(token, '')
}

function sessionCookies(token, maxAge) {
  const flags = 'HttpOnly; Secure; SameSite=Strict'
  return [
    `${COOKIE}=${token}; Path=/; Max-Age=${maxAge}; ${flags}`,
    `${OLD_COOKIE}=; Path=/; Max-Age=0; ${flags}`,
  ]
}

function readBody(request, timeoutMs) {
  if (Number(request.headers['content-length']) > BODY_LIMIT) fail(413, 'body_too_large')
  return new Promise((resolveBody, rejectBody) => {
    const chunks = []
    let size = 0
    const reject = (error) => {
      clearTimeout(timer)
      request.pause()
      rejectBody(error)
    }
    const timer = setTimeout(() => reject(new HttpError(408, 'request_timeout')), timeoutMs)
    request.once('error', reject)
    request.on('data', (chunk) => {
      size += chunk.length
      if (size > BODY_LIMIT) return reject(new HttpError(413, 'body_too_large'))
      chunks.push(chunk)
    })
    request.once('end', () => {
      clearTimeout(timer)
      resolveBody(Buffer.concat(chunks))
    })
  })
}

async function parseBody(request, format, timeoutMs) {
  const bytes = await readBody(request, timeoutMs)
  if (format === 'json' && bytes.length === 0) return {}
  const mime = header(request, 'content-type')?.split(';')[0].trim().toLowerCase()
  const expected = format === 'form' ? 'application/x-www-form-urlencoded' : 'application/json'
  if (mime !== expected) fail(415, 'unsupported_media_type')
  try {
    const text = new TextDecoder('utf-8', { fatal: true }).decode(bytes)
    if (format === 'form') {
      const pairs = [...new URLSearchParams(text)]
      const fields = Object.fromEntries(pairs)
      if (Object.keys(fields).length === pairs.length) return fields
    } else {
      const value = JSON.parse(text)
      if (value && typeof value === 'object' && !Array.isArray(value)) return value
    }
  } catch {
    fail(400, 'invalid_request')
  }
  fail(400, 'invalid_request')
}

function send(response, status, data, headers) {
  if (response.destroyed) return
  const body = Buffer.isBuffer(data) ? data : JSON.stringify(data)
  response.writeHead(status, {
    'Content-Type': 'application/json; charset=utf-8',
    'Content-Length': Buffer.byteLength(body),
    'Cache-Control': 'no-store',
    'X-Content-Type-Options': 'nosniff',
    ...headers,
  })
  response.end(body)
}

// The child has one bounded frame in flight. Busy, absent or unhealthy workers
// cannot queue requests behind them or change the authority of a response.
function accountWorker(executable, installer, onStatus) {
  let child
  let pending
  let retryAt = 0
  let closed = false
  let status
  function report(next) {
    if (status === next || closed) return
    status = next
    onStatus?.(next)
  }

  function drop() {
    retryAt = Date.now() + 5000
    const worker = child
    child = undefined
    worker?.kill('SIGKILL')
    pending?.finish()
    report('fallback')
  }
  function start() {
    const worker = spawn(executable, ['distribute', installer ?? ''], {
      env: {},
      stdio: ['pipe', 'pipe', 'ignore'],
      windowsHide: true,
    })
    child = worker
    const fail = () => {
      if (worker === child) drop()
    }
    worker.on('error', fail)
    worker.on('exit', fail)
    worker.stdin.on('error', fail)
    worker.stdout.on('error', fail)
    worker.stdout.on('readable', () => {
      if (worker !== child) return
      const output = worker.stdout
      if (!pending) {
        if (output.readableLength) fail()
        return
      }
      if (pending.length === undefined) {
        const header = output.read(4)
        if (!header) return
        if (header.length !== 4) return fail()
        pending.length = header.readUInt32BE()
        if (pending.length > pending.limit) return fail()
      }
      const data = pending.length ? output.read(pending.length) : Buffer.alloc(0)
      if (!data) return
      if (data.length !== pending.length || output.readableLength) return fail()
      pending.finish(data)
      report('ready')
    })
  }

  function request(body) {
    if (!executable || closed || pending || Date.now() < retryAt) return
    return new Promise((resolve) => {
      const timer = setTimeout(drop, 750)
      pending = {
        limit: body?.length ?? 16,
        finish(result) {
          clearTimeout(timer)
          pending = undefined
          resolve(result)
        },
      }
      function write() {
        const header = Buffer.alloc(4)
        header.writeUInt32BE(body?.length ?? 0)
        child.stdin.write(header)
        if (body) child.stdin.write(body)
      }
      if (child) return write()
      const current = pending
      stat(executable)
        .then((file) => {
          if (current !== pending) return
          if (!file.isFile()) return drop()
          if (
            process.platform !== 'win32' &&
            (file.mode & 0o022 || (file.uid !== 0 && file.uid !== process.geteuid()))
          )
            return drop()
          start()
          write()
        })
        .catch(() => {
          if (current === pending) drop()
        })
    })
  }
  return {
    request,
    stop() {
      closed = true
      drop()
    },
  }
}

const unpack = promisify(gunzip)
function accountDistribution(executable, installer, onStatus) {
  const worker = accountWorker(executable, installer, onStatus)
  const compressed = new WeakMap()
  let encoding = false
  let last
  let reading
  async function revision() {
    if (!installer) return null
    const value = await worker.request()
    if (value) {
      if (!value.length) return null
      if (/^[1-9]\d{0,15}$/.test(value.toString())) return Number(value)
    }
    const file = await stat(installer, { bigint: true })
    if (!file.isFile() || file.size > 1048576n) return null
    const key = [file.dev, file.ino, file.size, file.mtimeNs, file.ctimeNs].join('/')
    if (key !== last?.key) {
      const text = await readFile(installer, 'utf8')
      last = { key, revision: Number(/^revision='(\d+)'$/m.exec(text)?.[1]) }
    }
    return last.revision
  }

  // Compression is speculative. Never delay a response or publish bytes until
  // they have round-tripped to the exact authorized projection.
  async function prepare(body) {
    encoding = true
    try {
      const zipped = await worker.request(body)
      if (!zipped?.length || zipped.length >= body.length) return
      const bytes = await unpack(zipped, { maxOutputLength: body.length })
      if (body.equals(bytes)) compressed.set(body, { body: zipped, tag: entityTag(zipped) })
    } catch {
      // A malformed compressed stream leaves the identity representation intact.
    } finally {
      encoding = false
    }
  }
  return {
    stop: worker.stop,
    revision() {
      reading ??= revision().finally(() => {
        reading = undefined
      })
      return reading
    },
    gzip(request, body) {
      if (!executable || body.length < 4096 || body.length > 2 * 1024 * 1024) return
      const accepted = header(request, 'accept-encoding')
        ?.split(',')
        .filter((item) => /^\s*gzip\b/i.test(item))
      if (accepted?.length !== 1 || !/^\s*gzip\s*(?:;\s*q=1(?:\.0{0,3})?)?\s*$/i.test(accepted[0]))
        return
      const hit = compressed.get(body)
      if (!hit && !encoding) void prepare(body)
      return hit
    },
  }
}

function entityTag(body, prefix = '') {
  return '"' + createHash('sha256').update(prefix).update(body).digest('base64url') + '"'
}

function sendRoster(request, response, roster, changes, distribution) {
  if (response.destroyed) return
  const match = header(request, 'if-none-match')
  const reuseMembers =
    header(request, 'x-tutti-members') === roster.tag && /^"[A-Za-z0-9_-]{43}"$/.test(match ?? '')
  let { body, tag } = roster
  let prefix
  let zipped
  if (changes.relays || changes.updateRequest) {
    // Keep machine-specific tickets and update jobs out of the shared body.
    // Hash the two parts in wire order. A 304 needs no concatenated buffer.
    prefix = JSON.stringify(changes).slice(0, -1) + ','
    body = body.subarray(1)
    tag = entityTag(body, prefix)
  } else if (match !== tag && !reuseMembers) {
    zipped = distribution.gzip(request, body)
    if (zipped) {
      body = zipped.body
      tag = zipped.tag
    }
  }
  const Vary = reuseMembers ? 'Accept-Encoding, X-Tutti-Members' : 'Accept-Encoding'
  const headers = { ETag: tag, Vary }
  if (match === tag) {
    response.writeHead(304, { ...headers, 'Cache-Control': 'no-store' })
    response.end()
    return
  }
  if (reuseMembers) {
    // The next validator identifies the full roster, not this smaller response.
    send(response, 200, { membersTag: roster.tag, rosterTag: tag, changes }, { Vary })
    return
  }
  if (prefix) body = Buffer.concat([Buffer.from(prefix), body])
  if (zipped) headers['Content-Encoding'] = 'gzip'
  send(response, 200, body, headers)
}

function rateLimit(max, period) {
  const buckets = new Map()
  let windowEnd = 0
  return (key, now) => {
    if (now >= windowEnd) {
      buckets.clear()
      windowEnd = now + period
    }
    const count = buckets.get(key) ?? 0
    if (count >= max || (count === 0 && buckets.size >= 8192)) {
      fail(429, 'rate_limited', { 'Retry-After': String(Math.ceil((windowEnd - now) / 1000)) })
    }
    buckets.set(key, count + 1)
  }
}

function openStore(store) {
  if (store !== ':memory:') {
    const fd = openSync(store, 'a', 0o600)
    try {
      const stats = fstatSync(fd)
      if (!stats.isFile() || (process.platform !== 'win32' && stats.mode & 0o077)) {
        throw new Error('The workspace store must be a private regular file (mode 0600)')
      }
    } finally {
      closeSync(fd)
    }
  }
  const db = new DatabaseSync(store)
  try {
    db.exec(`
      PRAGMA busy_timeout = 200;
      PRAGMA foreign_keys = ON;
      PRAGMA journal_mode = WAL;
      CREATE TABLE IF NOT EXISTS accounts (
        id TEXT PRIMARY KEY,
        email TEXT NOT NULL UNIQUE,
        salt BLOB NOT NULL,
        password_hash BLOB NOT NULL
      ) STRICT;
      CREATE TABLE IF NOT EXISTS retired_memories (
        account_id TEXT NOT NULL REFERENCES accounts(id) ON DELETE CASCADE,
        fingerprint TEXT NOT NULL,
        PRIMARY KEY(account_id, fingerprint)
      ) STRICT;
      CREATE TABLE IF NOT EXISTS preferences (
        account_id TEXT PRIMARY KEY REFERENCES accounts(id) ON DELETE CASCADE,
        value TEXT NOT NULL
      ) STRICT;
      CREATE TABLE IF NOT EXISTS account_usernames (
        account_id TEXT PRIMARY KEY REFERENCES accounts(id) ON DELETE CASCADE,
        username TEXT NOT NULL COLLATE NOCASE UNIQUE
      ) STRICT;
      CREATE TABLE IF NOT EXISTS recovery_mailboxes (
        account_id TEXT PRIMARY KEY REFERENCES accounts(id) ON DELETE CASCADE,
        email TEXT NOT NULL UNIQUE
      ) STRICT;
      CREATE TABLE IF NOT EXISTS sessions (
        id TEXT PRIMARY KEY,
        account_id TEXT NOT NULL REFERENCES accounts(id),
        token_hash BLOB NOT NULL UNIQUE,
        expires_at INTEGER NOT NULL,
        device_key TEXT
      ) STRICT;
      CREATE INDEX IF NOT EXISTS sessions_account ON sessions(account_id, expires_at);
      CREATE INDEX IF NOT EXISTS sessions_expiry ON sessions(expires_at);
      CREATE TABLE IF NOT EXISTS enrollments (
        token_hash BLOB PRIMARY KEY,
        account_id TEXT NOT NULL REFERENCES accounts(id),
        session_id TEXT NOT NULL REFERENCES sessions(id) ON DELETE CASCADE,
        expires_at INTEGER NOT NULL
      ) STRICT;
      CREATE INDEX IF NOT EXISTS enrollments_account ON enrollments(account_id, expires_at);
      CREATE INDEX IF NOT EXISTS enrollments_expiry ON enrollments(expires_at);
      CREATE TABLE IF NOT EXISTS machines (
        id TEXT PRIMARY KEY,
        account_id TEXT NOT NULL REFERENCES accounts(id),
        relay_id TEXT NOT NULL UNIQUE,
        relay_key TEXT NOT NULL,
        host_key TEXT NOT NULL,
        device_key TEXT NOT NULL,
        name TEXT NOT NULL,
        refresh_hash BLOB UNIQUE,
        generation TEXT NOT NULL
      ) STRICT;
      CREATE INDEX IF NOT EXISTS machines_account ON machines(account_id, id)
        WHERE refresh_hash IS NOT NULL;
      CREATE TABLE IF NOT EXISTS signing_key (
        singleton INTEGER PRIMARY KEY CHECK (singleton = 1),
        private_key BLOB NOT NULL
      ) STRICT;
    `)
    // Pre-migration grants have no provable issuer. They cannot pass the active-session check.
    if (
      !db.prepare("SELECT 1 FROM pragma_table_info('enrollments') WHERE name = 'session_id'").get()
    ) {
      db.exec(
        'ALTER TABLE enrollments ADD COLUMN session_id TEXT REFERENCES sessions(id) ON DELETE CASCADE',
      )
    }
  } catch (error) {
    db.close()
    throw error
  }
  return db
}

function grantSigner(db, now) {
  const readKey = db.prepare('SELECT private_key FROM signing_key WHERE singleton = 1')
  let row = readKey.get()
  if (!row) {
    const key = generateKeyPairSync('ed25519').privateKey.export({ format: 'der', type: 'pkcs8' })
    db.prepare('INSERT OR IGNORE INTO signing_key VALUES (1, ?)').run(key)
    row = readKey.get()
  }
  const privateKey = createPrivateKey({
    key: Buffer.from(row.private_key),
    format: 'der',
    type: 'pkcs8',
  })
  const publicKey = createPublicKey(privateKey)
  // Only the signature is immutable. Callers still check the current account and
  // session or machine generation in SQLite on every use.
  const verified = new Map()
  const message = (type, payload) => Buffer.from(SIGNING_CONTEXT[type] + payload)
  return {
    issue(type, accountId, familyId, generation) {
      const i = now()
      const expiresAt = i + (type === 'kr1' ? RELAY_TTL : GRANT_TTL)
      const claims = { k: 'workspace', a: accountId, f: familyId, i, e: expiresAt, g: generation }
      const payload = Buffer.from(JSON.stringify(claims)).toString('base64url')
      const signature = sign(null, message(type, payload), privateKey).toString('base64url')
      return { token: `${type}.${payload}.${signature}`, expiresAt }
    },
    read(type, token) {
      const [prefix, payload, encodedSignature, extra] = token?.split('.') ?? []
      if (prefix !== type || !payload || payload.length > 1024 || extra !== undefined) return null
      const key = digest(token).toString('base64url')
      const hit = verified.get(key)
      if (hit) {
        const time = now()
        return hit.issued <= time && time < hit.claims.expiresAt ? hit.claims : null
      }
      const signature = decodeKey(encodedSignature, 64)
      if (!signature || !verify(null, message(type, payload), publicKey, signature)) return null
      const { k, a, f, i, e, g } = JSON.parse(Buffer.from(payload, 'base64url').toString('utf8'))
      const time = now()
      if (
        k !== 'workspace' ||
        !UUID.test(a) ||
        !UUID.test(f) ||
        (g !== undefined && !UUID.test(g)) ||
        !Number.isSafeInteger(i) ||
        !Number.isSafeInteger(e) ||
        i > time ||
        e <= time ||
        e - i > GRANT_TTL
      )
        return null
      const claims = { accountId: a, familyId: f, expiresAt: e, generation: g }
      if (verified.size >= 4096) verified.delete(verified.keys().next().value)
      verified.set(key, { issued: i, claims })
      return claims
    },
  }
}

export function createAccountService({
  origin,
  previousOrigin,
  store = ':memory:',
  verifySecret,
  nginxSocket,
  registration,
  release,
  installer,
  accountExecutable,
  onDistributionStatus,
  releaseKey = async () => null,
  onUpdateStatus,
  bootstrapAdmin,
  marketRequest,
  marketExecutable,
  warmMarket = false,
  oauth,
  now = Date.now,
  bodyTimeoutMs = 5000,
} = {}) {
  const publicOrigin = URL.parse(origin)
  if (
    !publicOrigin ||
    publicOrigin.origin !== origin ||
    (publicOrigin.protocol !== 'https:' &&
      !(
        publicOrigin.protocol === 'http:' &&
        ['127.0.0.1', 'localhost', '[::1]'].includes(publicOrigin.hostname)
      ))
  ) {
    throw new Error('Set TUTTI_WORKSPACE_ORIGIN to the exact public origin')
  }
  const previous = previousOrigin ? URL.parse(previousOrigin) : null
  if (
    previousOrigin !== undefined &&
    (!previous ||
      previous.origin !== previousOrigin ||
      previous.protocol !== 'https:' ||
      publicOrigin.protocol !== 'https:' ||
      previous.origin === origin)
  ) {
    throw new Error('The previous origin must be a distinct HTTPS origin')
  }
  if (typeof verifySecret !== 'string' || !/^[\x21-\x7e]{32,512}$/.test(verifySecret)) {
    throw new Error('Set TUTTI_RELAY_VERIFY_SECRET to at least 32 printable non-space characters')
  }
  if (nginxSocket !== undefined && !isAbsolute(nginxSocket)) {
    throw new Error('TUTTI_WORKSPACE_NGINX_SOCKET must be an absolute path')
  }
  if (accountExecutable !== undefined && !isAbsolute(accountExecutable)) {
    throw new Error('TUTTI_WORKSPACE_ACCOUNT_EXECUTABLE must be an absolute path')
  }
  if (
    marketExecutable !== undefined &&
    (!isAbsolute(marketExecutable) || marketRequest !== undefined)
  ) {
    throw new Error('Use either an absolute market executable path or a market request function')
  }
  if (
    registration &&
    (!/^[a-z0-9_-]{8,128}$/i.test(registration.sitekey ?? '') ||
      !/^[a-z0-9_-]{8,512}$/i.test(registration.secret ?? '') ||
      !/^[a-f0-9]{64}$/.test(registration.key ?? '') ||
      typeof registration.send !== 'function')
  ) {
    throw new Error('Invalid signup verification configuration')
  }
  const verifySecretHash = digest(verifySecret)
  const db = openStore(store)
  const social = authorization({ oauth, origin, fail, now })
  db.exec(`
    CREATE TABLE IF NOT EXISTS account_profiles (
     account_id TEXT PRIMARY KEY REFERENCES accounts(id) ON DELETE CASCADE,name TEXT,avatar TEXT
    ) STRICT;
    CREATE TABLE IF NOT EXISTS account_identities (
     provider TEXT NOT NULL CHECK(provider IN ('github','google')), subject TEXT NOT NULL,
     account_id TEXT NOT NULL REFERENCES accounts(id) ON DELETE CASCADE,
     email TEXT, linked INTEGER NOT NULL,
     PRIMARY KEY(provider,subject), UNIQUE(account_id,provider)
    ) STRICT;
    CREATE TABLE IF NOT EXISTS account_needs_password(
      account_id TEXT PRIMARY KEY REFERENCES accounts(id) ON DELETE CASCADE
    ) STRICT
  `)

  const grants = grantSigner(db, now)
  const stmt = (sql) => db.prepare(sql)
  const publicProfile = stmt(
    'SELECT name,avatar AS avatarUrl FROM account_profiles WHERE account_id=?',
  )
  const putProfile = stmt(
    'INSERT INTO account_profiles VALUES(?,?,?) ON CONFLICT(account_id) DO UPDATE SET name=excluded.name,avatar=excluded.avatar',
  )
  const photos = avatars({ db, fail, publicProfile, saveProfile, request: oauth?.fetch })
  const findIdentity = stmt(
    'SELECT account_id AS id FROM account_identities WHERE provider=? AND subject=?',
  )
  const needsPassword = stmt('SELECT 1 FROM account_needs_password WHERE account_id=?')
  const describe = (row) => ({ ...profile(row), ...publicProfile.get(row.id) })

  const preferences = {
    load: stmt('SELECT value FROM preferences WHERE account_id = ?'),
    save: stmt(
      'INSERT INTO preferences VALUES (?, ?) ON CONFLICT(account_id) DO UPDATE SET value = excluded.value',
    ),
  }
  // Keep defaults out of storage so unrelated edits never pin an implicit choice.
  const preferenceDefaults = { memoryEnabled: true, syncMemory: true }
  function preferenceOverrides(id) {
    const row = preferences.load.get(id)
    return row ? JSON.parse(row.value) : {}
  }
  function readPreferences(id, portable = preferenceOverrides(id)) {
    delete portable.sidebarLayout
    return { ...preferenceDefaults, ...portable }
  }
  const accounts = {
    changePassword: stmt(
      'UPDATE accounts SET salt = ?, password_hash = ? WHERE id = ? AND password_hash = ?',
    ),
    insert: stmt('INSERT INTO accounts VALUES (?, ?, ?, ?) ON CONFLICT(email) DO NOTHING'),
    byEmail: stmt(
      'SELECT id, email, salt, password_hash, username FROM accounts LEFT JOIN account_usernames ON id = account_id WHERE email = ?',
    ),
    byUsername: stmt(
      'SELECT id, email, salt, password_hash, username FROM accounts JOIN account_usernames ON id = account_id WHERE username = ?',
    ),
    claim: stmt(
      'INSERT INTO account_usernames (account_id, username) VALUES (?, ?) ON CONFLICT DO NOTHING',
    ),
    byId: stmt('SELECT id, email FROM accounts WHERE id = ?'),
  }

  const mailboxes = {
    enable: stmt('INSERT INTO recovery_mailboxes (account_id, email) VALUES (?, ?)'),
    verified: stmt('SELECT account_id FROM recovery_mailboxes WHERE email = ?'),
  }
  // Fixed table names keep outstanding registration codes readable across upgrades.
  function codeStore(purpose) {
    const table = purpose + '_codes'
    db.exec(`
      CREATE TABLE IF NOT EXISTS ${table} (
        email TEXT PRIMARY KEY,
        challenge_id TEXT NOT NULL,
        code_mac BLOB NOT NULL,
        issued INTEGER NOT NULL,
        attempts INTEGER NOT NULL,
        queued INTEGER NOT NULL
      ) STRICT;
      CREATE INDEX IF NOT EXISTS ${purpose}_expiry ON ${table}(issued);
    `)
    return {
      issue: stmt(`INSERT INTO ${table} VALUES (?, ?, ?, ?, 0, 0)
        ON CONFLICT(email) DO UPDATE SET challenge_id = excluded.challenge_id,
        code_mac = excluded.code_mac, issued = excluded.issued, attempts = 0, queued = 0
        WHERE ${table}.issued <= ?`),
      ready: stmt(`UPDATE ${table} SET queued = 1 WHERE email = ? AND challenge_id = ?`),
      remove: stmt(`DELETE FROM ${table} WHERE email = ? AND challenge_id = ?`),
      cancel: stmt(`DELETE FROM ${table} WHERE email = ?`),
      read: stmt(
        `SELECT code_mac FROM ${table} WHERE email = ? AND challenge_id = ? AND issued > ? AND queued = 1 AND attempts < 5`,
      ),
      miss: stmt(
        `UPDATE ${table} SET attempts = attempts + 1 WHERE email = ? AND challenge_id = ?`,
      ),
      expire: stmt(`DELETE FROM ${table} WHERE issued <= ?`),
    }
  }
  const codes = {
    signup: codeStore('signup'),
    reset: codeStore('reset'),
    verify: codeStore('verify'),
  }
  const sessions = {
    insert: stmt(
      'INSERT INTO sessions (id, account_id, token_hash, expires_at) VALUES (?, ?, ?, ?)',
    ),
    byToken: stmt(`
      SELECT s.id, s.account_id AS accountId, a.email, u.username
      FROM sessions s JOIN accounts a ON a.id = s.account_id
      LEFT JOIN account_usernames u ON u.account_id = a.id
      WHERE s.token_hash = ? AND s.expires_at > ?
    `),
    expire: stmt('DELETE FROM sessions WHERE expires_at <= ?'),
    remove: stmt('DELETE FROM sessions WHERE id = ?'),
    removeAll: stmt('DELETE FROM sessions WHERE account_id = ?'),
    removeOthers: stmt('DELETE FROM sessions WHERE account_id = ? AND id <> ?'),
    rotate: stmt('UPDATE sessions SET token_hash = ?, expires_at = ? WHERE id = ?'),
    count: stmt('SELECT count(*) AS count FROM sessions WHERE account_id = ? AND expires_at > ?'),
    active: stmt('SELECT 1 FROM sessions WHERE id = ? AND account_id = ? AND expires_at > ?'),
    setKey: stmt(
      'UPDATE sessions SET device_key = ? WHERE id = ? AND (device_key IS NULL OR device_key = ?)',
    ),
    roster: stmt(`
      SELECT id, device_key AS key, expires_at AS expires FROM sessions
      WHERE account_id = ? AND expires_at > ? AND device_key IS NOT NULL ORDER BY id
    `),
  }
  const enrollments = {
    insert: stmt(
      'INSERT INTO enrollments (token_hash, account_id, session_id, expires_at) VALUES (?, ?, ?, ?)',
    ),
    cancel: stmt('DELETE FROM enrollments WHERE account_id = ?'),
    expire: stmt('DELETE FROM enrollments WHERE expires_at <= ?'),
    redeem: stmt(`
      DELETE FROM enrollments WHERE token_hash = ? AND expires_at > ?
      AND EXISTS (
        SELECT 1 FROM sessions s WHERE s.id = enrollments.session_id
          AND s.account_id = enrollments.account_id AND s.expires_at > ?
      )
      RETURNING account_id AS accountId
    `),
    count: stmt(
      'SELECT count(*) AS count FROM enrollments WHERE account_id = ? AND expires_at > ?',
    ),
  }
  const machines = {
    duplicateKey: stmt(
      'SELECT 1 FROM machines WHERE relay_id <> ? AND (host_key = ? OR device_key = ?)',
    ),
    bind: stmt(`
      INSERT INTO machines
      (id, account_id, relay_id, relay_key, host_key, device_key, name, refresh_hash, generation)
      VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
      ON CONFLICT(relay_id) DO UPDATE SET
        name = excluded.name, refresh_hash = excluded.refresh_hash, generation = excluded.generation
      WHERE machines.account_id = excluded.account_id AND machines.relay_key = excluded.relay_key
        AND machines.host_key = excluded.host_key AND machines.device_key = excluded.device_key
      RETURNING id
    `),
    byRefresh: stmt(
      'SELECT id, account_id AS accountId, generation FROM machines WHERE refresh_hash = ?',
    ),
    revokeRefresh: stmt('UPDATE machines SET refresh_hash = NULL WHERE refresh_hash = ?'),
    revokeOwned: stmt('UPDATE machines SET refresh_hash = NULL WHERE id = ? AND account_id = ?'),
    active: stmt(`
      SELECT 1 FROM machines WHERE id = ? AND account_id = ?
      AND generation = ? AND refresh_hash IS NOT NULL
    `),
    hasRoom: stmt(`
      SELECT COUNT(*) < ? OR EXISTS (
        SELECT 1 FROM machines WHERE relay_id = ? AND account_id = ? AND refresh_hash IS NOT NULL
      ) AS allowed FROM machines WHERE account_id = ? AND refresh_hash IS NOT NULL
    `),
    rename: stmt('UPDATE machines SET name = ? WHERE id = ? AND account_id = ?'),
    roster: stmt(`
      SELECT id, relay_id AS relayId, name, host_key AS hostKey, device_key AS deviceKey
      FROM machines WHERE account_id = ? AND refresh_hash IS NOT NULL ORDER BY id
    `),
  }

  // SQLite's data_version covers other connections. total_changes covers our
  // own writes, including changes made through admin actions and cascades.
  const version = stmt('SELECT data_version, total_changes() AS writes FROM pragma_data_version')
  const views = new Map()
  let previousVersion
  function machineView(accountId) {
    const current = version.get()
    if (
      previousVersion?.data_version !== current.data_version ||
      previousVersion.writes !== current.writes
    ) {
      views.clear()
      previousVersion = current
    }
    let view = views.get(accountId)
    if (!view) {
      view = { machines: machines.roster.all(accountId) }
      if (views.size >= 256) views.delete(views.keys().next().value)
      views.set(accountId, view)
    }
    return view
  }

  function rosterView(accountId) {
    const view = machineView(accountId)
    const time = now()
    if (!view.roster || time < view.roster.start || time >= view.roster.end) {
      let end = Infinity
      const browsers = sessions.roster.all(accountId, time).map(({ id, key, expires }) => {
        end = Math.min(end, expires)
        return { id, key }
      })
      const body = Buffer.from(JSON.stringify({ accountId, machines: view.machines, browsers }))
      view.roster = { start: time, end, body, tag: entityTag(body) }
    }
    return view.roster
  }

  const limitRequests = rateLimit(600, MINUTE)
  const limitChallenge = rateLimit(20, 10 * MINUTE)
  const mobileTickets = new Map()
  const limitMobileIp = rateLimit(3, 10 * MINUTE)
  const limitMobileTotal = rateLimit(20, 10 * MINUTE)
  const limitMailIp = rateLimit(6, 10 * MINUTE)
  const limitMailbox = rateLimit(5, 60 * MINUTE)
  const limitMailTotal = rateLimit(60, 10 * MINUTE)
  const limitPasswordIp = rateLimit(30, 10 * MINUTE)
  const limitPasswordEmail = rateLimit(10, 10 * MINUTE)
  const dummySalt = randomBytes(16)
  const dummyHash = randomBytes(32)
  let passwordJobs = 0
  let nextCleanup = 0

  function transaction(work, begin = 'BEGIN IMMEDIATE') {
    db.exec(begin)
    try {
      const result = work()
      db.exec('COMMIT')
      return result
    } catch (error) {
      db.exec('ROLLBACK')
      throw error
    }
  }

  function browser(request) {
    const hash = cookieHash(request)
    const row = hash && sessions.byToken.get(hash, now())
    if (!row || members.disabled(row.accountId)) fail(401, 'unauthorized')
    for (const name of ['x-tutti-session', 'x-kettu-session']) {
      if (request.headersDistinct[name] && header(request, name) !== row.id)
        fail(401, 'unauthorized')
    }
    return {
      account: describe({ id: row.accountId, email: row.email, username: row.username }),
      sessionId: row.id,
    }
  }

  function daemon(request) {
    const claims = grants.read('kwa', bearer(request))
    if (
      !claims ||
      !claims.generation ||
      members.disabled(claims.accountId) ||
      !machines.active.get(claims.familyId, claims.accountId, claims.generation)
    ) {
      fail(401, 'invalid_token')
    }
    return claims
  }

  function daemonTokens({ id, accountId, generation }, refreshToken) {
    return {
      access_token: grants.issue('kwa', accountId, id, generation).token,
      refresh_token: refreshToken,
      expires_in: GRANT_TTL / 1000,
    }
  }

  async function hashPassword(password, salt) {
    if (passwordJobs >= 2) fail(503, 'server_busy', { 'Retry-After': '1' })
    passwordJobs++
    try {
      return await derivePassword(password, salt, 32, SCRYPT_COST)
    } finally {
      passwordJobs--
    }
  }

  const codeMac = (email, challengeId, code, purpose, binding) =>
    createHmac('sha256', registration.key)
      .update(
        JSON.stringify(
          purpose === 'signup'
            ? [email, challengeId, code]
            : [purpose, binding, email, challengeId, code],
        ),
      )
      .digest()
  const codeTtl = 5 * MINUTE
  let checks = 0
  async function requireChallenge(ip, token, purpose, hostname) {
    limitChallenge(ip, now())
    if (checks >= 8) fail(503, 'server_busy')
    checks++
    let valid
    try {
      valid = await verifyChallenge(registration, token, ip, hostname, purpose)
    } catch {
      fail(503, 'challenge_unavailable')
    } finally {
      checks--
    }
    if (!valid) fail(403, 'challenge_failed')
  }

  // Device hints select the UI only. Keep the mobile mail budget separate and
  // require a single-use same-origin ticket even for clients claiming to be phones.
  function requirePhone(request) {
    const site = header(request, 'sec-fetch-site')
    if (
      (site && site !== 'same-origin') ||
      !/iPhone|iPod|Android.*Mobile|Windows Phone/i.test(header(request, 'user-agent') ?? '')
    ) {
      fail(403, 'challenge_failed')
    }
  }

  function mobileTicket({ request, body, hostname, ip }) {
    if (!registration) fail(503, 'registration_unavailable')
    requirePhone(request)
    const email = mailbox(body.email)
    if (!email) fail(400, 'invalid_email')
    const purpose = body.purpose
    if (purpose !== 'signup' && purpose !== 'reset') fail(400, 'invalid_purpose')
    const time = now()
    limitChallenge(ip, time)
    for (const [id, entry] of mobileTickets) {
      if (entry.expires <= time) mobileTickets.delete(id)
    }
    if (mobileTickets.size >= 256) fail(429, 'rate_limited')
    const ticket = randomToken()
    mobileTickets.set(ticket, { email, purpose, ip, hostname, expires: time + 30_000 })
    return { ticket }
  }

  function consumeMobileTicket(request, ticket, email, purpose, hostname, ip) {
    requirePhone(request)
    const entry = mobileTickets.get(ticket)
    const time = now()
    if (
      !entry ||
      entry.expires <= time ||
      entry.email !== email ||
      entry.purpose !== purpose ||
      entry.ip !== ip ||
      entry.hostname !== hostname
    )
      fail(403, 'challenge_failed')
    mobileTickets.delete(ticket)
    limitMobileIp(ip, time)
    limitMobileTotal('mobile', time)
  }

  async function sendCode({ ip, body, request, response, hostname }, purpose, initiatedBy = null) {
    if (!registration) fail(503, 'registration_unavailable')
    const session = purpose === 'verify' ? browser(request) : null
    const email = mailbox(session ? session.account.email : body.email)
    if (!email) fail(400, 'invalid_email')
    if (purpose === 'signup') members.signup(body.invite)
    if (!session && !initiatedBy) {
      if (body.mobileTicket !== undefined) {
        consumeMobileTicket(request, body.mobileTicket, email, purpose, hostname, ip)
      } else await requireChallenge(ip, body.turnstile, purpose, hostname)
    }
    if (response.destroyed) return {}
    const verified = mailboxes.verified.get(email)
    if (session && verified) fail(409, 'already_verified')
    const binding = session?.sessionId ?? verified?.account_id
    const store = codes[purpose]
    const time = now()
    const challengeId = randomToken()
    const code = String(randomInt(1000000)).padStart(6, '0')
    transaction(() => {
      if (
        !store.issue.run(
          email,
          challengeId,
          codeMac(email, challengeId, code, purpose, binding),
          time,
          time - MINUTE,
        ).changes
      )
        fail(429, 'rate_limited', { 'Retry-After': '60' })
      limitMailIp(ip, time)
      limitMailbox(email, time)
      limitMailTotal('verification', time)
    })
    // Return before queue submission. Unknown and unverified addresses have the
    // same response and cooldown, including when the local mail queue is down.
    if (purpose === 'reset' && !initiatedBy) {
      send(response, 200, { challengeId })
      if (!verified) return
    }
    try {
      await registration.send({
        email,
        code,
        ...(initiatedBy && { resetChallenge: challengeId }),
        purpose,
        origin,
        language: body.language === 'zh-CN' ? 'zh-CN' : 'en',
      })
    } catch {
      if (purpose === 'reset' && !initiatedBy) {
        console.error('Password reset mail could not be queued')
        return
      }
      store.remove.run(email, challengeId)
      fail(503, 'mail_unavailable')
    }
    if (db.isOpen) store.ready.run(email, challengeId)
    return { challengeId }
  }

  function checkCode(email, { challengeId, code }, purpose, binding = undefined) {
    if (!registration) fail(503, 'registration_unavailable')
    if (!decodeKey(challengeId, 32) || typeof code !== 'string' || !/^\d{6}$/.test(code))
      fail(422, 'invalid_code')
    const store = codes[purpose]
    const row = store.read.get(email, challengeId, now() - codeTtl)
    if (!row) fail(422, 'invalid_code')
    if (!timingSafeEqual(row.code_mac, codeMac(email, challengeId, code, purpose, binding))) {
      store.miss.run(email, challengeId)
      fail(422, 'invalid_code')
    }
  }

  function consumeCode(store, email, challengeId, time) {
    // Resends, expiry and concurrent submissions can race the password hash.
    if (!store.read.get(email, challengeId, time - codeTtl)) fail(422, 'invalid_code')
    store.remove.run(email, challengeId)
  }

  async function resetPassword({ body, ip, response }) {
    const email = mailbox(body.email)
    if (!email || !validPassword(body.password)) fail(400, 'invalid_credentials')
    limitPasswordIp(ip, now())
    const verified = mailboxes.verified.get(email)
    checkCode(email, body, 'reset', verified?.account_id)
    const account = accounts.byEmail.get(email)
    if (!account || verified?.account_id !== account.id) fail(422, 'invalid_code')
    const previous = await hashPassword(body.password, account.salt)
    if (timingSafeEqual(previous, account.password_hash)) fail(400, 'invalid_credentials')
    const salt = randomBytes(16)
    const hash = await hashPassword(body.password, salt)
    if (response.destroyed) return {}
    transaction(() => {
      consumeCode(codes.reset, email, body.challengeId, now())
      if (!accounts.changePassword.run(salt, hash, account.id, account.password_hash).changes)
        fail(422, 'invalid_code')
      stmt('DELETE FROM account_needs_password WHERE account_id=?').run(account.id)
      enrollments.cancel.run(account.id)
      sessions.removeAll.run(account.id)
    })
    return {}
  }

  function claimUsername(accountId, username) {
    if (!accounts.claim.run(accountId, username).changes) fail(409, 'username_taken')
  }

  async function signedIn(response, account, sessionId, token, deviceKey) {
    const session = { account, sessionId }
    let result = session
    if (deviceKey) {
      const target = await currentRelease()
      result = transaction(() => {
        if (!sessions.active.get(sessionId, account.id, now()) || members.disabled(account.id))
          fail(401, 'unauthorized')
        return directory(session, target)
      }, 'BEGIN')
    }
    response.setHeader('Set-Cookie', sessionCookies(token, SESSION_TTL / 1000))
    return result
  }

  function insertSession(request, account, sessionId, token, deviceKey, time) {
    const oldHash = cookieHash(request)
    const previous = oldHash && sessions.byToken.get(oldHash, time)
    if (previous) sessions.remove.run(previous.id)
    if (sessions.count.get(account.id, time).count >= 20) fail(409, 'device_limit')
    sessions.insert.run(sessionId, account.id, digest(token), time + SESSION_TTL)
    if (deviceKey) sessions.setKey.run(deviceKey, sessionId, deviceKey)
  }

  async function authenticate({ request, response, body, ip }, registering) {
    const { deviceKey } = body
    if (deviceKey !== undefined && !decodeKey(deviceKey, 32)) fail(400, 'invalid_key')
    // Older clients submit the email field for both actions.
    const input = registering ? body.email : (body.identifier ?? body.email)
    const identifier = typeof input === 'string' ? input.trim() : ''
    const byName = !registering && !identifier.includes('@')
    const { password } = body
    if (
      (byName ? !USERNAME.test(identifier) : !/^[^\s@]+@[^\s@]+\.[^\s@]+$/u.test(identifier)) ||
      CONTROL.test(identifier) ||
      !identifier.isWellFormed() ||
      Buffer.byteLength(identifier.toLowerCase()) > 254 ||
      !validPassword(password)
    ) {
      fail(400, 'invalid_credentials')
    }
    limitPasswordIp(ip, now())
    const username =
      registering && body.username !== undefined && body.username !== ''
        ? readUsername(body.username)
        : undefined
    const existing = registering
      ? null
      : byName
        ? accounts.byUsername.get(identifier)
        : accounts.byEmail.get(identifier.toLowerCase())
    // Both sign-in methods must share the same password attempt budget.
    const email = existing?.email ?? identifier.toLowerCase()
    if (registering) checkCode(email, body, 'signup')
    else limitPasswordEmail(email, now())
    const salt = registering ? randomBytes(16) : (existing?.salt ?? dummySalt)
    const hash = await hashPassword(password, salt)
    if (
      !registering &&
      (!timingSafeEqual(hash, existing?.password_hash ?? dummyHash) || !existing)
    ) {
      fail(401, 'invalid_credentials')
    }
    if (response.destroyed) return {}
    const account = describe(existing ?? { id: randomUUID(), email, username })
    const sessionId = randomUUID()
    const token = randomToken()
    const created = transaction(() => {
      const time = now()
      if (registering) {
        members.signup(body.invite, true)
        consumeCode(codes.signup, email, body.challengeId, time)
        if (!accounts.insert.run(account.id, email, salt, hash).changes) return false
        // A name conflict rolls back the account and the code consumption together.
        if (username) claimUsername(account.id, username)
        mailboxes.enable.run(account.id, email)
      }
      // The password may have changed while scrypt was running.
      if (
        !registering &&
        !timingSafeEqual(hash, accounts.byEmail.get(email)?.password_hash ?? dummyHash)
      ) {
        fail(401, 'invalid_credentials')
      }
      members.login(account, registering)
      insertSession(request, account, sessionId, token, deviceKey, time)
      return true
    })
    if (!created) fail(409, 'account_exists')
    return signedIn(response, account, sessionId, token, deviceKey)
  }

  // Update requests only ask an enrolled daemon to run its own signed updater. No URLs,
  // arguments or install commands are accepted from browsers or passed to the daemon.
  const reports = new Map()
  const marketDirectory = createMarketMirror({
    now,
    db,
    request: marketRequest,
    executable: marketExecutable,
  })
  const members = management({ db, now, transaction, fail, reports, bootstrapAdmin })
  const pool = relayPool({ db, now, transaction, fail, members })
  const distribution = accountDistribution(accountExecutable, installer, onDistributionStatus)
  const readRevision = release ?? distribution.revision
  const updateWindow = 15 * MINUTE
  const limitUpdates = rateLimit(3, MINUTE)
  const currentRelease = async () => {
    try {
      const revision = await readRevision()
      return Number.isSafeInteger(revision) && revision > 0 ? revision : null
    } catch {
      return null
    }
  }

  // Share one installer read across the machines polling in the same interval.
  let rosterRelease
  let releaseReadAt
  function releaseForRoster(request) {
    const time = now()
    if (!rosterRelease || time < releaseReadAt || time - releaseReadAt >= 2_000) {
      // Authenticate before starting I/O and recheck inside the roster transaction.
      daemon(request)
      releaseReadAt = time
      rosterRelease = currentRelease()
    }
    return rosterRelease
  }

  function updateInfo(id, target) {
    const report = reports.get(id)
    if (!report || !target) return
    const { revision, migration, job, seen, waiting } = report
    const live = now() - seen < 20_000
    const running = job && now() - job.start < updateWindow && !job.result
    if (!live && !running) return
    const state =
      !migration && revision >= target
        ? 'current'
        : running
          ? 'pending'
          : job && job.target === target && now() - job.start < updateWindow
            ? job.result
            : 'available'
    return {
      revision,
      migration,
      target,
      state,
      ...(waiting &&
        report.target === target &&
        (state === 'pending' || state === 'deferred') && { waiting }),
    }
  }

  function reportUpdate(request, hostname, { familyId, generation }, target) {
    const value = header(request, 'x-tutti-revision')
    const revision = /^[1-9]\d{0,14}$/.test(value ?? '') ? Number(value) : null
    const migration = hostname === previous?.hostname
    const last = reports.get(familyId)
    let job = last?.generation === generation ? last.job : null
    if (job && (now() - job.start >= updateWindow || (revision >= job.target && !migration)))
      job = null
    if (job && !job.result) {
      const result = header(request, 'x-tutti-result')
      if (result === job.id + ':deferred' || result === job.id + ':failed') {
        job.result = result === job.id + ':deferred' ? 'deferred' : 'failed'
        job.retryAt = now() + (job.result === 'deferred' ? 30_000 : 5 * MINUTE)
      }
    }
    // Only enrolled signed updaters receive automatic checks. A legacy terminal
    // bootstrap still requires the owner's explicit, one-shot browser request.
    if (
      revision &&
      target &&
      revision < target &&
      (!job || (!job.legacy && (job.target !== target || (job.result && now() >= job.retryAt))))
    ) {
      job = { id: randomUUID(), start: now(), target, legacy: false }
    }
    // Only publish a category for this signed revision, never commands, titles or paths.
    const match =
      /^(\d{1,15}):(connection|terminal|background|approval|tool|queue|session|saving)$/.exec(
        header(request, 'x-tutti-wait') ?? '',
      )
    const waiting = match && Number(match[1]) === target ? match[2] : undefined
    const seen = now()
    let persisted =
      last?.generation === generation && last.revision === revision ? last.persisted : undefined
    if (!migration && (persisted === undefined || seen - persisted >= MINUTE || seen < persisted)) {
      if (members.seen(familyId, revision, seen)) persisted = seen
    }
    const report = { seen, generation, revision, migration, job, target, waiting, persisted }
    reports.set(familyId, report)
    // A service restart can lose the in-memory job while the installer is still running.
    // Correlate only signed updater states within this release, without logging identities.
    if (onUpdateStatus && revision && target && !migration) {
      report.state = updateInfo(familyId, target).state
      if (last?.target !== target || last.state !== report.state) {
        const receipt = digest(`${target}/${familyId}`).toString('hex').slice(0, 16)
        onUpdateStatus({ target, state: report.state, receipt })
      }
    }
    return job && job.target === target && !job.legacy && !job.result && revision
      ? { updateRequest: job.id }
      : {}
  }

  function directory(session, target) {
    let rows = machineView(session.account.id).machines
    const preferences = preferenceOverrides(session.account.id)
    const { sidebarLayout } = preferences
    if (sidebarLayout?.machines) {
      const order = new Map(sidebarLayout.machines.map((id, i) => [id, i]))
      rows = rows.toSorted((a, b) => (order.get(a.id) ?? 100) - (order.get(b.id) ?? 100))
    }
    const updates = {}
    if (target)
      for (const { id } of rows) {
        const update = updateInfo(id, target)
        if (update) updates[id] = update
      }
    return {
      ...session,
      ...members.info(session.account.id),
      ...(social.providers.length
        ? { providers: social.providers, ...photos.info(session.account.id) }
        : {}),
      ...(needsPassword.get(session.account.id) ? { needsPassword: true } : {}),
      preferences: readPreferences(session.account.id, preferences),
      ...(sidebarLayout && {
        sidebarLayout: {
          ...sidebarLayout,
          ...(sidebarLayout.machines && { machines: rows.map((row) => row.id) }),
        },
      }),
      machines: rows,
      ...pool.routes(session.account.id, null, rows),
      ...(target && { updates }),
      ...(!mailboxes.verified.get(session.account.email) ? { needsEmailVerification: true } : {}),
    }
  }

  function sendDirectory(request, response, snapshot) {
    const previous = header(request, 'x-tutti-directory')
    if (!previous || response.destroyed) return snapshot
    const body = JSON.stringify(snapshot)
    const snapshotTag = entityTag(body)
    // All fields except these two participate in the directory validator, including
    // session identity, machine keys, access changes and time-sensitive update hints.
    const { relays, mainLegs, ...stable } = snapshot
    const directoryTag = relays || mainLegs ? entityTag(JSON.stringify(stable)) : snapshotTag
    const Vary = 'X-Tutti-Directory, If-None-Match'
    const headers = { Vary, ETag: snapshotTag, 'X-Tutti-Directory': directoryTag }
    const match = header(request, 'if-none-match')
    if (previous !== directoryTag || !/^"[\w-]{43}"$/.test(match ?? '')) {
      send(response, 200, Buffer.from(body), headers)
    } else if (match === snapshotTag) {
      response.writeHead(304, { ...headers, 'Cache-Control': 'no-store' })
      response.end()
    } else {
      send(
        response,
        200,
        { directoryTag, snapshotTag, relays: relays ?? [], mainLegs: mainLegs ?? {} },
        { Vary },
      )
    }
  }

  const personalFields = new Map([
    ['fontSize', (v) => [12, 13, 14].includes(v)],
    [
      'fontFamily',
      (v) => v === null || (typeof v === 'string' && v.length <= 128 && !CONTROL.test(v)),
    ],
    ['ctrlCopyPaste', (v) => typeof v === 'boolean'],
    ['sidebar', (v) => ['today', 'cost', 'limit', 'off'].includes(v)],
    ['tokenUnit', (v) => ['locale', 'kmb'].includes(v)],
    ['limits', (v) => ['used', 'left'].includes(v)],
    [
      'indicators',
      (v) =>
        Array.isArray(v) &&
        v.length <= 3 &&
        new Set(v).size === v.length &&
        v.every((item) => ['context', 'quota', 'reset'].includes(item)),
    ],
    ['documentProjectFiles', (v) => typeof v === 'boolean'],
    ['syncMemory', (v) => typeof v === 'boolean'],
    ['memoryEnabled', (v) => typeof v === 'boolean'],
  ])

  const retired = {
    all: stmt('SELECT fingerprint FROM retired_memories WHERE account_id = ?'),
    drop: stmt('DELETE FROM retired_memories WHERE account_id = ? AND fingerprint = ?'),
    mark: stmt('INSERT OR IGNORE INTO retired_memories VALUES (?, ?)'),
  }

  function confirmedSession(request) {
    const session = browser(request)
    if (header(request, 'x-tutti-session') !== session.sessionId) fail(401, 'unauthorized')
    return session
  }
  async function proveAccount({ request, body, ip }) {
    const { account, sessionId } = confirmedSession(request)
    limitPasswordIp(ip, now())
    limitPasswordEmail(account.email, now())
    const existing = accounts.byEmail.get(account.email)
    if (
      !validPassword(body.password) ||
      !timingSafeEqual(await hashPassword(body.password, existing.salt), existing.password_hash)
    )
      fail(403, 'invalid_credentials')
    if (
      confirmedSession(request).sessionId !== sessionId ||
      !timingSafeEqual(existing.password_hash, accounts.byEmail.get(account.email).password_hash)
    )
      fail(401, 'unauthorized')
    return { id: account.id, sessionId }
  }

  function saveProfile(id, rawName, avatar) {
    const name = typeof rawName === 'string' ? rawName.trim() : ''
    if (
      (rawName !== null && typeof rawName !== 'string') ||
      !name.isWellFormed() ||
      name.length > 48 ||
      /[\p{Cc}\p{Cf}]/u.test(name)
    )
      fail(400, 'invalid_profile')
    if (avatar !== null) {
      if (
        typeof avatar !== 'string' ||
        avatar.length > 7200 ||
        !/^data:image\/jpeg;base64,[A-Za-z0-9+/]+={0,2}$/.test(avatar)
      )
        fail(400, 'invalid_profile')
      const bytes = Buffer.from(avatar.slice(23), 'base64')
      if (
        bytes.length < 32 ||
        bytes.readUInt16BE(0) !== 0xffd8 ||
        bytes.readUInt16BE(bytes.length - 2) !== 0xffd9
      )
        fail(400, 'invalid_profile')
      // Only a browser-encoded square baseline JPEG is accepted.
      let i = 2
      while (i + 10 < bytes.length && bytes[i] === 255 && bytes[i + 1] !== 192) {
        const length = bytes.readUInt16BE(i + 2)
        if (length < 2 || bytes[i + 1] === 218 || bytes[i + 1] === 194) fail(400, 'invalid_profile')
        i += 2 + length
      }
      if (
        i + 10 >= bytes.length ||
        bytes.readUInt16BE(i) !== 0xffc0 ||
        bytes.readUInt16BE(i + 5) !== 96 ||
        bytes.readUInt16BE(i + 7) !== 96
      )
        fail(400, 'invalid_profile')
    }
    putProfile.run(id, name || null, avatar)
  }

  const limitOAuth = rateLimit(60, 5 * MINUTE)
  function linkIdentity(id, provider, identity) {
    if (
      !stmt('INSERT OR IGNORE INTO account_identities VALUES(?,?,?,?,?)').run(
        provider,
        identity.subject,
        id,
        identity.email,
        now(),
      ).changes
    )
      fail(409, 'identity_taken')
    photos.remember(provider, identity)
    members.audit(id, 'link', id, provider)
  }

  async function finishOAuth({ body, ip, request, response }) {
    limitOAuth(ip, now())
    const { deviceKey } = body
    if (deviceKey !== undefined && !decodeKey(deviceKey, 32)) fail(400, 'invalid_key')
    const { identity, owner, action, provider, invite } = await social.finish(body)
    if (response.destroyed) return {}
    const sessionId = randomUUID(),
      token = randomToken()
    const account = transaction(() => {
      const found = findIdentity.get(provider, identity.subject)
      if (action === 'link') {
        const active = confirmedSession(request)
        if (owner.sessionId !== active.sessionId || owner.id !== active.account.id)
          fail(401, 'unauthorized')
        linkIdentity(owner.id, provider, identity)
        return null
      }
      let user
      const { email, authoritative } = identity
      if (found) {
        const existing = accounts.byId.get(found.id)
        user = describe(accounts.byEmail.get(existing.email))
        photos.remember(provider, identity)
      } else {
        if (email && accounts.byEmail.get(email)) fail(409, 'link_required')
        if (action !== 'register') fail(409, 'registration_required')
        if (!email || !authoritative || email === bootstrapAdmin) fail(409, 'email_required')
        members.signup(invite, true)
        user = profile({ id: randomUUID(), email })
        if (!accounts.insert.run(user.id, email, randomBytes(16), randomBytes(32)).changes)
          fail(409, 'link_required')
        stmt('INSERT INTO account_needs_password VALUES(?)').run(user.id)
        mailboxes.enable.run(user.id, email)
        linkIdentity(user.id, provider, identity)
        if (
          typeof identity.name === 'string' &&
          identity.name.length <= 48 &&
          !/[\p{Cc}\p{Cf}]/u.test(identity.name)
        )
          saveProfile(user.id, identity.name, null)
      }
      members.login(user, !found, provider)
      insertSession(request, user, sessionId, token, deviceKey, now())
      return user
    })
    if (!account) return { linked: true, ...photos.info(owner.id) }
    return signedIn(response, account, sessionId, token, deviceKey)
  }
  async function marketResponse({ request, response, body: query }, action) {
    const body = await marketDirectory.body(
      action === 'official',
      !action && query?.avatars === true,
    )
    // Refresh can outlive a logout or demotion.
    const { account } = confirmedSession(request)
    if (action && members.role(account.id) !== 'admin') fail(403, 'forbidden')
    const zipped = distribution.gzip(request, body)
    send(response, 200, zipped?.body ?? body, {
      Vary: 'Accept-Encoding',
      ...(zipped && { 'Content-Encoding': 'gzip' }),
    })
  }

  const limitPhoto = rateLimit(20, MINUTE)
  const browserWrites = {
    async 'POST /api/workspace/profile/avatar'({ request, response, body }) {
      const { account, sessionId } = confirmedSession(request)
      limitPhoto(account.id, now())
      const { type, bytes } = await photos.preview(account.id, body)
      if (response.destroyed) return
      if (confirmedSession(request).sessionId !== sessionId) fail(401, 'unauthorized')
      response.writeHead(200, {
        'Content-Type': type,
        'Content-Length': bytes.length,
        'Cache-Control': 'no-store',
        'X-Content-Type-Options': 'nosniff',
        'Content-Security-Policy': "default-src 'none'; sandbox",
      })
      response.end(bytes)
    },
    'POST /api/workspace/profile'({ request, body }) {
      const { account } = confirmedSession(request)
      transaction(() => photos.update(account.id, body))
      return { account: describe(account), ...photos.info(account.id) }
    },
    async 'POST /api/workspace/oauth/start'(ctx) {
      if (header(ctx.request, 'origin') !== origin) fail(403, 'invalid_origin')
      limitOAuth(ctx.ip, now())
      if (ctx.body.action === 'register') members.signup(ctx.body.invite)
      const owner = ctx.body.action === 'link' ? await proveAccount(ctx) : null
      return social.begin(ctx, owner)
    },
    'POST /api/workspace/oauth/finish': finishOAuth,
    async 'POST /api/workspace/oauth/unlink'(ctx) {
      const { id } = await proveAccount(ctx)
      const { provider } = ctx.body
      transaction(() => {
        if (
          !['google', 'github'].includes(provider) ||
          !stmt('DELETE FROM account_identities WHERE account_id=? AND provider=?').run(
            id,
            provider,
          ).changes
        )
          fail(404, 'not_linked')
        photos.detach(id, provider)
        members.audit(id, 'unlink', id, provider)
      })
      return { ...photos.info(id) }
    },

    'POST /api/workspace/market-directory'(context) {
      confirmedSession(context.request)
      return marketResponse(context)
    },

    async 'POST /api/workspace/market-avatar'({ request, body }) {
      const { sessionId } = confirmedSession(request)
      const { id, version, hash } = body
      if (
        Object.keys(body).length !== 3 ||
        typeof id !== 'string' ||
        typeof version !== 'string' ||
        typeof hash !== 'string' ||
        !/^[a-f0-9]{64}$/.test(hash)
      )
        fail(400, 'invalid_request')
      const result = await marketDirectory.avatar(id, version, hash)
      if (confirmedSession(request).sessionId !== sessionId) fail(401, 'unauthorized')
      if (!result) fail(404, 'not_found')
      return result
    },

    async 'POST /api/workspace/manage'(context) {
      const { request, body } = context
      const { account, sessionId } = browser(request)
      if (header(request, 'x-tutti-session') !== sessionId) fail(401, 'unauthorized')
      if (typeof body.action === 'string' && body.action.startsWith('relay')) {
        if (body.action === 'relayCreate') {
          if (members.role(account.id) !== 'admin') fail(403, 'forbidden')
          const hash = digest(await readFile(new URL('./relay-node.py', import.meta.url))).toString(
            'hex',
          )
          return { ...pool.manage(browser(request).account.id, body), hash }
        }
        return pool.manage(account.id, body)
      }
      if (body.action === 'official' || body.action === 'directory') {
        if (members.role(account.id) !== 'admin') fail(403, 'forbidden')
        return marketResponse(context, body.action)
      }
      if (body.action === 'reset') {
        if (members.role(account.id) !== 'admin') fail(403, 'forbidden')
        const target = typeof body.id === 'string' && accounts.byId.get(body.id)
        if (!target || !mailboxes.verified.get(target.email)) fail(400, 'unverified')
        await sendCode(
          { ...context, body: { email: target.email, language: body.language } },
          'reset',
          account.id,
        )
        members.audit(account.id, 'reset', target.id)
        return {}
      }
      return members.run(account.id, body)
    },
    'POST /api/workspace/memory-index'({ request, body }) {
      const { account, sessionId } = browser(request)
      if (header(request, 'x-tutti-session') !== sessionId) fail(401, 'unauthorized')
      if (!readPreferences(account.id).syncMemory) fail(409, 'sync_disabled')
      const { removed, restored } = body
      if (Object.keys(body).length) {
        if (
          Object.keys(body).length !== 2 ||
          ![removed, restored].every(
            (v) => typeof v === 'string' && (v === '' || /^[a-f0-9]{64}$/.test(v)),
          )
        )
          fail(400, 'invalid_fingerprint')
        if (removed) retired.mark.run(account.id, removed)
        if (restored) retired.drop.run(account.id, restored)
      }
      return { retired: retired.all.all(account.id).map((row) => row.fingerprint) }
    },
    'PUT /api/workspace/sidebar'({ request, body }) {
      const { account, sessionId } = browser(request)
      if (header(request, 'x-tutti-session') !== sessionId) fail(401, 'unauthorized')
      const ids = new Set(machineView(account.id).machines.map((row) => row.id))
      if (
        !Object.keys(body).length ||
        !Object.entries(body).every(([k, v]) =>
          k === 'projectSort'
            ? ['manual', 'activity'].includes(v)
            : k === 'machines' &&
              Array.isArray(v) &&
              v.length <= ids.size &&
              new Set(v).size === v.length &&
              v.every((id) => ids.has(id)),
        )
      )
        fail(400, 'invalid_sidebar')
      const next = preferenceOverrides(account.id)
      next.sidebarLayout = { ...next.sidebarLayout, ...body }
      preferences.save.run(account.id, JSON.stringify(next))
      return next.sidebarLayout
    },
    'PUT /api/workspace/preferences'({ request, body }) {
      const { account, sessionId } = browser(request)
      if (header(request, 'x-tutti-session') !== sessionId) fail(401, 'unauthorized')
      if (
        !Object.keys(body).length ||
        !Object.entries(body).every(([key, value]) => personalFields.get(key)?.(value))
      )
        fail(400, 'invalid_preferences')
      const next = { ...preferenceOverrides(account.id), ...body }
      preferences.save.run(account.id, JSON.stringify(next))
      return readPreferences(account.id)
    },
    async 'POST /api/workspace/update-computer'({ request, body }) {
      const { account, sessionId } = browser(request)
      const { id } = body
      if (
        typeof id !== 'string' ||
        !machineView(account.id).machines.some((row) => row.id === id)
      ) {
        fail(404, 'not_found')
      }
      const target = await currentRelease()
      const key = body.legacy === 'terminal' ? await releaseKey() : null
      if (browser(request).sessionId !== sessionId) fail(401, 'unauthorized')
      const report = reports.get(id)
      const info = updateInfo(id, target)
      if (
        !info ||
        info.state === 'current' ||
        !machines.active.get(id, account.id, report.generation)
      )
        fail(409, 'update_unavailable')
      if (body.failed !== undefined) {
        const job = report.job
        if (!job?.legacy || job.id !== body.failed || job.sessionId !== sessionId)
          fail(409, 'update_unavailable')
        job.result = 'failed'
        return {}
      }
      if (info.state === 'pending') return {}
      const legacy = info.revision === null
      if (legacy && (!key || body.legacy !== 'terminal')) fail(409, 'update_unavailable')
      limitUpdates(id, now())
      report.job = { id: randomUUID(), start: now(), target, legacy, sessionId }
      // Only the initiating browser gets a one-shot bootstrap claim. Never send terminal input
      // in a roster, a notification or an account response.
      return legacy
        ? { job: report.job.id, origin: info.migration ? previous.origin : origin, key }
        : {}
    },
    'POST /api/workspace/mobile-ticket': mobileTicket,
    'POST /api/workspace/registration-code': (context) => sendCode(context, 'signup'),
    'POST /api/workspace/reset-code': (context) => sendCode(context, 'reset'),
    'POST /api/workspace/reset-password': resetPassword,
    'POST /api/workspace/verify-email-code': (context) => sendCode(context, 'verify'),
    'POST /api/workspace/verify-email'({ request, body }) {
      const { account, sessionId } = browser(request)
      checkCode(account.email, body, 'verify', sessionId)
      return transaction(() => {
        consumeCode(codes.verify, account.email, body.challengeId, now())
        mailboxes.enable.run(account.id, account.email)
        return {}
      })
    },
    'POST /api/workspace/register': (context) => authenticate(context, true),
    'POST /api/workspace/login': (context) => authenticate(context, false),
    async 'POST /api/workspace/username'({ request, response, body, ip }) {
      const { account, sessionId } = browser(request)
      const username = readUsername(body.username)
      if (account.username) fail(409, 'username_set')
      if (!validPassword(body.currentPassword)) fail(403, 'invalid_credentials')
      limitPasswordIp(ip, now())
      limitPasswordEmail(account.email, now())
      const existing = accounts.byEmail.get(account.email)
      const current = await hashPassword(body.currentPassword, existing.salt)
      if (!timingSafeEqual(current, existing.password_hash)) fail(403, 'invalid_credentials')
      if (response.destroyed) return {}
      transaction(() => {
        if (
          browser(request).sessionId !== sessionId ||
          !timingSafeEqual(current, accounts.byEmail.get(account.email).password_hash)
        ) {
          fail(401, 'unauthorized')
        }
        claimUsername(account.id, username)
      })
      return { username }
    },
    async 'POST /api/workspace/password'({ request, response, body, ip }) {
      const { account, sessionId } = browser(request)
      const { currentPassword, password } = body
      if (
        !validPassword(currentPassword) ||
        !validPassword(password) ||
        password === currentPassword
      ) {
        fail(400, 'invalid_credentials')
      }
      limitPasswordIp(ip, now())
      limitPasswordEmail(account.email, now())
      const existing = accounts.byEmail.get(account.email)
      const current = await hashPassword(currentPassword, existing.salt)
      if (!timingSafeEqual(current, existing.password_hash)) fail(403, 'invalid_credentials')
      const salt = randomBytes(16)
      const hash = await hashPassword(password, salt)
      const token = randomToken()
      if (response.destroyed) return {}
      transaction(() => {
        if (
          browser(request).sessionId !== sessionId ||
          !accounts.changePassword.run(salt, hash, account.id, current).changes
        ) {
          fail(401, 'unauthorized')
        }
        enrollments.cancel.run(account.id)
        codes.reset.cancel.run(account.email)
        codes.verify.cancel.run(account.email)
        sessions.removeOthers.run(account.id, sessionId)
        sessions.rotate.run(digest(token), now() + SESSION_TTL, sessionId)
      })
      response.setHeader('Set-Cookie', sessionCookies(token, SESSION_TTL / 1000))
      return {}
    },
    'POST /api/workspace/logout'({ request, response }) {
      transaction(() => sessions.remove.run(browser(request).sessionId))
      response.setHeader('Set-Cookie', sessionCookies('', 0))
      return {}
    },
    'PUT /api/workspace/device-key'({ request, body: { key } }) {
      if (!decodeKey(key, 32)) fail(400, 'invalid_key')
      return transaction(() => {
        if (!sessions.setKey.run(key, browser(request).sessionId, key).changes) {
          fail(409, 'key_immutable')
        }
        return {}
      })
    },
    'POST /api/workspace/enrollments'({ request }) {
      return transaction(() => {
        const { account, sessionId } = browser(request)
        const time = now()
        if (enrollments.count.get(account.id, time).count >= 10) fail(429, 'rate_limited')
        const token = randomToken('kwe_')
        const expiresAt = time + ENROLLMENT_TTL
        enrollments.insert.run(digest(token), account.id, sessionId, expiresAt)
        return { token, expiresAt }
      })
    },
    [REVOKE_MACHINE]({ request, id }) {
      return transaction(() => {
        members.device(browser(request).account.id, id, false)
        return {}
      })
    },
    'POST /api/workspace/relay-token'({ request }) {
      return transaction(() => {
        const { account, sessionId } = browser(request)
        return {
          ...grants.issue('kr1', account.id, sessionId),
          ...pool.routes(account.id, sessionId, machineView(account.id).machines),
        }
      }, 'BEGIN')
    },
  }

  const routes = {
    'GET /api/workspace/oauth/providers': () => ({
      providers: social.providers,
      android: social.enabled('android'),
      desktop: social.enabled('desktop'),
    }),
    'GET /api/workspace/registration'() {
      return { registration: members.policy().registration }
    },
    'GET /api/workspace/signup-check'({ response }) {
      if (!registration) fail(503, 'registration_unavailable')
      challengeFrame(response, registration.sitekey, 'signup')
    },
    'GET /api/workspace/reset-check'({ response }) {
      if (!registration) fail(503, 'registration_unavailable')
      challengeFrame(response, registration.sitekey, 'reset')
    },
    async 'GET /api/workspace'({ request, response }) {
      browser(request)
      const target = await currentRelease()
      const snapshot = transaction(() => {
        const session = browser(request)
        members.activity(
          session.account.id,
          header(request, 'x-tutti-client'),
          header(request, 'x-tutti-version'),
        )
        return directory(session, target)
      }, 'BEGIN')
      return sendDirectory(request, response, snapshot)
    },
    'POST /api/workspace/enroll'({ body }) {
      const { tokenHash, relayId, relayKey, hostKey, deviceKey, name } = readEnrollment(body)
      return transaction(() => {
        const time = now()
        const enrollment = enrollments.redeem.get(tokenHash, time, time)
        if (!enrollment) fail(401, 'invalid_enrollment')
        const { accountId } = enrollment
        if (members.disabled(accountId)) fail(401, 'invalid_enrollment')
        if (
          stmt(
            'SELECT 1 FROM workspace_released WHERE relay_id=? OR host_key=? OR device_key=?',
          ).get(relayId, hostKey, deviceKey)
        )
          fail(409, 'fresh_identity_required')
        if (machines.duplicateKey.get(relayId, hostKey, deviceKey)) {
          fail(409, 'machine_binding_conflict')
        }
        if (!machines.hasRoom.get(members.limit(accountId), relayId, accountId, accountId).allowed)
          fail(409, 'device_limit')
        const refreshToken = randomToken('kwr_')
        const generation = randomUUID()
        const machine = machines.bind.get(
          randomUUID(),
          accountId,
          relayId,
          relayKey,
          hostKey,
          deviceKey,
          name,
          digest(refreshToken),
          generation,
        )
        if (!machine) fail(409, 'machine_binding_conflict')
        reports.delete(machine.id)
        pool.forget(machine.id)
        members.audit(accountId, 'enroll', machine.id)
        return {
          familyId: machine.id,
          account: profile(accounts.byId.get(accountId)),
          subscription,
          ...daemonTokens({ id: machine.id, accountId, generation }, refreshToken),
        }
      })
    },
    'POST /api/oauth/token'({ body }) {
      if (body.client_id !== CLIENT) fail(400, 'invalid_client')
      if (body.grant_type !== 'refresh_token') fail(400, 'unsupported_grant_type')
      const hash = tokenDigest(body.refresh_token, 'kwr_')
      const machine = hash && machines.byRefresh.get(hash)
      if (!machine || members.disabled(machine.accountId)) fail(400, 'invalid_grant')
      // A lost refresh response can be retried with the same credential until re-enrollment.
      return daemonTokens(machine, body.refresh_token)
    },
    'POST /api/oauth/revoke'({ body }) {
      if (body.client_id !== CLIENT) fail(400, 'invalid_client')
      const hash = tokenDigest(body.token, 'kwr_')
      if (hash) machines.revokeRefresh.run(hash)
      return {}
    },
    'GET /api/v1/me'({ request }) {
      const { accountId, familyId } = daemon(request)
      return { account: profile(accounts.byId.get(accountId)), subscription, clientId: familyId }
    },
    'PATCH /api/v1/me/clients/current'({ request, body }) {
      return transaction(() => {
        const { accountId, familyId } = daemon(request)
        if (body.name !== undefined) {
          if (!validName(body.name)) fail(400, 'invalid_name')
          machines.rename.run(body.name, familyId, accountId)
        }
        return {}
      })
    },
    'POST /api/v1/relay/token'({ request }) {
      const { accountId, familyId, generation } = daemon(request)
      return grants.issue('kr1', accountId, familyId, generation)
    },
    async 'GET /api/workspace/roster'({ request, response, hostname }) {
      const target = header(request, 'x-tutti-revision') ? await releaseForRoster(request) : null
      const { roster, changes } = transaction(() => {
        const claims = daemon(request)
        const { accountId } = claims
        pool.report(claims.familyId, header(request, 'x-tutti-legs'))
        const changes = {
          ...pool.routes(
            accountId,
            claims.familyId,
            machineView(accountId).machines,
            claims.generation,
          ),
          ...reportUpdate(request, hostname, claims, target),
        }
        return { roster: rosterView(accountId), changes }
      }, 'BEGIN')
      sendRoster(request, response, roster, changes, distribution)
    },
    'GET /api/workspace/relay-network'({ request, response }) {
      browser(request)
      // A script-free document owns the IP sockets. The main workspace CSP stays unchanged.
      response.writeHead(200, {
        'Content-Type': 'text/html; charset=utf-8',
        'Content-Security-Policy': pool.networkPolicy(),
        'Cache-Control': 'no-store',
        'Cross-Origin-Resource-Policy': 'same-origin',
        'Referrer-Policy': 'no-referrer',
        'X-Content-Type-Options': 'nosniff',
        'X-Frame-Options': 'SAMEORIGIN',
      })
      response.end('<!doctype html><html data-relay-network><title>Tutti</title></html>')
    },
    'POST /api/workspace/relay-nodes/prepare'({ request }) {
      return pool.prepare(bearer(request))
    },
    'POST /api/workspace/relay-nodes/claim'({ request, body, ip }) {
      return pool.claim(bearer(request), body.secret, body.domain, ip)
    },
    'POST /api/workspace/relay-nodes/heartbeat'({ request, body }) {
      return pool.heartbeat(bearer(request), body)
    },
    'GET /internal/verify'({ request }) {
      const secret = header(request, 'x-relay-verify-secret')
      if (!secret || !timingSafeEqual(digest(secret), verifySecretHash)) fail(401, 'unauthorized')
      const claims = grants.read('kr1', bearer(request))
      if (!claims) fail(401, 'invalid_token')
      const { accountId, familyId, expiresAt, generation } = claims
      const active = generation
        ? machines.active.get(familyId, accountId, generation)
        : sessions.active.get(familyId, accountId, now())
      if (!active || members.disabled(accountId)) fail(401, 'invalid_token')
      // Relay v0.1.6 adds five minutes to this value when it computes the grant deadline.
      return { accountId, familyId, expiresAt: expiresAt - RELAY_GRACE }
    },
  }

  const server = createServer(
    {
      headersTimeout: 5000,
      requestTimeout: bodyTimeoutMs + 5000,
      connectionsCheckingInterval: 1000,
      maxHeaderSize: 8 * 1024,
    },
    async (request, response) => {
      try {
        const route = `${request.method} ${request.url}`
        const id = MACHINE_PATH.exec(route)?.[1]
        const browserWrite = browserWrites[id && UUID.test(id) ? REVOKE_MACHINE : route]
        const run = browserWrite ?? routes[route]
        const callback =
          request.method === 'GET' &&
          /^\/api\/workspace\/oauth\/(google|github)\/callback\?/.exec(request.url)
        if (!run && !callback) fail(404, 'not_found')

        // During migration, old tabs keep their own cookies and challenge hostname.
        // The trusted proxy sets Host to the literal name of the selected TLS site.
        const host = header(request, 'host')
        const site = previous && host === previous.host ? previous : publicOrigin
        if (
          browserWrite &&
          ((previous && host !== site.host) || header(request, 'origin') !== site.origin)
        )
          fail(403, 'invalid_origin')

        const forwarded =
          nginxSocket && server.address() === nginxSocket ? header(request, 'x-real-ip') : undefined
        const ip =
          forwarded && isIP(forwarded) ? forwarded : (request.socket.remoteAddress ?? 'local')
        const time = now()
        limitRequests(ip, time)
        const readOnly = request.method === 'GET'
        if (
          readOnly &&
          (Number(request.headers['content-length']) > 0 || request.headers['transfer-encoding'])
        ) {
          fail(400, 'unexpected_body')
        }
        if (time >= nextCleanup) {
          for (const store of Object.values(codes)) store.expire.run(time - codeTtl)
          sessions.expire.run(time)
          enrollments.expire.run(time)
          for (const [id, report] of reports)
            if (time - report.seen > updateWindow) reports.delete(id)
          pool.sweep()
          nextCleanup = time + MINUTE
        }
        if (callback) {
          if (site !== publicOrigin) fail(403, 'invalid_origin')
          return social.callback(
            request,
            response,
            callback[1],
            new URL(request.url, origin).searchParams,
          )
        }
        const format = request.url.startsWith('/api/oauth/') ? 'form' : 'json'
        const body = readOnly ? undefined : await parseBody(request, format, bodyTimeoutMs)
        const result = await run({ request, response, body, ip, id, hostname: site.hostname })
        if (!response.writableEnded) send(response, 200, result)
      } catch (error) {
        if (response.writableEnded) return
        const handled = error instanceof HttpError ? error : new HttpError(500, 'server_error')
        const headers = !request.complete
          ? { ...handled.headers, Connection: 'close' }
          : handled.headers
        send(response, handled.status, { error: handled.message }, headers)
      }
    },
  )
  server.maxConnections = 256
  if (warmMarket) server.once('listening', marketDirectory.start)
  server.once('close', () => {
    distribution.stop()
    marketDirectory.stop()
    db.close()
  })
  return server
}

if (process.argv[1] && pathToFileURL(resolve(process.argv[1])).href === import.meta.url) {
  const port = Number(process.env.TUTTI_WORKSPACE_PORT ?? process.env.KETTU_WORKSPACE_PORT ?? 8789)
  if (!Number.isInteger(port) || port < 1 || port > 65535) {
    throw new Error('TUTTI_WORKSPACE_PORT must be an integer between 1 and 65535')
  }
  // Only set this to a socket in a directory accessible to trusted Nginx workers.
  // Nginx must overwrite X-Real-IP with $remote_addr.
  const nginxSocket =
    process.env.TUTTI_WORKSPACE_NGINX_SOCKET ?? process.env.KETTU_WORKSPACE_NGINX_SOCKET
  const server = createAccountService({
    warmMarket: true,
    marketExecutable: process.env.TUTTI_WORKSPACE_MARKET_EXECUTABLE,
    accountExecutable: process.env.TUTTI_WORKSPACE_ACCOUNT_EXECUTABLE,
    installer: process.env.TUTTI_WORKSPACE_INSTALLER,
    onDistributionStatus: (state) => console.info(`Workspace distribution worker ${state}`),
    oauth: oauthEnvironment(process.env),
    origin: process.env.TUTTI_WORKSPACE_ORIGIN ?? process.env.KETTU_WORKSPACE_ORIGIN,
    previousOrigin: process.env.TUTTI_PREVIOUS_ORIGIN,
    onUpdateStatus: ({ target, state, receipt }) =>
      console.info(`Workspace update target=${target} state=${state} receipt=${receipt}`),
    releaseKey: async () => {
      const file = process.env.TUTTI_WORKSPACE_INSTALLER
      if (!file) return null
      return /^update_key='([A-Za-z0-9+/]{59}=)'$/m.exec(await readFile(file, 'utf8'))?.[1]
    },
    store:
      process.env.TUTTI_WORKSPACE_STORE ?? process.env.KETTU_WORKSPACE_STORE ?? 'workspace.sqlite',
    verifySecret: process.env.TUTTI_RELAY_VERIFY_SECRET ?? process.env.KETTU_RELAY_VERIFY_SECRET,
    nginxSocket,
    registration: process.env.TUTTI_MAIL_FROM
      ? {
          secret: process.env.TURNSTILE_SECRET,
          sitekey: process.env.TURNSTILE_SITEKEY,
          key: process.env.TUTTI_REGISTRATION_KEY,
          send: (message) => submitMail(process.env.TUTTI_MAIL_FROM, message),
        }
      : undefined,
  })
  if (nginxSocket) server.listen(nginxSocket)
  else server.listen(port, '127.0.0.1')
}
