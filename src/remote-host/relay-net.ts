// How the remote host reaches relays. A region under the main relay's domain is an https or wss
// URL like any, checked by the system's trust store. A region at an IP address is reached only
// through the pin its signed list gives: the SHA-256 of its certificate's SubjectPublicKeyInfo,
// whatever the certificate's issuer, name or dates.

import { createHash, type X509Certificate } from 'node:crypto'
import https from 'node:https'
import net from 'node:net'
import type { Duplex } from 'node:stream'
import tls from 'node:tls'
import { WebSocket as WsWebSocket } from 'ws'
import { readBody } from '../main/read-body'
import {
  RelayReachError,
  checkOwnRelay,
  type OwnRelayCheck,
  type OwnRelayCheckOptions,
} from '@shared/remote/own-relay'
import { MAX_RELAY_MESSAGE, encodeRelayBytes } from '@shared/remote/relay'

/** The pin of a certificate: the base64url SHA-256 of its SubjectPublicKeyInfo in DER. */
export function certificatePin(certificate: X509Certificate): string {
  const spki = certificate.publicKey.export({ type: 'spki', format: 'der' })
  return encodeRelayBytes(createHash('sha256').update(spki).digest())
}

export class PinMismatch extends Error {
  constructor(where: string) {
    super(`${where} did not show the pinned certificate`)
    this.name = 'PinMismatch'
  }
}

/**
 * A TLS connection that is ended before anything is sent on it unless the server's certificate
 * has the pinned key: Node.js emits `secureConnect` in the same turn as it would refuse a
 * certificate it does not trust, before the data written meanwhile goes out.
 */
export function pinnedConnect(options: tls.ConnectionOptions, pin: string): tls.TLSSocket {
  const host = options.host ?? 'localhost'
  const socket = tls.connect({
    ...options,
    host,
    // The pin alone vouches for the server; there is no name to check at an IP address.
    rejectUnauthorized: false,
    servername: net.isIP(host) ? '' : (options.servername ?? host),
  })
  socket.once('secureConnect', () => {
    const certificate = socket.getPeerX509Certificate()
    if (certificate && certificatePin(certificate) === pin) return
    socket.destroy(new PinMismatch(`${host}:${options.port}`))
  })
  return socket
}

/** Keeps connections to one pinned region open between requests, for timing a warm one. */
class PinnedAgent extends https.Agent {
  constructor(private readonly pin: string) {
    super({ keepAlive: true, maxSockets: 2 })
  }

  override createConnection(options: https.RequestOptions): Duplex {
    return pinnedConnect(options as tls.ConnectionOptions, this.pin)
  }
}

const agents = new Map<string, PinnedAgent>()

function agentFor(url: URL, pin: string): PinnedAgent {
  const key = `${url.origin} ${pin}`
  let agent = agents.get(key)
  if (!agent) agents.set(key, (agent = new PinnedAgent(pin)))
  return agent
}

// A machine running the account server can reach its own relay on loopback.
// Only DNS resolution changes. TLS still verifies the public hostname.
export function useLoopback(target: string, origin = process.env.TUTTI_WORKSPACE_LOCAL_ORIGIN) {
  if (!origin?.startsWith('https://')) return false
  const url = URL.parse(target)
  if (!url || url.username || url.password || url.search || url.hash) return false
  if (url.origin.replace(/^wss:/, 'https:') !== origin) return false
  return url.protocol === 'wss:'
    ? url.pathname.startsWith('/workspace/relay/v1/hosts/')
    : url.protocol === 'https:' && url.pathname === '/api/workspace/roster'
}

const loopback = new https.Agent({
  keepAlive: true,
  maxFreeSockets: 2,
  rejectUnauthorized: true,
  lookup: (_, options, callback) => {
    if (options.all) callback(null, [{ address: '127.0.0.1', family: 4 }])
    else callback(null, '127.0.0.1', 4)
  },
})
let publicUntil = 0

function localFailure(): void {
  publicUntil = Date.now() + 60_000
}

export const workspaceFetch: typeof fetch = async (input, init) => {
  if (
    typeof input !== 'string' ||
    !useLoopback(input) ||
    Date.now() < publicUntil ||
    (init?.method && init.method !== 'GET') ||
    init?.body
  )
    return fetch(input, init)
  const timeout = AbortSignal.timeout(1200)
  const signal = init?.signal ? AbortSignal.any([init.signal, timeout]) : timeout
  try {
    return await new Promise<Response>((resolve, reject) => {
      const headers = Object.fromEntries(new Headers(init?.headers))
      const req = https.get(input, { agent: loopback, headers, signal }, (response) => {
        const chunks: Buffer[] = []
        let bytes = 0
        response.on('data', (chunk: Buffer) => {
          bytes += chunk.byteLength
          if (bytes > 1024 * 1024) req.destroy(new Error('Roster too large'))
          else chunks.push(chunk)
        })
        response.on('error', reject)
        response.on('end', () => {
          const status = response.statusCode ?? 502
          const tag = response.headers.etag
          const body =
            status === 304 || status === 204 || status === 205 ? null : Buffer.concat(chunks)
          resolve(new Response(body, { status, headers: tag ? { etag: tag } : undefined }))
        })
      })
      req.on('error', reject)
    })
  } catch (error) {
    if (init?.signal?.aborted) throw error
    localFailure()
    return fetch(input, init)
  }
}

/** Opens a WebSocket to a relay: a standard one, or one through the pin when there is one. */
export function openRelaySocket(url: string, pin?: string): WebSocket {
  if (!pin && (Date.now() < publicUntil || !useLoopback(url))) return new WebSocket(url)
  const socket = new WsWebSocket(url, {
    ...(pin
      ? {
          createConnection: ((options: tls.ConnectionOptions) =>
            pinnedConnect(options, pin)) as unknown as typeof net.createConnection,
        }
      : { agent: loopback }),
    perMessageDeflate: false,
    maxPayload: MAX_RELAY_MESSAGE,
    handshakeTimeout: 15_000,
  })
  // ws emits `error` as an EventEmitter does, which throws without a listener; the close event
  // that follows it is what the callers listen for.
  socket.on('error', () => {
    if (!pin) localFailure()
  })
  return socket as unknown as WebSocket
}

export interface RelayRequest {
  method?: 'GET' | 'POST'
  headers?: Record<string, string>
  body?: string
  pin?: string
  timeoutMs: number
}

export interface RelayResponse {
  status: number
  header(name: string): string | null
  text: string
}

/** One request to a relay, through its pin when it has one. */
export async function relayRequest(url: string, request: RelayRequest): Promise<RelayResponse> {
  const { method = 'GET', headers = {}, body, pin, timeoutMs } = request
  if (!pin) {
    const response = await fetch(url, {
      method,
      headers,
      ...(body === undefined ? {} : { body }),
      signal: AbortSignal.timeout(timeoutMs),
    })
    const bytes = await readBody(response, MAX_RELAY_MESSAGE)
    if (bytes === null) throw new Error('The answer is too long')
    return {
      status: response.status,
      header: (name) => response.headers.get(name),
      text: new TextDecoder().decode(bytes),
    }
  }
  const target = new URL(url)
  if (target.protocol !== 'https:') throw new Error('A pinned relay is reached over https alone')
  return new Promise((resolve, reject) => {
    const req = https.request(
      target,
      {
        method,
        headers:
          body === undefined ? headers : { ...headers, 'content-length': Buffer.byteLength(body) },
        agent: agentFor(target, pin),
        timeout: timeoutMs,
      },
      (res) => {
        const chunks: Buffer[] = []
        let size = 0
        res.on('data', (chunk: Buffer) => {
          size += chunk.length
          // A relay's answers are small; a long one is not a relay's.
          if (size > MAX_RELAY_MESSAGE) return req.destroy(new Error('The answer is too long'))
          chunks.push(chunk)
        })
        res.on('end', () =>
          resolve({
            status: res.statusCode ?? 0,
            header: (name) => {
              const value = res.headers[name.toLowerCase()]
              return Array.isArray(value) ? (value[0] ?? null) : (value ?? null)
            },
            text: Buffer.concat(chunks).toString('utf8'),
          }),
        )
        res.on('error', reject)
      },
    )
    req.on('timeout', () => req.destroy(new Error('The relay did not answer in time')))
    req.on('error', reject)
    req.end(body)
  })
}

/** Reads JSON from a relay, null for an answer that is none. */
export function jsonOf(text: string): unknown {
  try {
    return JSON.parse(text)
  } catch {
    return null
  }
}

/** The errors Node.js gives for a certificate it does not trust, by their codes. */
const CERTIFICATE_CODES = new Set([
  'CERT_HAS_EXPIRED',
  'CERT_NOT_YET_VALID',
  'DEPTH_ZERO_SELF_SIGNED_CERT',
  'SELF_SIGNED_CERT_IN_CHAIN',
  'UNABLE_TO_VERIFY_LEAF_SIGNATURE',
  'UNABLE_TO_GET_ISSUER_CERT_LOCALLY',
  'ERR_TLS_CERT_ALTNAME_INVALID',
])

function certificateFailure(error: unknown): boolean {
  for (let at = error as { code?: unknown; cause?: unknown } | undefined; at;) {
    if (at instanceof PinMismatch) return true
    if (typeof at.code === 'string' && CERTIFICATE_CODES.has(at.code)) return true
    at = at.cause as typeof at
  }
  return false
}

/** How long reading a relay's `GET /v1` may take. */
const RELAY_INFO_TIMEOUT_MS = 15_000

/**
 * A relay's `GET /v1`, through its pin when it has one; rejects with a RelayReachError that says
 * whether the relay could not be reached or showed a certificate that is not valid or pinned.
 */
export async function readRelayInfo(url: string, pin?: string): Promise<unknown> {
  let response: RelayResponse
  try {
    response = await relayRequest(url, {
      ...(pin ? { pin } : {}),
      timeoutMs: RELAY_INFO_TIMEOUT_MS,
    })
  } catch (error) {
    throw new RelayReachError(certificateFailure(error) ? 'certificate' : 'unreachable')
  }
  if (response.status !== 200) return null
  return jsonOf(response.text)
}

/** Checks the owner's relay from this computer, as `checkOwnRelay` does. */
export function checkRelayHere(
  options: Omit<OwnRelayCheckOptions, 'fetchInfo' | 'openSocket'>,
): Promise<OwnRelayCheck> {
  return checkOwnRelay({ ...options, fetchInfo: readRelayInfo, openSocket: openRelaySocket })
}

// Encrypted sync items may include a base64 theme package. Keep headroom for the envelope.
const MAX_SYNC_RESPONSE_BYTES = 64 * 1024 * 1024
const SYNC_RESPONSE_TIMEOUT_MS = 30_000

async function syncResponse(
  res: import('node:http').IncomingMessage,
  method: string,
): Promise<Response> {
  const status = res.statusCode ?? 502
  const empty = method === 'HEAD' || status === 204 || status === 205 || status === 304
  if (!empty && Number(res.headers['content-length']) > MAX_SYNC_RESPONSE_BYTES) {
    res.destroy()
    throw new Error('The sync response is too long')
  }
  const chunks: Buffer[] = []
  let bytes = 0
  for await (const chunk of res) {
    bytes += chunk.length
    if (bytes > MAX_SYNC_RESPONSE_BYTES) throw new Error('The sync response is too long')
    chunks.push(chunk)
  }
  const headers = new Headers()
  for (const [name, value] of Object.entries(res.headers)) {
    if (typeof value === 'string') headers.append(name, value)
    else if (Array.isArray(value)) for (const item of value) headers.append(name, item)
  }
  return new Response(empty ? null : Buffer.concat(chunks, bytes), { status, headers })
}

/**
 * Creates a `fetch`-compatible client for a self-hosted relay that validates `pin` on every HTTPS
 * connection (supporting binary `Uint8Array` bodies for `/v1/sync/*` as well as JSON).
 */
export function createPinnedRelayFetch(pin: string | null): typeof fetch {
  if (!pin) return fetch
  return (async (input: string | URL | Request, init?: RequestInit): Promise<Response> => {
    const rawUrl =
      typeof input === 'string' ? input : input instanceof URL ? input.toString() : input.url
    const parsed = new URL(rawUrl)
    if (parsed.protocol !== 'https:') return fetch(input, init)
    const method = (init?.method ?? 'GET').toUpperCase()
    const headers: Record<string, string> = {}
    if (init?.headers) {
      const h = new Headers(init.headers)
      h.forEach((value, key) => {
        headers[key] = value
      })
    }
    let bodyBuf: Buffer | undefined
    if (init?.body instanceof Uint8Array) {
      bodyBuf = Buffer.from(init.body.buffer, init.body.byteOffset, init.body.byteLength)
    } else if (init?.body instanceof ArrayBuffer) {
      bodyBuf = Buffer.from(init.body)
    } else if (typeof init?.body === 'string') {
      bodyBuf = Buffer.from(init.body, 'utf8')
    }
    if (bodyBuf && !headers['content-length']) {
      headers['content-length'] = String(bodyBuf.byteLength)
    }
    const requested = init?.signal ?? (input instanceof Request ? input.signal : undefined)
    requested?.throwIfAborted()
    const deadline = AbortSignal.timeout(SYNC_RESPONSE_TIMEOUT_MS)
    const signal = requested ? AbortSignal.any([requested, deadline]) : deadline
    return new Promise<Response>((resolve, reject) => {
      const req = https.request(
        parsed,
        { method, headers, signal, agent: agentFor(parsed, pin) },
        (res) => resolve(syncResponse(res, method)),
      )
      req.on('error', reject)
      req.end(bodyBuf)
    })
  }) as typeof fetch
}
