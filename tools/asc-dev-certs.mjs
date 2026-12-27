// Snapshots and cleans up ephemeral Apple Development certificates created by Xcode via the
// App Store Connect API during headless CI archives.
//
// Usage (Node.js 24.2+):
//   node tools/asc-dev-certs.mjs snapshot --out <snapshot.json>
//   node tools/asc-dev-certs.mjs cleanup --snapshot <snapshot.json> [--dry-run]
//
// Authentication uses ASC_KEY_PATH and ASC_KEY_ID (plus ASC_ISSUER_ID for team keys).

import { createPrivateKey, sign } from 'node:crypto'
import { existsSync, mkdirSync, readFileSync, writeFileSync } from 'node:fs'
import { basename, dirname } from 'node:path'
import { parseArgs } from 'node:util'

const API = 'https://api.appstoreconnect.apple.com'
const KEY_FILE = /^(?:Auth|Api)Key_(\w+)\.p8$/
const DEV_CERT_TYPES = 'DEVELOPMENT,IOS_DEVELOPMENT'

export function selectEphemeralApiCertificates(beforeIds, currentCertificates) {
  const known = new Set(beforeIds)
  return currentCertificates.filter((cert) => {
    if (!cert?.id || known.has(cert.id)) return false
    const name = cert.attributes?.name ?? ''
    const displayName = cert.attributes?.displayName ?? ''
    return /created via api/i.test(name) || /created via api/i.test(displayName)
  })
}

function loadApiKey() {
  const path = process.env.ASC_KEY_PATH
  if (!path) throw new Error('Set ASC_KEY_PATH to the App Store Connect .p8 key file')
  const id = process.env.ASC_KEY_ID ?? basename(path).match(KEY_FILE)?.[1]
  if (!id) throw new Error(`Set ASC_KEY_ID: ${basename(path)} does not name its key`)
  return { id, privateKey: createPrivateKey(readFileSync(path)) }
}

function makeToken(key) {
  const now = Math.floor(Date.now() / 1000)
  const encode = (value) => Buffer.from(JSON.stringify(value)).toString('base64url')
  const issuer = process.env.ASC_ISSUER_ID
  const claims = {
    ...(issuer ? { iss: issuer } : { sub: 'user' }),
    iat: now - 60,
    exp: now + 600,
    aud: 'appstoreconnect-v1',
  }
  const body = `${encode({ alg: 'ES256', kid: key.id, typ: 'JWT' })}.${encode(claims)}`
  const signature = sign('sha256', Buffer.from(body), {
    key: key.privateKey,
    dsaEncoding: 'ieee-p1363',
  })
  return `${body}.${signature.toString('base64url')}`
}

async function api(key, method, path) {
  const response = await fetch(path.startsWith('https:') ? path : `${API}${path}`, {
    method,
    headers: {
      authorization: `Bearer ${makeToken(key)}`,
    },
  })
  if (!response.ok) {
    const text = await response.text()
    const detail = (() => {
      try {
        return JSON.parse(text)
          .errors.map((error) => `${error.title}: ${error.detail}`)
          .join('; ')
      } catch {
        return text
      }
    })()
    throw new Error(`${method} ${path.replace(API, '')}: ${response.status} ${detail}`)
  }
  return response.status === 204 ? null : response.json()
}

async function listDevelopmentCertificates(key) {
  const items = []
  let next = `/v1/certificates?filter[certificateType]=${DEV_CERT_TYPES}&limit=200`
  while (next) {
    const page = await api(key, 'GET', next)
    items.push(...(page?.data ?? []))
    next = page?.links?.next ?? null
  }
  return items
}

async function runSnapshot(outPath) {
  if (!outPath) throw new Error('snapshot requires --out <path>')
  const key = loadApiKey()
  const certs = await listDevelopmentCertificates(key)
  const payload = {
    capturedAt: new Date().toISOString(),
    ids: certs.map((cert) => cert.id),
  }
  mkdirSync(dirname(outPath), { recursive: true })
  writeFileSync(outPath, `${JSON.stringify(payload, null, 2)}\n`, { mode: 0o600 })
  console.log(`Recorded ${payload.ids.length} existing development certificate(s) before archive.`)
}

async function runCleanup(snapshotPath, dryRun) {
  if (!snapshotPath) throw new Error('cleanup requires --snapshot <path>')
  if (!existsSync(snapshotPath)) {
    console.log('No pre-archive certificate snapshot found; skipping certificate cleanup.')
    return
  }
  const snapshot = JSON.parse(readFileSync(snapshotPath, 'utf8'))
  const beforeIds = Array.isArray(snapshot.ids) ? snapshot.ids : []
  const key = loadApiKey()
  const current = await listDevelopmentCertificates(key)
  const ephemeral = selectEphemeralApiCertificates(beforeIds, current)

  if (ephemeral.length === 0) {
    console.log('No ephemeral API-created development certificates were created during this run.')
    return
  }

  for (const cert of ephemeral) {
    const label = cert.attributes?.displayName || cert.attributes?.name || cert.id
    const serial = cert.attributes?.serialNumber ?? 'unknown'
    if (dryRun) {
      console.log(`Would revoke ephemeral certificate ${cert.id} (${label}, serial ${serial})`)
      continue
    }
    await api(key, 'DELETE', `/v1/certificates/${encodeURIComponent(cert.id)}`)
    console.log(`Revoked ephemeral certificate ${cert.id} (${label}, serial ${serial})`)
  }

  if (!dryRun) {
    console.log(
      '::warning::Xcode created and then revoked an ephemeral Apple Development certificate during archive. Configure or refresh APPLE_DEV_CERT_P12_BASE64 and APPLE_DEV_CERT_PASSWORD to reuse a persistent certificate.',
    )
  }
}

async function main() {
  const { positionals, values } = parseArgs({
    allowPositionals: true,
    options: {
      out: { type: 'string' },
      snapshot: { type: 'string' },
      'dry-run': { type: 'boolean', default: false },
    },
  })
  const command = positionals[0]
  if (command === 'snapshot') {
    await runSnapshot(values.out)
  } else if (command === 'cleanup') {
    await runCleanup(values.snapshot, values['dry-run'])
  } else {
    throw new Error(`Unknown command "${command ?? ''}". Use "snapshot" or "cleanup".`)
  }
}

if (import.meta.main) {
  main().catch((error) => {
    console.error(error instanceof Error ? error.message : String(error))
    process.exitCode = 1
  })
}
