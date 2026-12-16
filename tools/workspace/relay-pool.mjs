import {
  createHash,
  createPrivateKey,
  generateKeyPairSync,
  randomBytes,
  randomUUID,
  sign,
} from 'node:crypto'

// This DNS zone is reserved for operator-controlled relays. No user-supplied URLs or fetches.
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
  const sql = (s) => db.prepare(s)
  const all = sql(
    'SELECT id,label,name,priority,enabled,expires,activated,heartbeat IS NOT NULL AS claimed FROM relay_nodes ORDER BY priority,label',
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
  function manage(actor, body) {
    if (members.role(actor) !== 'admin') fail(403, 'forbidden')
    const { action, id, label, name, priority, enabled } = body
    if (action === 'relayList')
      return {
        nodes: inventory.map((n) => ({
          ...n,
          ...reports.get(n.id),
          online: online(n.id),
          domain: n.label + ZONE,
        })),
        now: now(),
      }
    const result = transaction(() => {
      if (action === 'relayCreate') {
        if (
          typeof label !== 'string' ||
          !LABEL.test(label) ||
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
        const node = randomUUID()
        sql(
          'INSERT INTO relay_nodes(id,label,name,priority,enabled,creator,ticket,expires) VALUES(?,?,?,?,1,?,?,?)',
        ).run(node, label, name.trim(), priority, actor, digest(token), expiresAt)
        members.audit(actor, action, node, label)
        return { token, id: node, expiresAt }
      }
      const node = inventory.find((n) => n.id === id)
      if (!node) fail(404, 'not_found')
      if (action === 'relayUpdate' && typeof enabled === 'boolean' && validPriority(priority)) {
        sql('UPDATE relay_nodes SET enabled=?,priority=? WHERE id=?').run(+enabled, priority, id)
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
  function claim(ticket, secret, domain) {
    if (!ticket || typeof secret !== 'string' || !KEY.test(secret) || secret === ticket)
      fail(401, 'invalid_ticket')
    const result = transaction(() => {
      const row = byTicket.get(digest(ticket), now())
      if (
        !row ||
        row.label + ZONE !== domain ||
        members.disabled(row.creator) ||
        members.role(row.creator) !== 'admin'
      )
        fail(401, 'invalid_ticket')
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
        domain: row.label + ZONE,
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
    legs.set(machine, { rtts, seen: now() })
  }
  // A node gets only its own verification key. Backdate by the relay's built-in five-minute
  // grace so that even an offline verifier stops accepting a ticket after 90 seconds.
  function credential(id, account, family, cache) {
    const slot = id + ':' + family + ':' + account
    const time = now()
    const cached = tickets.get(slot)
    if (cache && cached && cached.until > time + 35000) return cached.token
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
    if (cache) tickets.set(slot, { token, until: time + TTL })
    return token
  }
  function routes(account, family, machines) {
    const relays = []
    const mainLegs = {}
    for (const n of inventory) {
      if (!n.enabled || !n.activated) continue
      const hosts = {}
      if (machines)
        for (const machine of machines) {
          const leg = legs.get(machine.id)
          if (!leg || now() - leg.seen >= 20000) continue
          if (leg.rtts.main !== undefined) mainLegs[machine.relayId] = leg.rtts.main
          if (leg.rtts[n.id] !== undefined) hosts[machine.relayId] = leg.rtts[n.id]
        }
      relays.push({
        id: n.id,
        name: n.name,
        url: 'https://' + n.label + ZONE,
        priority: n.priority,
        ...(machines && { hosts, online: online(n.id) }),
        ...(family && { token: credential(n.id, account, family, !machines) }),
      })
    }
    return relays.length ? { relays, ...(family && machines && { mainLegs }) } : {}
  }
  function sweep() {
    for (const [key, value] of tickets) if (value.until <= now()) tickets.delete(key)
    for (const [key, value] of legs) if (now() - value.seen >= 20000) legs.delete(key)
  }
  return { manage, claim, heartbeat, report, routes, sweep }
}
