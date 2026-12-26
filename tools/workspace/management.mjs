import { execFile } from 'node:child_process'
import { createHash, randomUUID, randomBytes } from 'node:crypto'
import { promisify } from 'node:util'

const hash = (text) => createHash('sha256').update(text).digest()
const kinds = ['skill', 'mcp', 'workflow', 'agent-plugin', 'theme', 'agent']
const policyDefaults = { registration: 'open', limit: 100, announcement: '', maintenance: false }

// Access decisions use the current database row, never a role asserted by the caller.
export function management({ db, now, fail, bootstrapAdmin, transaction, reports }) {
  db.exec(`
    CREATE TABLE IF NOT EXISTS workspace_members (
      account_id TEXT PRIMARY KEY REFERENCES accounts(id) ON DELETE CASCADE,
      role TEXT NOT NULL DEFAULT 'user' CHECK(role IN ('admin','user')),
      disabled INTEGER NOT NULL DEFAULT 0,
      device_limit INTEGER,
      created INTEGER, last_login INTEGER
    ) STRICT;
    INSERT OR IGNORE INTO workspace_members(account_id) SELECT id FROM accounts;
    CREATE TABLE IF NOT EXISTS workspace_policy (id INTEGER PRIMARY KEY, value TEXT NOT NULL) STRICT;
    CREATE TABLE IF NOT EXISTS workspace_invites (digest BLOB PRIMARY KEY, expires INTEGER NOT NULL) STRICT;
    CREATE TABLE IF NOT EXISTS workspace_audit (
      seq INTEGER PRIMARY KEY, at INTEGER NOT NULL, actor TEXT NOT NULL,
      action TEXT NOT NULL, target TEXT, detail TEXT
    ) STRICT;
    CREATE TABLE IF NOT EXISTS workspace_activity (
      account_id TEXT NOT NULL, client TEXT NOT NULL, version TEXT NOT NULL, seen INTEGER NOT NULL,
      PRIMARY KEY(account_id,client)
    ) STRICT;
    CREATE TABLE IF NOT EXISTS workspace_devices (
      id TEXT PRIMARY KEY, seen INTEGER NOT NULL, revision INTEGER
    ) STRICT;
    CREATE TABLE IF NOT EXISTS workspace_listings (
      id TEXT PRIMARY KEY, owner TEXT NOT NULL REFERENCES accounts(id),
      name TEXT NOT NULL, description TEXT NOT NULL, kind TEXT NOT NULL,
      url TEXT NOT NULL, version TEXT NOT NULL, state TEXT NOT NULL,
      featured INTEGER NOT NULL DEFAULT 0, updated INTEGER NOT NULL,
      UNIQUE(owner, url, version)
    ) STRICT;
    CREATE TABLE IF NOT EXISTS workspace_released (
      relay_id TEXT PRIMARY KEY, host_key TEXT NOT NULL, device_key TEXT NOT NULL, at INTEGER NOT NULL
    ) STRICT;
  `)
  const stmt = (sql) => db.prepare(sql)
  const lookup = stmt('SELECT * FROM workspace_members WHERE account_id=?')
  const change = stmt(
    'INSERT INTO workspace_audit(at,actor,action,target,detail) VALUES (?,?,?,?,?)',
  )
  const currentPolicy = stmt('SELECT value FROM workspace_policy WHERE id=1')
  const policy = () => ({
    ...policyDefaults,
    ...JSON.parse(currentPolicy.get()?.value ?? '{}'),
  })
  const role = (id) => lookup.get(id)?.role ?? 'user'
  const disabled = (id) => !!lookup.get(id)?.disabled
  const audit = (actor, action, target = null, detail = null) =>
    change.run(now(), actor, action, target, detail)
  const limit = (id) => lookup.get(id)?.device_limit ?? policy().limit
  function validateLimit(value) {
    if (!Number.isInteger(value) || value < 1 || value > 100) fail(400, 'invalid_limit')
    return value
  }
  function text(value, max) {
    if (
      typeof value !== 'string' ||
      value.trim().length > max ||
      !value.trim() ||
      !value.isWellFormed() ||
      /\p{Cc}/u.test(value.trim())
    )
      fail(400, 'invalid_text')
    return value.trim()
  }
  function signup(invite, consume = false) {
    const rule = policy().registration
    if (rule === 'closed') fail(403, 'registration_closed')
    if (rule === 'invite') {
      if (typeof invite !== 'string' || !/^tut_[\w-]{32}$/.test(invite)) fail(403, 'invalid_invite')
      const key = hash(invite)
      if (!stmt('SELECT 1 FROM workspace_invites WHERE digest=? AND expires>?').get(key, now()))
        fail(403, 'invalid_invite')
      if (consume) stmt('DELETE FROM workspace_invites WHERE digest=?').run(key)
    }
  }
  function login(account, created, provider) {
    if (created) {
      stmt('INSERT INTO workspace_members(account_id,role,created) VALUES (?,?,?)').run(
        account.id,
        bootstrapAdmin && account.email === bootstrapAdmin ? 'admin' : 'user',
        now(),
      )
      audit(account.id, 'register')
    }
    if (disabled(account.id)) fail(401, 'invalid_credentials')
    stmt('UPDATE workspace_members SET last_login=? WHERE account_id=?').run(now(), account.id)
    audit(account.id, provider ? 'oauth_login' : 'login', null, provider ?? null)
  }
  const writeDevice =
    stmt(`INSERT INTO workspace_devices VALUES(?,?,?) ON CONFLICT(id) DO UPDATE SET
        seen=excluded.seen, revision=excluded.revision WHERE excluded.seen-seen>=60000 OR revision IS NOT excluded.revision`)
  const writeActivity =
    stmt(`INSERT INTO workspace_activity VALUES(?,?,?,?) ON CONFLICT(account_id,client)
          DO UPDATE SET version=excluded.version,seen=excluded.seen WHERE excluded.seen-seen>=60000 OR version!=excluded.version`)
  function seen(id, revision, time) {
    return writeDevice.run(id, time, revision).changes
  }
  function activity(id, client, version) {
    if (
      !['web', 'mac', 'windows', 'linux', 'android', 'ios'].includes(client) ||
      !/^\d{1,6}\.\d{1,6}\.\d{1,6}$/.test(version ?? '')
    )
      return
    writeActivity.run(id, client, version, now())
  }
  function info(id) {
    const { announcement, maintenance } = policy()
    return {
      ...(role(id) === 'admin' && { admin: true }),
      ...(announcement && { announcement }),
      ...(maintenance && { maintenance: true }),
    }
  }
  function overview() {
    const users =
      stmt(`SELECT a.id,a.email,n.username,m.role,m.disabled,m.device_limit AS deviceLimit,m.created,
      m.last_login AS lastLogin,p.name,p.avatar AS avatarUrl,
      max(coalesce(m.last_login,0),coalesce((SELECT max(seen) FROM workspace_activity WHERE account_id=a.id),0)) AS lastActive,
      (SELECT group_concat(provider) FROM account_identities WHERE account_id=a.id) AS providers, v.account_id IS NOT NULL AS verified,
      (SELECT count(*) FROM machines d WHERE d.account_id=a.id AND d.refresh_hash IS NOT NULL) AS devices
      FROM accounts a JOIN workspace_members m ON m.account_id=a.id LEFT JOIN account_profiles p ON p.account_id=a.id LEFT JOIN account_usernames n ON n.account_id=a.id
      LEFT JOIN recovery_mailboxes v ON v.account_id=a.id ORDER BY m.created DESC,a.email`)
        .all()
        .map((u) => ({
          ...u,
          lastActive: u.lastActive || null,
          providers: u.providers?.split(',') ?? [],
        }))
    const devices =
      stmt(`SELECT d.id,d.name,d.account_id AS owner,d.refresh_hash IS NULL AS revoked,
       w.revision,w.seen FROM machines d LEFT JOIN workspace_devices w ON d.id=w.id ORDER BY w.seen DESC`)
        .all()
        .map((d) => {
          const r = reports.get(d.id)
          return {
            ...d,
            online: !d.revoked && !!r && now() - r.seen < 20000,
            seen: r?.seen ?? d.seen,
            revision: r?.revision ?? d.revision,
            waiting: r?.waiting ?? null,
          }
        })
    const events = stmt(
      'SELECT at, actor, action, target, detail FROM workspace_audit ORDER BY seq DESC LIMIT 200',
    ).all()
    const versions = stmt(
      'SELECT client,version,count(*) AS count FROM workspace_activity WHERE seen>? GROUP BY client,version',
    ).all(now() - 30 * 86400000)
    const listings = stmt('SELECT * FROM workspace_listings ORDER BY updated DESC').all()
    const invites = stmt('SELECT count(*) AS count FROM workspace_invites WHERE expires>?').get(
      now(),
    ).count
    return { users, devices, versions, events, listings, invites, policy: policy(), now: now() }
  }
  function device(actor, id, unbind, admin = false) {
    const row = stmt('SELECT account_id AS owner FROM machines WHERE id=?').get(id)
    if (!row || (!admin && row.owner !== actor)) fail(404, 'not_found')
    if (unbind) {
      // A fresh owner must generate new keys in a clean data directory.
      stmt(
        'INSERT INTO workspace_released SELECT relay_id,host_key,device_key,? FROM machines WHERE id=?',
      ).run(now(), id)
      stmt('DELETE FROM machines WHERE id=?').run(id)
      stmt('DELETE FROM workspace_devices WHERE id=?').run(id)
    } else stmt('UPDATE machines SET refresh_hash=NULL WHERE id=?').run(id)
    reports.delete(id)
    audit(actor, unbind ? 'unbind' : 'revoke', id, row.owner)
  }
  function manage(actor, body) {
    const { action, id } = body
    if (action === 'unbindOwn') {
      if (body.confirm !== id || typeof id !== 'string') fail(400, 'confirmation_required')
      device(actor, id, true)
      return {}
    }
    if (action === 'revoked')
      return {
        devices: stmt(
          'SELECT id,name FROM machines WHERE account_id=? AND refresh_hash IS NULL',
        ).all(actor),
      }
    if (role(actor) !== 'admin') fail(403, 'forbidden')
    if (action === 'catalog') {
      const rows =
        stmt(`SELECT id,owner,name,kind,description,url,version,state,featured FROM workspace_listings
        WHERE state='published' OR owner=? ORDER BY featured DESC,updated DESC`).all(actor)
      return {
        items: rows.map(({ owner, ...item }) => ({
          ...item,
          mine: owner === actor,
          official: false,
        })),
      }
    }
    if (action === 'submit') {
      const name = text(body.name, 72),
        description = text(body.description, 480),
        version = text(body.version, 32)
      const url = URL.parse(text(body.url, 260))
      if (
        !kinds.includes(body.kind) ||
        !/^\d+\.\d+\.\d+$/.test(version) ||
        url?.origin !== 'https://github.com' ||
        url.username ||
        url.password ||
        url.search ||
        url.hash ||
        !/^\/[\w.-]+\/[\w.-]+\/?$/.test(url.pathname)
      )
        fail(400, 'invalid_submission')
      if (
        stmt('SELECT count(*) AS n FROM workspace_listings WHERE owner=? AND updated>?').get(
          actor,
          now() - 86400000,
        ).n >= 12
      )
        fail(429, 'rate_limited')
      const key = randomUUID()
      if (
        !stmt(`INSERT OR IGNORE INTO workspace_listings VALUES(?,?,?,?,?,?,?,'pending',0,?)`).run(
          key,
          actor,
          name,
          description,
          body.kind,
          url.href.replace(/\/$/, ''),
          version,
          now(),
        ).changes
      )
        fail(409, 'duplicate')
      audit(actor, 'submit', key)
      return { id: key }
    }
    if (action === 'overview') return overview()
    if (action === 'policy') {
      const { registration, maintenance, announcement } = body
      if (
        !['open', 'closed', 'invite'].includes(registration) ||
        typeof maintenance !== 'boolean' ||
        typeof announcement !== 'string' ||
        announcement.length > 500
      )
        fail(400, 'invalid_policy')
      const value = {
        registration,
        maintenance,
        announcement: announcement.trim(),
        limit: validateLimit(body.limit),
      }
      stmt('INSERT OR REPLACE INTO workspace_policy VALUES(1,?)').run(JSON.stringify(value))
      audit(actor, action, null, registration)
      return {}
    }
    if (action === 'invite') {
      const invite = 'tut_' + randomBytes(24).toString('base64url')
      stmt('DELETE FROM workspace_invites WHERE expires<=?').run(now())
      stmt('INSERT INTO workspace_invites VALUES(?,?)').run(hash(invite), now() + 86400000)
      audit(actor, action)
      return { invite }
    }
    if (typeof id !== 'string' || id.length !== 36) fail(400, 'invalid_id')
    if (action === 'revoke' || action === 'unbind') {
      if (body.confirm !== id) fail(400, 'confirmation_required')
      device(actor, id, action === 'unbind', true)
      return {}
    }
    if (action === 'review') {
      const { state } = body
      if (!['published', 'rejected', 'hidden'].includes(state)) fail(400, 'invalid_state')
      const row = stmt('SELECT * FROM workspace_listings WHERE id=?').get(id)
      if (!row) fail(404, 'not_found')
      const kind = body.kind ?? row.kind
      if (!kinds.includes(kind)) fail(400, 'invalid_kind')
      if (state === 'published')
        stmt(
          "UPDATE workspace_listings SET state='hidden',featured=0 WHERE owner=? AND url=? AND state='published'",
        ).run(row.owner, row.url)
      stmt('UPDATE workspace_listings SET state=?,kind=?,featured=?,updated=? WHERE id=?').run(
        state,
        kind,
        Number(state === 'published' && body.featured === true),
        now(),
        id,
      )
      audit(actor, action, id, state)
      return {}
    }
    const u = lookup.get(id)
    if (!u) fail(404, 'not_found')
    if (action === 'role' || action === 'disable') {
      if (id === actor) fail(409, 'self_change')
      if (action === 'role') {
        if (!['user', 'admin'].includes(body.role) || u.disabled) fail(400, 'invalid_role')
        stmt('UPDATE workspace_members SET role=? WHERE account_id=?').run(body.role, id)
        audit(actor, action, id, body.role)
      } else {
        if (typeof body.disabled !== 'boolean') fail(400, 'invalid_status')
        stmt('UPDATE workspace_members SET disabled=? WHERE account_id=?').run(
          Number(body.disabled),
          id,
        )
        if (body.disabled) {
          stmt('DELETE FROM sessions WHERE account_id=?').run(id)
          stmt('DELETE FROM enrollments WHERE account_id=?').run(id)
          stmt('UPDATE machines SET refresh_hash=NULL WHERE account_id=?').run(id)
        }
        audit(actor, body.disabled ? 'disable' : 'enable', id)
      }
    } else if (action === 'limit') {
      stmt('UPDATE workspace_members SET device_limit=? WHERE account_id=?').run(
        body.limit === null ? null : validateLimit(body.limit),
        id,
      )
      audit(actor, action, id, String(body.limit ?? 'default'))
    } else fail(400, 'invalid_action')
    return {}
  }
  return {
    role,
    disabled,
    login,
    limit,
    audit,
    info,
    signup,
    policy,
    activity,
    seen,
    device,
    run: (actor, body) => transaction(() => manage(actor, body)),
  }
}

// Only public metadata crosses this boundary. Installation still uses the host's consent flow.
export function officialItems(items) {
  if (!Array.isArray(items)) throw new Error('Invalid directory')
  return items
    .filter(
      (i) =>
        i?.official === true &&
        i.visibility === 'public' &&
        kinds.includes(i.kind) &&
        typeof i.id === 'string' &&
        /^[a-z0-9_-]{1,80}$/i.test(i.id) &&
        typeof i.name === 'string' &&
        typeof i.description === 'string',
    )
    .map((i) => ({
      id: i.id,
      name: i.name.slice(0, 100),
      description: i.description.slice(0, 480),
      kind: i.kind,
      version: typeof i.version === 'string' ? i.version.slice(0, 32) : '',
    }))
}

const DIRECTORY = 'https://www.kettu.sh/api/v1/marketplace/directory'
const MAX_DIRECTORY_BYTES = 8 * 1024 * 1024
const MAX_DIRECTORY_PAGES = 64
const REFRESH_MS = 45_000
const RETRY_MS = 15_000
const IDLE_REFRESH_MS = 5 * 60_000
const runFile = promisify(execFile)

async function fetchNativeDirectory(executable, signal) {
  // Do not pass the service's credentials or a caller-provided URL to the worker.
  const { stdout } = await runFile(executable, ['refresh'], {
    env: {},
    signal,
    timeout: 20_000,
    killSignal: 'SIGKILL',
    // Normalized entries add missing fields even when upstream omits them.
    maxBuffer: 4 * MAX_DIRECTORY_BYTES,
  })
  const items = JSON.parse(stdout)
  if (!Array.isArray(items)) throw new Error('Invalid directory')
  return items
}

// A cursor is opaque data, never a URL. No account or installation credential crosses origins.
async function fetchDirectory(request, lifetime) {
  const signal = AbortSignal.any([lifetime, AbortSignal.timeout(20_000)])
  const ids = new Set()
  let total
  const seen = new Set()
  const listings = new Map()
  let cursor
  let bytes = 0
  do {
    const url = new URL(DIRECTORY)
    if (cursor) url.searchParams.set('cursor', cursor)
    const response = await request(url, {
      credentials: 'omit',
      redirect: 'error',
      signal,
      headers: { Accept: 'application/json', 'Cache-Control': 'no-cache' },
    })
    if (!response.ok) {
      await response.body?.cancel()
      throw new Error('Marketplace unavailable')
    }
    const chunks = []
    for await (const chunk of response.body) {
      bytes += chunk.length
      if (bytes > MAX_DIRECTORY_BYTES) throw new Error('Marketplace response too large')
      chunks.push(chunk)
    }
    const page = JSON.parse(Buffer.concat(chunks).toString('utf8'))
    if (!Array.isArray(page?.items)) throw new Error('Invalid directory page')
    if (page.total != null) {
      if (
        !Number.isSafeInteger(page.total) ||
        page.total < 0 ||
        (total !== undefined && total !== page.total)
      )
        throw new Error('Inconsistent directory total')
      total = page.total
    }
    for (const item of page.items) {
      if (typeof item?.id === 'string') ids.add(item.id)
      if (item?.visibility !== 'public' || typeof item.official !== 'boolean') continue
      const kind = item.kind === 'mcp-server' ? 'mcp' : item.kind
      if (![...kinds, 'avatar-pack', 'card'].includes(kind)) continue
      if (
        typeof item.id !== 'string' ||
        !/^[a-z0-9_-]{1,80}$/i.test(item.id) ||
        typeof item.name !== 'string' ||
        typeof item.description !== 'string'
      ) {
        throw new Error('Invalid public listing')
      }
      const locales = {}
      for (const [lang, entry] of Object.entries(item.locales ?? {}).slice(0, 25)) {
        if (!/^[a-z]{2,3}(?:-[a-z0-9]{2,8})*$/i.test(lang) || !entry || typeof entry !== 'object')
          continue
        locales[lang] = {
          ...(typeof entry.title === 'string'
            ? { title: entry.title.slice(0, 100) }
            : typeof entry.name === 'string'
              ? { title: entry.name.slice(0, 100) }
              : {}),
          ...(typeof entry.description === 'string'
            ? { description: entry.description.slice(0, 480) }
            : {}),
        }
      }
      listings.set(item.id, {
        slug: typeof item.slug === 'string' ? item.slug.slice(0, 100) : '',
        category: typeof item.category === 'string' ? item.category.slice(0, 50) : null,
        ...(Array.isArray(item.tags)
          ? {
              tags: item.tags
                .filter((tag) => typeof tag === 'string' && tag.length <= 64)
                .slice(0, 20),
            }
          : {}),
        ...(kind === 'avatar-pack' && item.avatarPack && { avatarPack: item.avatarPack }),
        ...(kind === 'theme' && Array.isArray(item.theme?.modes)
          ? { modes: ['light', 'dark'].filter((mode) => item.theme.modes.includes(mode)) }
          : {}),
        installs: Number.isSafeInteger(item.installs) && item.installs >= 0 ? item.installs : null,
        updatedAt: typeof item.updatedAt === 'string' ? item.updatedAt.slice(0, 40) : '',
        ...(Object.keys(locales).length ? { locales } : {}),
        id: item.id,
        name: item.name.slice(0, 100),
        description: item.description.slice(0, 480),
        kind,
        version: typeof item.version === 'string' ? item.version.slice(0, 32) : '',
        official: item.official,
        handle: typeof item.handle === 'string' ? item.handle.slice(0, 80) : '',
        visibility: 'public',
      })
    }
    cursor = page.next
    if (cursor == null) break
    if (
      typeof cursor !== 'string' ||
      !/^[A-Za-z0-9+/=_-]{1,256}$/.test(cursor) ||
      seen.has(cursor) ||
      seen.size >= MAX_DIRECTORY_PAGES - 1
    )
      throw new Error('Invalid marketplace cursor')
    seen.add(cursor)
  } while (cursor)
  // Even a valid final page can be incomplete if a listing moved between pages.
  if ((total !== undefined && ids.size !== total) || (!listings.size && total !== 0))
    throw new Error('Incomplete directory')
  return [...listings.values()]
}

const AVATAR_IMAGE_LIMIT = 128 * 1024
const AVATAR_MIMES = new Map([
  ['image/png', '.png'],
  ['image/webp', '.webp'],
  ['image/svg+xml', '.svg'],
])

// The mirror retains only public samples. It never takes a file URL from a client.
function visiblePack(row) {
  const { avatarPack, ...fields } = row
  if (!avatarPack) return fields
  if (
    row.kind !== 'avatar-pack' ||
    row.visibility !== 'public' ||
    !/^[a-z2-7]{10}$/.test(row.id) ||
    !/^\d+\.\d+\.\d+(?:-[a-zA-Z0-9.-]+)?$/.test(row.version) ||
    !Number.isSafeInteger(avatarPack.count) ||
    avatarPack.count < 1 ||
    avatarPack.count > 24 ||
    !Array.isArray(avatarPack.sample)
  )
    return fields
  const sample = []
  const prefix =
    '/api/v1/marketplace/listings/' + row.id + '/versions/' + row.version + '/files/assets/'
  for (const entry of avatarPack.sample.slice(0, Math.min(4, avatarPack.count))) {
    if (
      typeof entry?.id !== 'string' ||
      !/^[a-z0-9_-]{1,48}$/.test(entry.id) ||
      typeof entry.name !== 'string' ||
      entry.name.length > 100 ||
      !['tinted', 'fullBleed'].includes(entry.mode)
    )
      continue
    const states = {}
    for (const state of ['idle', 'working', 'needs', 'paused', 'done']) {
      const ref = entry.states?.[state]
      if (
        typeof ref?.url !== 'string' ||
        !ref.url.startsWith(prefix) ||
        ref.url.length > 1024 ||
        typeof ref.sha256 !== 'string' ||
        !/^[a-f0-9]{64}$/i.test(ref.sha256) ||
        !AVATAR_MIMES.has(ref.type) ||
        !ref.url.toLowerCase().endsWith(AVATAR_MIMES.get(ref.type))
      )
        continue
      if (
        !ref.url
          .slice(prefix.length)
          .split('/')
          .every((p) => /^[A-Za-z0-9._~-]+$/.test(p) && p !== '.' && p !== '..')
      )
        continue
      states[state] = { type: ref.type, url: ref.url, sha256: ref.sha256.toLowerCase() }
    }
    if (states.idle)
      sample.push({
        id: entry.id,
        name: entry.name,
        mode: entry.mode,
        ...(typeof entry.palette === 'string' &&
          entry.palette.length <= 16 && { palette: entry.palette }),
        states,
      })
  }
  if (sample.length) fields.avatarPack = { count: avatarPack.count, sample }
  return fields
}

function avatarCache(request, lifetime) {
  const cache = new Map()
  const loading = new Map()
  let size = 0
  async function download(ref) {
    const response = await request(new URL(ref.url, DIRECTORY), {
      signal: AbortSignal.any([lifetime, AbortSignal.timeout(8_000)]),
      credentials: 'omit',
      redirect: 'error',
      headers: { Accept: ref.type },
    })
    if (!response.ok) {
      await response.body?.cancel()
      return null
    }
    const chunks = []
    let bytes = 0
    for await (const chunk of response.body) {
      bytes += chunk.length
      if (bytes > AVATAR_IMAGE_LIMIT) return null
      chunks.push(chunk)
    }
    const file = Buffer.concat(chunks)
    if (!bytes || createHash('sha256').update(file).digest('hex') !== ref.sha256) return null
    const data = file.toString('base64')
    size += data.length
    cache.set(ref.sha256, data)
    while (size > 8 * 1024 * 1024) {
      const first = cache.keys().next().value
      size -= cache.get(first).length
      cache.delete(first)
    }
    return data
  }
  return async (ref) => {
    const key = ref.sha256
    if (cache.has(key)) return cache.get(key)
    if (loading.has(key)) return loading.get(key)
    if (loading.size >= 12) return null
    const pending = download(ref)
      .catch(() => null)
      .finally(() => loading.delete(key))
    loading.set(key, pending)
    return pending
  }
}

// Coalesce viewers. A failed page must not replace a good catalog with a partial result.
export function createMarketMirror({ request = fetch, now = Date.now, db, executable } = {}) {
  db?.exec(
    'CREATE TABLE IF NOT EXISTS public_market_snapshot (id INTEGER PRIMARY KEY CHECK(id=1), checked_at INTEGER NOT NULL, items TEXT NOT NULL) STRICT',
  )
  const saved = db?.prepare('SELECT checked_at, items FROM public_market_snapshot WHERE id=1').get()
  let snapshot = { items: [], checkedAt: null, stale: true }
  if (saved) {
    try {
      const items = JSON.parse(saved.items)
      if (Array.isArray(items))
        snapshot = { items: items.map(visiblePack), checkedAt: saved.checked_at, stale: true }
    } catch {
      // A damaged optional cache cannot block account service startup.
    }
  }
  const bodies = new WeakMap()
  const officialBodies = new WeakMap()
  const avatarBodies = new WeakMap()
  const lifetime = new AbortController()
  const asset = avatarCache(request, lifetime.signal)
  const load = executable
    ? () => fetchNativeDirectory(executable, lifetime.signal)
    : () => fetchDirectory(request, lifetime.signal)
  let nextRead = 0
  let retry = RETRY_MS
  let pending
  let timer
  let active = false

  function schedule(delay) {
    if (!active) return
    clearTimeout(timer)
    // Elapsed time drives the periodic read, even if the wall clock moves backwards.
    timer = setTimeout(() => void refresh(), delay)
    timer.unref()
  }

  async function refresh() {
    if (lifetime.signal.aborted) return snapshot
    pending ??= load()
      .then((raw) => {
        if (lifetime.signal.aborted) return
        const items = raw.map(visiblePack)
        const checkedAt = now()
        const json = JSON.stringify(items)
        db?.prepare('INSERT OR REPLACE INTO public_market_snapshot VALUES (1,?,?)').run(
          checkedAt,
          json,
        )
        snapshot = { items, checkedAt, stale: false }
        const target = items.some((item) => item.avatarPack) ? avatarBodies : bodies
        target.set(
          snapshot,
          Buffer.from(`{"items":${json},"checkedAt":${JSON.stringify(checkedAt)},"stale":false}`),
        )
        nextRead = checkedAt + REFRESH_MS
        retry = RETRY_MS
        schedule(IDLE_REFRESH_MS)
      })
      .catch(() => {
        if (lifetime.signal.aborted) return
        snapshot = { ...snapshot, stale: true }
        nextRead = now() + retry
        schedule(retry)
        retry = Math.min(retry * 2, IDLE_REFRESH_MS)
      })
      .finally(() => {
        pending = undefined
      })
    await pending
    return snapshot
  }

  async function catalog() {
    return now() < nextRead ? snapshot : refresh()
  }

  // A browser has a shorter request timeout than the upstream multi-page fetch.
  // Serve the last complete result immediately during warm-up or a background read.
  catalog.visible = async () => {
    if (snapshot.checkedAt === null) return catalog()
    if (pending || now() < nextRead) return snapshot
    let fallback
    try {
      return await Promise.race([
        refresh(),
        new Promise((resolve) => {
          fallback = setTimeout(() => resolve(snapshot), 1_500)
          fallback.unref()
        }),
      ])
    } finally {
      clearTimeout(fallback)
    }
  }

  function findAsset(id, version, sha) {
    const row = snapshot.items.find((item) => item.id === id && item.version === version)
    for (const avatar of row?.avatarPack?.sample ?? []) {
      for (const ref of Object.values(avatar.states)) {
        if (ref.sha256 === sha) return ref
      }
    }
    return null
  }
  catalog.avatar = async (id, version, sha) => {
    const ref = findAsset(id, version, sha)
    if (!ref || lifetime.signal.aborted) return null
    const data = await asset(ref)
    const current = findAsset(id, version, sha)
    if (!data || lifetime.signal.aborted || current?.url !== ref.url || current.type !== ref.type)
      return null
    return { type: ref.type, data }
  }
  catalog.body = async (official = false, avatars = false) => {
    const current = await catalog.visible()
    const cache = official ? officialBodies : avatars ? avatarBodies : bodies
    if (!cache.has(current)) {
      const items = official
        ? officialItems(current.items)
        : avatars
          ? current.items
          : current.items.map((item) =>
              item.avatarPack ? { ...item, avatarPack: undefined } : item,
            )
      const data = { ...current, items }
      cache.set(current, Buffer.from(JSON.stringify(data)))
    }
    return cache.get(current)
  }

  // One cache per service, independent of the number of connected clients.
  catalog.start = () => {
    if (active || lifetime.signal.aborted) return
    active = true
    if (now() < nextRead) schedule(nextRead - now())
    else void catalog()
  }
  catalog.stop = () => {
    active = false
    clearTimeout(timer)
    lifetime.abort()
  }
  return catalog
}
