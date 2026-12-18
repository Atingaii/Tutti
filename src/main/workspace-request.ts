import { createServer } from 'node:http'
import { once } from 'node:events'
import { createHash, randomBytes } from 'node:crypto'
import type { Cookies } from 'electron'
import type { WorkspaceRequest, WorkspaceResponse } from '@shared/ipc'
import { isClientId } from '@shared/remote/protocol'
import {
  isAccountPreferences,
  isAccountSidebar,
  TUTTI_ORIGIN,
  workspaceGrants,
  workspaceRoutes,
  WORKSPACE_RELAY_PATH,
  ipRelayOrigin,
} from '@shared/remote/workspace'

const COOKIE = '__Host-tutti-workspace'
const KEY = /^[A-Za-z0-9_-]{43}$/
const fields = new Map<string, string[]>([
  ['POST /login', ['identifier', 'password']],
  ['POST /logout', []],
  ['POST /relay-token', []],
  ['POST /enrollments', []],
  ['POST /username', ['currentPassword', 'username']],
  ['POST /password', ['currentPassword', 'password']],
  ['POST /verify-email-code', ['language']],
  ['POST /verify-email', ['challengeId', 'code']],
  ['PUT /device-key', ['key']],
])

export function validateWorkspaceRequest(value: unknown, cloudEnabled = true): WorkspaceRequest {
  if (!value || typeof value !== 'object' || Array.isArray(value))
    throw new Error('Invalid workspace request')
  const input = value as WorkspaceRequest
  const { path, method, body, sessionId } = input
  if (!cloudEnabled && !(method === 'POST' && path === '/logout'))
    throw new Error('Tutti cloud is disabled')
  if (
    path === '/oauth/connect' &&
    method === 'POST' &&
    sessionId === undefined &&
    body &&
    typeof body === 'object' &&
    !Array.isArray(body) &&
    Object.keys(body).length === 1 &&
    'provider' in body &&
    (body.provider === 'google' || body.provider === 'github')
  )
    return input
  if (
    path === '/profile' &&
    method === 'POST' &&
    isClientId(sessionId) &&
    body &&
    typeof body === 'object' &&
    !Array.isArray(body) &&
    Object.keys(body).length === 2 &&
    'name' in body &&
    'avatarUrl' in body &&
    typeof body.name === 'string' &&
    body.name.length <= 48 &&
    (body.avatarUrl === null ||
      (typeof body.avatarUrl === 'string' &&
        body.avatarUrl.length <= 7200 &&
        body.avatarUrl.startsWith('data:image/jpeg;base64,')))
  )
    return input

  if (
    method === 'GET' &&
    (path === '' || path === '/route-latency') &&
    body === undefined &&
    sessionId === undefined
  )
    return input
  if (
    typeof path !== 'string' ||
    typeof method !== 'string' ||
    (path === '/login' ? sessionId !== undefined : !isClientId(sessionId)) ||
    !body ||
    typeof body !== 'object' ||
    Array.isArray(body)
  ) {
    throw new Error('Invalid workspace request')
  }
  if (method === 'PUT' && path === '/sidebar' && isAccountSidebar(body)) return input
  if (method === 'PUT' && path === '/preferences' && isAccountPreferences(body)) return input
  if (method === 'POST' && path === '/memory-index') {
    const keys = Object.keys(body)
    if (
      !keys.length ||
      (keys.length === 2 &&
        keys.includes('removed') &&
        keys.includes('restored') &&
        Object.values(body).every((v) => typeof v === 'string' && (!v || /^[a-f0-9]{64}$/.test(v))))
    )
      return input
  }
  let keys = fields.get(method + ' ' + path)
  if (method === 'DELETE' && /^\/machines\/[A-Za-z0-9_-]{1,64}$/.test(path)) keys = []
  if (method === 'POST' && path === '/update-computer' && 'id' in body && isClientId(body.id)) {
    keys =
      'legacy' in body && body.legacy === 'terminal'
        ? ['id', 'legacy']
        : 'failed' in body && isClientId(body.failed)
          ? ['id', 'failed']
          : ['id']
  }
  if (
    !keys ||
    Object.keys(body).length !== keys.length ||
    !Object.entries(body).every(
      ([k, v]) => keys.includes(k) && typeof v === 'string' && v.length <= 4096,
    ) ||
    (path === '/device-key' && (!('key' in body) || !KEY.test(String(body.key))))
  ) {
    throw new Error('Invalid workspace operation')
  }
  return input
}

let signingIn = false
async function authorize(provider: string) {
  const origin = TUTTI_ORIGIN
  const verifier = randomBytes(32).toString('base64url')
  const challenge = createHash('sha256').update(verifier).digest('base64url')
  const post = (path: string, body: object) =>
    fetch(origin + '/api/workspace/oauth/' + path, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json', Origin: origin },
      body: JSON.stringify(body),
      redirect: 'error',
      signal: AbortSignal.timeout(18000),
    })
  const listener = createServer({ maxHeaderSize: 4096, requestTimeout: 6000 })
  listener.maxConnections = 6
  let timer: ReturnType<typeof setTimeout> | undefined
  try {
    listener.listen(0, '127.0.0.1')
    await once(listener, 'listening')
    const address = listener.address()
    if (!address || typeof address === 'string') throw Error('No loopback address')
    const port = address.port
    const start = await post('start', {
      client: 'desktop',
      action: 'login',
      provider,
      port,
      challenge,
    })
    if (!start.ok) return start
    const { state, url } = (await start.json()) as { state: string; url: string }
    const target = new URL(url)
    const endpoint =
      provider === 'github'
        ? 'https://github.com/login/oauth/authorize'
        : 'https://accounts.google.com/o/oauth2/v2/auth'
    if (
      !KEY.test(state) ||
      target.origin + target.pathname !== endpoint ||
      target.username ||
      target.password ||
      target.searchParams.get('state') !== state ||
      target.searchParams.get('code_challenge') !== challenge
    )
      throw Error('Invalid sign-in origin')
    const callback = new Promise<{ ticket: string; code: string } | null>((resolve) => {
      timer = setTimeout(() => resolve(null), 180000)
      listener.on('request', (req, res) => {
        const parsed = URL.parse(req.url ?? '', 'http://127.0.0.1:' + port)
        if (
          req.method !== 'GET' ||
          req.headers.host !== '127.0.0.1:' + port ||
          parsed?.pathname !== '/callback' ||
          parsed.searchParams.get('state') !== state
        ) {
          res.writeHead(404).end()
          return
        }
        const ticket = provider === 'github' ? parsed.searchParams.get('ticket') : state
        const code = parsed.searchParams.get('code') ?? ''
        res.writeHead(200, {
          'Cache-Control': 'no-store',
          'Referrer-Policy': 'no-referrer',
          'Content-Type': 'text/plain; charset=utf-8',
          'Content-Security-Policy': "default-src 'none'",
        })
        res.end(
          'Return to Tutti to finish signing in. You can close this tab.\n请返回 Tutti 完成登录，可关闭此页面。',
          () =>
            resolve(
              !parsed.searchParams.has('error') && ticket && (provider === 'github' || code)
                ? { ticket, code }
                : null,
            ),
        )
      })
    })
    const { shell } = await import('electron')
    await shell.openExternal(target.href)
    const result = await callback
    return result
      ? await post('finish', { ...result, verifier })
      : new Response('{"error":"oauth_cancelled"}', { status: 400 })
  } finally {
    clearTimeout(timer)
    listener.close()
    listener.closeAllConnections()
  }
}
// A private Chromium cookie jar keeps the bearer credential out of the renderer and browser panes.
export async function workspaceRequest(
  input: unknown,
  cookies: Cookies,
  cloudEnabled: boolean,
  version?: string,
  updateRelays?: (ips: string[]) => Promise<void>,
): Promise<WorkspaceResponse> {
  const { path, method, sessionId, body } = validateWorkspaceRequest(input, cloudEnabled)
  const [cookie] = await cookies.get({ url: TUTTI_ORIGIN, name: COOKIE })
  if (!cookie && path !== '/login' && path !== '/oauth/connect') return { status: 401, text: '' }
  if (path === '/oauth/connect' && signingIn)
    return { status: 409, text: '{"error":"oauth_pending"}' }
  if (path === '/oauth/connect') signingIn = true
  const result =
    path === '/oauth/connect'
      ? await authorize((body as { provider: string }).provider).finally(() => {
          signingIn = false
        })
      : await fetch(TUTTI_ORIGIN + '/api/workspace' + (path === '/route-latency' ? '' : path), {
          method,
          redirect: 'error',
          signal: AbortSignal.timeout(12000),
          headers: {
            Accept: 'application/json',
            ...(version && {
              'X-Tutti-Client':
                process.platform === 'darwin'
                  ? 'mac'
                  : process.platform === 'win32'
                    ? 'windows'
                    : 'linux',
              'X-Tutti-Version': version,
            }),
            Origin: TUTTI_ORIGIN,
            ...(cookie ? { Cookie: COOKIE + '=' + cookie.value } : {}),
            ...(sessionId ? { 'X-Tutti-Session': sessionId } : {}),
            ...(body ? { 'Content-Type': 'application/json' } : {}),
          },
          body: body ? JSON.stringify(body) : undefined,
        })
  const text = await result.text()
  if (path === '/route-latency' && result.ok) {
    // Derive every destination from the authenticated directory. Never forward its cookie.
    const routes = workspaceRoutes(JSON.parse(text)?.relays)
    const times: Record<string, number> = {}
    await Promise.all(
      [TUTTI_ORIGIN, ...routes.map((r) => r.url)].map(async (url) => {
        const start = performance.now()
        try {
          const response = await fetch(
            url + (url === TUTTI_ORIGIN ? WORKSPACE_RELAY_PATH : '') + '/v1/ping',
            {
              redirect: 'error',
              credentials: 'omit',
              signal: AbortSignal.timeout(2500),
            },
          )
          if (response.status === 204) times[url] = Math.round(performance.now() - start)
          else await response.body?.cancel()
        } catch {
          /* An absent sample never invalidates a live connection. */
        }
      }),
    )
    return { status: 200, text: JSON.stringify(times) }
  }
  if (updateRelays && path === '/relay-token' && result.ok) {
    const relays = workspaceGrants(JSON.parse(text)?.relays)
    await updateRelays(relays.filter((r) => ipRelayOrigin(r.url)).map((r) => r.url.slice(8))).catch(
      () => {},
    )
  } else if (updateRelays && (path === '/logout' || result.status === 401)) {
    await updateRelays([]).catch(() => {})
  }
  if ((path === '/login' || path === '/oauth/connect' || path === '/password') && result.ok) {
    const header = result.headers.getSetCookie().find((s) => s.startsWith(COOKIE + '='))
    const value = header?.slice(COOKIE.length + 1).split(';')[0]
    const ttl = Number(header?.match(/;\s*Max-Age=(\d+)/i)?.[1])
    if (!value || !KEY.test(value) || !(ttl > 0)) throw new Error('Invalid workspace session')
    await cookies.set({
      name: COOKIE,
      url: TUTTI_ORIGIN,
      value,
      path: '/',
      httpOnly: true,
      secure: true,
      sameSite: 'strict',
      expirationDate: Date.now() / 1000 + ttl,
    })
    await cookies.flushStore()
  } else if (path === '/logout' && (result.ok || result.status === 401)) {
    await cookies.remove(TUTTI_ORIGIN, COOKIE)
    await cookies.flushStore()
  }
  return { status: result.status, text }
}
