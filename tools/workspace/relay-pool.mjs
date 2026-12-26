import {
  createHash,
  createPrivateKey,
  generateKeyPairSync,
  randomBytes,
  randomUUID,
  sign,
} from 'node:crypto'

import { isIPv4 } from 'node:net'

// Dots cannot occur in the original DNS labels. A pending automatic claim
// reserves its own slot until the proxy identifies the connecting machine.
const addressOf = (label) => (label.startsWith('@') ? 'auto' : isIPv4(label) ? label : label + ZONE)
function publicIPv4(value) {
  if (typeof value !== 'string' || !isIPv4(value)) return false
  const [a, b, c] = value.split('.').map(Number)
  return (
    a > 0 &&
    a < 224 &&
    a !== 10 &&
    a !== 127 &&
    !(a === 100 && b >= 64 && b <= 127) &&
    !(a === 169 && b === 254) &&
    !(a === 172 && b >= 16 && b <= 31) &&
    !(a === 192 && (b === 168 || (b === 0 && (c === 0 || c === 2)) || (b === 88 && c === 99))) &&
    !(a === 198 && (b === 18 || b === 19 || (b === 51 && c === 100))) &&
    !(a === 203 && b === 0 && c === 113)
  )
}

const ZONE = '.relay.sparkon.cn'
const LABEL = /^[a-z0-9](?:[a-z0-9-]{0,45}[a-z0-9])?$/
const KEY = /^[A-Za-z0-9_-]{43}$/
const TTL = 90000
const digest = (value) => createHash('sha256').update(value).digest()
const validPriority = (n) => Number.isInteger(n) && n >= 0 && n <= 100
const metric = (n) => (Number.isFinite(n) && n >= 0 && n <= Number.MAX_SAFE_INTEGER ? n : null)

export function relayPool({ db, now, fail, members, transaction }) {
  db.exec(`CREATE TABLE IF NOT EXISTS relay_nodes (
    id TEXT PRIMARY KEY, label TEXT UNIQUE NOT NULL, name TEXT NOT NULL,
    priority INTEGER NOT NULL, enabled INTEGER NOT NULL, creator TEXT NOT NULL,
    ticket BLOB UNIQUE, expires INTEGER NOT NULL, heartbeat BLOB UNIQUE,
    signing BLOB, activated INTEGER
  ) STRICT`)
  const columns = db.prepare('PRAGMA table_info(relay_nodes)').all()
  for (const column of ['bulk', 'draining']) {
    if (!columns.some((c) => c.name === column))
      db.exec('ALTER TABLE relay_nodes ADD COLUMN ' + column + ' INTEGER NOT NULL DEFAULT 0')
  }
  const sql = (s) => db.prepare(s)
  const all = sql(
    'SELECT id,label,name,priority,enabled,bulk,draining,expires,activated,heartbeat IS NOT NULL AS claimed FROM relay_nodes ORDER BY priority,label',
  )
  const signing = sql('SELECT signing FROM relay_nodes WHERE id=?')
  const byTicket = sql(
    'SELECT id,label,creator FROM relay_nodes WHERE ticket=? AND expires>? AND enabled=1',
  )
  const bySecret = sql('SELECT id,activated,enabled FROM relay_nodes WHERE heartbeat=?')
  const activate = sql('UPDATE relay_nodes SET activated=? WHERE id=?')
  const reports = new Map()
  const legs = new Map()
  const keys = new Map()
  const tickets = new Map()
  let inventory = all.all()
  const refresh = () => {
    inventory = all.all()
    tickets.clear()
  }
  const online = (id) => {
    const r = reports.get(id)
    return !!r?.ready && now() - r.seen < 75000
  }
  // Count only authenticated control sessions. Heartbeats, probes and warm
  // standbys are not sessions. Old hosts report no counts, not zero usage.
  function activity(id) {
    let total = null
    for (const leg of legs.values()) {
      if (now() - leg.seen >= 20000 || !leg.active) continue
      total = (total ?? 0) + (leg.active[id] ?? 0)
    }
    return total
  }
  function penalty(id) {
    const report = reports.get(id)
    if (!report || !online(id)) return 0
    // A conservative load proxy for older nodes that do not report core count.
    const load = (report.load ?? 0) / (report.cores ?? 2)
    return Math.min(500, Math.round(Math.max(0, load - 0.75) * 80))
  }
  function manage(actor, body) {
    if (members.role(actor) !== 'admin') fail(403, 'forbidden')
    const { action, id, name, priority, enabled } = body
    if (action === 'relayList')
      return {
        primaryActive: activity('main'),
        nodes: inventory.map((n) => ({
          ...n,
          ...reports.get(n.id),
          online: online(n.id),
          active: activity(n.id),
          penaltyMs: penalty(n.id),
          domain: addressOf(n.label),
        })),
        now: now(),
      }
    const result = transaction(() => {
      if (action === 'relayCreate') {
        const node = randomUUID()
        const ipMode = body.mode === 'ip'
        const label = ipMode ? (body.address === '' ? '@' + node : body.address) : body.label
        if (
          typeof label !== 'string' ||
          (ipMode ? body.address !== '' && !publicIPv4(label) : !LABEL.test(label)) ||
          typeof name !== 'string' ||
          !name.trim() ||
          name.length > 48 ||
          /\p{C}/u.test(name) ||
          !validPriority(priority)
        )
          fail(400, 'invalid_node')
        if (inventory.some((n) => n.label === label)) fail(409, 'duplicate_node')
        if (inventory.length >= 7) fail(409, 'node_limit')
        const token = randomBytes(32).toString('base64url')
        const expiresAt = now() + 600000
        sql(
          'INSERT INTO relay_nodes(id,label,name,priority,enabled,creator,ticket,expires) VALUES(?,?,?,?,1,?,?,?)',
        ).run(node, label, name.trim(), priority, actor, digest(token), expiresAt)
        members.audit(actor, action, node, label)
        return { token, id: node, expiresAt, domain: addressOf(label) }
      }
      const node = inventory.find((n) => n.id === id)
      if (!node) fail(404, 'not_found')
      if (action === 'relayUpdate' && typeof enabled === 'boolean' && validPriority(priority)) {
        if (
          [body.bulk, body.draining].some((flag) => flag !== undefined && typeof flag !== 'boolean')
        )
          fail(400, 'invalid_node')
        sql('UPDATE relay_nodes SET enabled=?,priority=?,bulk=?,draining=? WHERE id=?').run(
          +enabled,
          priority,
          +(body.bulk ?? node.bulk),
          +(body.draining ?? node.draining),
          id,
        )
      } else if (action === 'relayDelete') {
        sql('DELETE FROM relay_nodes WHERE id=?').run(id)
        reports.delete(id)
        keys.delete(id)
      } else fail(400, 'invalid_node')
      members.audit(actor, action, id, node.label)
      return {}
    })
    refresh()
    return result
  }
  function pending(ticket) {
    if (!ticket || !KEY.test(ticket)) fail(401, 'invalid_ticket')
    const row = byTicket.get(digest(ticket), now())
    if (!row || members.disabled(row.creator) || members.role(row.creator) !== 'admin')
      fail(401, 'invalid_ticket')
    return row
  }
  function prepare(ticket) {
    return { domain: addressOf(pending(ticket).label) }
  }
  function claim(ticket, secret, domain, ip) {
    if (!ticket || typeof secret !== 'string' || !KEY.test(secret) || secret === ticket)
      fail(401, 'invalid_ticket')
    const result = transaction(() => {
      const row = pending(ticket)
      if (addressOf(row.label) !== domain) fail(401, 'invalid_ticket')
      if (row.label.startsWith('@')) {
        if (!publicIPv4(ip)) fail(400, 'public_ipv4_required')
        if (inventory.some((n) => n.label === ip)) fail(409, 'duplicate_node')
        sql('UPDATE relay_nodes SET label=? WHERE id=?').run(ip, row.id)
        row.label = ip
      }
      const pair = generateKeyPairSync('ed25519')
      if (bySecret.get(digest(secret))) fail(409, 'duplicate_node')
      sql('UPDATE relay_nodes SET ticket=NULL,heartbeat=?,signing=? WHERE id=?').run(
        digest(secret),
        pair.privateKey.export({ format: 'der', type: 'pkcs8' }),
        row.id,
      )
      members.audit(row.creator, 'relayClaim', row.id, row.label)
      return {
        id: row.id,
        domain: addressOf(row.label),
        publicKey: pair.publicKey.export({ format: 'jwk' }).x,
      }
    })
    refresh()
    return result
  }
  function heartbeat(secret, body) {
    const node = secret && bySecret.get(digest(secret))
    if (!node) fail(401, 'invalid_node')
    if (
      typeof body.ready !== 'boolean' ||
      typeof body.version !== 'string' ||
      !/^\d{1,3}\.\d{1,3}\.\d{1,3}$/.test(body.version)
    )
      fail(400, 'invalid_report')
    const seen = now()
    reports.set(node.id, {
      seen,
      ready: body.ready,
      version: body.version,
      connections: metric(body.connections),
      bytes: metric(body.bytes),
      load: metric(body.load),
      cores:
        Number.isInteger(body.cores) && body.cores >= 1 && body.cores <= 2048 ? body.cores : null,
      memory: metric(body.memory),
    })
    if (!node.activated && body.ready) {
      activate.run(seen, node.id)
      refresh()
    }
    return { enabled: !!node.enabled }
  }
  function report(machine, raw) {
    if (!inventory.length || !raw || raw.length > 1024) return
    let values
    try {
      values = JSON.parse(raw)
    } catch {
      return
    }
    if (!values || typeof values !== 'object') return
    const rtts = {}
    if (metric(values.main) !== null && values.main <= 60000) rtts.main = values.main
    for (const { id } of inventory)
      if (metric(values[id]) !== null && values[id] <= 60000) rtts[id] = values[id]
    const active =
      values.active && typeof values.active === 'object' && !Array.isArray(values.active)
        ? {}
        : null
    if (active)
      for (const id of ['main', ...inventory.map((n) => n.id)]) {
        const count = values.active[id]
        if (Number.isInteger(count) && count >= 0 && count <= 4096) active[id] = count
      }
    legs.set(machine, { rtts, active, seen: now() })
  }
  // A node gets only its own verification key. Backdate by the relay's built-in five-minute
  // grace so that even an offline verifier stops accepting a ticket after 90 seconds.
  function credential(id, account, family, generation) {
    const slot = id + ':' + family + ':' + account
    const time = now()
    const cached = tickets.get(slot)
    if (
      generation &&
      cached?.generation === generation &&
      time >= cached.until - TTL &&
      cached.until > time + 35000
    )
      return cached.token
    let key = keys.get(id)
    if (!key) {
      key = createPrivateKey({
        key: Buffer.from(signing.get(id).signing),
        format: 'der',
        type: 'pkcs8',
      })
      keys.set(id, key)
    }
    const i = time - 300000
    const message = Buffer.from(
      JSON.stringify({ k: 'edge', a: account, f: family, i, e: i + TTL }),
    ).toString('base64url')
    const token =
      'kr1.' +
      message +
      '.' +
      sign(null, Buffer.from('kettu-relay-token/1\n' + message), key).toString('base64url')
    if (tickets.size >= 4096) tickets.clear()
    if (generation) tickets.set(slot, { generation, token, until: time + TTL })
    return token
  }
  function routes(account, family, machines, generation) {
    const relays = []
    const mainLegs = {}
    const time = now()
    const peers = []
    for (const { id, relayId } of machines) {
      if (id === family) continue
      const leg = legs.get(id)
      if (!leg || time - leg.seen >= 20000) continue
      if (leg.rtts.main !== undefined) mainLegs[relayId] = leg.rtts.main
      peers.push([relayId, leg.rtts])
    }
    for (const n of inventory) {
      // A draining node keeps its authenticated control connection only.
      if (!n.enabled || !n.activated || (n.draining && !generation)) continue
      const hosts = {}
      if (!n.draining)
        for (const [relayId, rtts] of peers) {
          if (rtts[n.id] !== undefined) hosts[relayId] = rtts[n.id]
        }
      relays.push({
        id: n.id,
        name: n.name,
        url: 'https://' + addressOf(n.label),
        priority: n.priority,
        bulk: !!n.bulk,
        penaltyMs: penalty(n.id),
        hosts,
        online: !n.draining && online(n.id),
        ...(family && { token: credential(n.id, account, family, generation) }),
      })
    }
    return relays.length ? { relays, mainLegs } : {}
  }
  function networkPolicy() {
    const sources = inventory
      .filter((n) => n.enabled && n.activated && publicIPv4(n.label))
      .map((n) => 'wss://' + n.label + '/v1/hosts/ https://' + n.label + '/v1/ping')
    return (
      "default-src 'none'; base-uri 'none'; form-action 'none'; frame-ancestors 'self'; connect-src " +
      (sources.join(' ') || "'none'")
    )
  }
  function sweep() {
    for (const [key, value] of tickets) if (value.until <= now()) tickets.delete(key)
    for (const [key, value] of legs) if (now() - value.seen >= 20000) legs.delete(key)
  }
  return {
    manage,
    prepare,
    claim,
    heartbeat,
    report,
    routes,
    networkPolicy,
    sweep,
    forget: (id) => legs.delete(id),
  }
}
