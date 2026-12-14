import type { Cookies } from 'electron'
import type { WorkspaceRequest, WorkspaceResponse } from '@shared/ipc'
import { isClientId } from '@shared/remote/protocol'
import { isAccountPreferences, isAccountSidebar, TUTTI_ORIGIN } from '@shared/remote/workspace'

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
  if (method === 'GET' && path === '' && body === undefined && sessionId === undefined) return input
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

// A private Chromium cookie jar keeps the bearer credential out of the renderer and browser panes.
export async function workspaceRequest(
  input: unknown,
  cookies: Cookies,
  cloudEnabled: boolean,
  version?: string,
): Promise<WorkspaceResponse> {
  const { path, method, sessionId, body } = validateWorkspaceRequest(input, cloudEnabled)
  const [cookie] = await cookies.get({ url: TUTTI_ORIGIN, name: COOKIE })
  if (!cookie && path !== '/login') return { status: 401, text: '' }
  const result = await fetch(TUTTI_ORIGIN + '/api/workspace' + path, {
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
  if ((path === '/login' || path === '/password') && result.ok) {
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
