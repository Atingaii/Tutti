import {
  workspaceLegs,
  workspaceRoutes,
  workspaceGrants,
  type WorkspaceRoute,
  type WorkspaceGrant,
  isAccountPreferences,
  type AccountPreferences,
  type AccountSidebar,
  isAccountSidebar,
} from '@shared/remote/workspace'
import { isAccountId, isClientId } from '@shared/remote/protocol'
import { decodeRelayBytes, encodeRelayBytes, RELAY_HOST_ID } from '@shared/remote/relay'

import { preferenceGeneration } from '@renderer/stores/account-preferences'
const API = '/api/workspace'
const REQUEST_TIMEOUT_MS = 12_000
const BASE64URL_KEY = /^[A-Za-z0-9_-]{43}$/
const ENROLLMENT_TOKEN = /^[A-Za-z0-9_-]{32,128}$/
const RELAY_TOKEN = /^kr1\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+$/

export type SocialProvider = 'github' | 'google'
export function isSocial(value: unknown): value is SocialProvider {
  return value === 'google' || value === 'github'
}
export function avatarSource(value: unknown) {
  return typeof value === 'string' &&
    value.length <= 7200 &&
    /^data:image\/jpeg;base64,[A-Za-z0-9+/]+={0,2}$/.test(value)
    ? value
    : undefined
}
interface WorkspaceIdentity {
  account: { id: string; email: string; username?: string; name?: string; avatarUrl?: string }
  sessionId: string
}

function waitReason(value: unknown) {
  switch (value) {
    case 'connection':
    case 'terminal':
    case 'background':
    case 'approval':
    case 'tool':
    case 'queue':
    case 'session':
    case 'saving':
      return value
    default:
      return undefined
  }
}

export interface ComputerUpdate {
  waiting?: ReturnType<typeof waitReason>
  revision: number | null
  target: number
  migration: boolean
  state: 'available' | 'pending' | 'current' | 'deferred' | 'failed'
}

function parseUpdate(value: unknown): ComputerUpdate | undefined {
  if (!value || typeof value !== 'object') return
  const { revision, target, migration, state } = record(value)
  if (
    (revision !== null && (typeof revision !== 'number' || !Number.isSafeInteger(revision))) ||
    typeof target !== 'number' ||
    !Number.isSafeInteger(target) ||
    typeof migration !== 'boolean' ||
    (state !== 'available' &&
      state !== 'pending' &&
      state !== 'current' &&
      state !== 'deferred' &&
      state !== 'failed')
  )
    return
  return { revision, target, migration, state, waiting: waitReason(record(value).waiting) }
}

export interface WorkspaceMachine {
  update?: ComputerUpdate
  id: string
  relayId: string
  name: string
  hostKey: string
  deviceKey: string
}

export interface WorkspaceSnapshot extends WorkspaceIdentity {
  relays?: WorkspaceRoute[]
  mainLegs?: Record<string, number>
  providers?: SocialProvider[]
  identities?: { provider: SocialProvider; email: string | null; pictureKey?: string }[]
  avatarOrigin?: SocialProvider | 'custom' | 'none'
  hasCustomAvatar?: boolean
  needsPassword?: boolean
  admin?: boolean
  announcement?: string
  maintenance?: boolean
  sidebarLayout?: AccountSidebar
  preferenceGeneration?: number
  preferences?: AccountPreferences
  needsEmailVerification?: boolean
  machines: WorkspaceMachine[]
}

interface DirectoryTags {
  directoryTag: string
  snapshotTag: string
}

const directoryTags = new WeakMap<WorkspaceSnapshot, DirectoryTags>()
const isTag = (value: unknown): value is string =>
  typeof value === 'string' && /^"[\w-]{43}"$/.test(value)

// A caller must not be able to change a machine key or a preference under a live validator.
function freezeSnapshot(value: unknown): void {
  if (!value || typeof value !== 'object' || Object.isFrozen(value)) return
  Object.freeze(value)
  for (const child of Object.values(value)) freezeSnapshot(child)
}

function remember(snapshot: WorkspaceSnapshot, tags: DirectoryTags) {
  freezeSnapshot(snapshot)
  directoryTags.set(snapshot, tags)
  return snapshot
}

export function computerLabels(machines: readonly WorkspaceMachine[]): Map<string, string> {
  const counts = new Map<string, number>()
  for (const { name } of machines) counts.set(name, (counts.get(name) ?? 0) + 1)
  return new Map(
    machines.map(({ id, name }) => [
      id,
      counts.get(name) === 1 ? name : `${name} · ${id.slice(0, 8)}`,
    ]),
  )
}

interface ExpiringToken {
  token: string
  expiresAt: number
}

export type Credentials =
  | { identifier: string; password: string }
  | {
      email: string
      invite?: string
      username?: string
      password: string
      challengeId: string
      code: string
    }
export type AuthAction = 'login' | 'register'

export function validUsername(value: string): boolean {
  return /^[a-zA-Z0-9\u4e00-\u9fff][a-zA-Z0-9\u4e00-\u9fff_-]{1,23}$/u.test(value)
}

export class WorkspaceError extends Error {
  constructor(
    readonly status: number,
    readonly code?: string,
  ) {
    super(`The workspace request returned HTTP ${status}`)
  }
}

// A reset or a gateway failure on the first read otherwise strands the startup
// page. Both attempts share one timeout. Regular polls already have a retry cadence.
export async function workspaceGet(
  url: string,
  options: {
    credentials: 'same-origin' | 'omit'
    headers: Record<string, string>
    timeoutMs: number
    initial: boolean
  },
): Promise<Response> {
  const { credentials, headers, timeoutMs, initial } = options
  const signal = AbortSignal.timeout(timeoutMs)
  const read = () =>
    fetch(url, {
      method: 'GET',
      credentials,
      headers,
      signal,
      redirect: 'error',
      cache: 'no-store',
    })
  if (!initial) return read()
  try {
    const response = await read()
    if (
      ![502, 503, 504, 520, 521, 522, 524].includes(response.status) ||
      response.headers.has('retry-after') ||
      !navigator.onLine
    )
      return response
    void response.body?.cancel().catch(() => {})
  } catch (error) {
    if (!(error instanceof TypeError) || signal.aborted || !navigator.onLine) throw error
  }
  await new Promise((resolve) => setTimeout(resolve, 150 + Math.random() * 150))
  signal.throwIfAborted()
  return read()
}

async function request(
  path: string,
  options:
    | { method: 'GET'; initial: boolean; tags?: DirectoryTags }
    | { method: 'POST' | 'PUT' | 'DELETE'; body?: object; sessionId?: string },
): Promise<Response> {
  const { method } = options
  if (window.tutti?.workspaceRequest) {
    const { status, text } = await window.tutti.workspaceRequest(
      method === 'GET' ? { path, method } : { path, ...options },
    )
    return new Response(text || null, { status })
  }
  if (method === 'GET') {
    return workspaceGet(API + path, {
      initial: options.initial,
      timeoutMs: REQUEST_TIMEOUT_MS,
      credentials: 'same-origin',
      headers: {
        Accept: 'application/json',
        'X-Tutti-Client': 'web',
        'X-Tutti-Version': __KETTU_VERSION__,
        'X-Tutti-Directory': options.tags?.directoryTag ?? '1',
        ...(options.tags && { 'If-None-Match': options.tags.snapshotTag }),
      },
    })
  }
  const { sessionId, body } = options
  return fetch(API + path, {
    method,
    credentials: 'same-origin',
    redirect: 'error',
    cache: 'no-store',
    signal: AbortSignal.timeout(REQUEST_TIMEOUT_MS),
    headers: {
      Accept: 'application/json',
      'Content-Type': 'application/json',
      ...(sessionId ? { 'X-Tutti-Session': sessionId } : {}),
    },
    body: JSON.stringify(body ?? {}),
  })
}

export async function workspaceWrite(
  path: string,
  method: 'POST' | 'PUT' | 'DELETE',
  body?: object,
  sessionId?: string,
): Promise<Response> {
  const response = await request(path, { method, body, sessionId })
  if (!response.ok) {
    const problem: unknown = await response.json().catch(() => null)
    const code =
      problem && typeof problem === 'object' && 'error' in problem ? problem.error : undefined
    throw new WorkspaceError(response.status, typeof code === 'string' ? code : undefined)
  }
  return response
}

function record(value: unknown): Record<string, unknown> {
  if (value === null || typeof value !== 'object' || Array.isArray(value)) {
    throw new Error('Invalid workspace response')
  }
  return value as Record<string, unknown>
}

function parseIdentity(value: Record<string, unknown>): WorkspaceIdentity {
  const { sessionId } = value
  const { id, email, username, name, avatarUrl } = record(value.account)
  if (!isAccountId(id) || !isClientId(sessionId) || typeof email !== 'string' || !email) {
    throw new Error('Invalid workspace identity')
  }
  if (username !== undefined && (typeof username !== 'string' || !validUsername(username))) {
    throw new Error('Invalid workspace username')
  }
  return {
    account: {
      id,
      email,
      username,
      name: typeof name === 'string' ? name : undefined,
      avatarUrl: avatarSource(avatarUrl),
    },
    sessionId,
  }
}

function isKey(value: unknown): value is string {
  if (typeof value !== 'string' || !BASE64URL_KEY.test(value)) return false
  const decoded = decodeRelayBytes(value)
  return decoded?.length === 32 && encodeRelayBytes(decoded) === value
}

function parseMachine(value: unknown): WorkspaceMachine {
  const { id, relayId, name, hostKey, deviceKey } = record(value)
  if (
    !isClientId(id) ||
    typeof relayId !== 'string' ||
    !RELAY_HOST_ID.test(relayId) ||
    typeof name !== 'string' ||
    !name ||
    !isKey(hostKey) ||
    !isKey(deviceKey)
  ) {
    throw new Error('Invalid workspace computer')
  }
  return { id, relayId, name, hostKey, deviceKey }
}

function completeLegs(value: unknown, legs: Record<string, number>): boolean {
  return (
    value !== null &&
    typeof value === 'object' &&
    !Array.isArray(value) &&
    Object.keys(value).length === Object.keys(legs).length
  )
}

function routeChange(value: Record<string, unknown>, tags: DirectoryTags) {
  const { directoryTag, snapshotTag, relays: rows } = value
  if (
    directoryTag !== tags.directoryTag ||
    !isTag(snapshotTag) ||
    snapshotTag === tags.snapshotTag ||
    Object.keys(value).length !== 4 ||
    !Array.isArray(rows)
  )
    return
  const relays = workspaceRoutes(rows)
  const mainLegs = workspaceLegs(value.mainLegs)
  // The shared parsers can drop invalid entries. Never retain a validator for a partial update.
  if (
    !completeLegs(value.mainLegs, mainLegs) ||
    relays.length !== rows.length ||
    relays.some((relay, i) => !completeLegs(rows[i].hosts, relay.hosts))
  )
    return
  return { relays, mainLegs, tags: { directoryTag, snapshotTag } }
}

export async function readWorkspace({
  initial = false,
  previous,
}: { initial?: boolean; previous?: WorkspaceSnapshot } = {}): Promise<WorkspaceSnapshot | null> {
  const epoch = preferenceGeneration()
  const tags = previous && directoryTags.get(previous)
  const response = await request('', { method: 'GET', initial, tags })
  if (response.status === 401) return null
  const directoryTag = response.headers.get('X-Tutti-Directory')
  const snapshotTag = response.headers.get('ETag')
  if (response.status === 304) {
    if (
      previous &&
      tags &&
      snapshotTag === tags.snapshotTag &&
      directoryTag === tags.directoryTag
    ) {
      return previous.preferenceGeneration === epoch
        ? previous
        : remember({ ...previous, preferenceGeneration: epoch }, tags)
    }
  } else {
    if (response.status !== 200) throw new WorkspaceError(response.status)
    const weak = isTag(directoryTag) && snapshotTag?.startsWith('W/') && isTag(snapshotTag.slice(2))
    const bytes = weak ? await response.arrayBuffer() : null
    const value = record(
      bytes ? JSON.parse(new TextDecoder().decode(bytes)) : await response.json(),
    )
    if ('machines' in value && !('directoryTag' in value || 'snapshotTag' in value)) {
      const snapshot = parseSnapshot(value, epoch)
      // An edge can mark a compressed response weak. Only the exact decoded
      // representation can restore the origin validator for the next read.
      if (bytes && isTag(directoryTag) && globalThis.crypto?.subtle) {
        const hash = await crypto.subtle.digest('SHA-256', bytes).catch(() => null)
        if (hash) {
          const verified = '"' + encodeRelayBytes(new Uint8Array(hash)) + '"'
          if (snapshotTag === 'W/' + verified)
            return remember(snapshot, { directoryTag, snapshotTag: verified })
        }
      }
      return isTag(directoryTag) && isTag(snapshotTag)
        ? remember(snapshot, { directoryTag, snapshotTag })
        : snapshot
    }
    if (previous && tags && snapshotTag === null && directoryTag === null) {
      const change = routeChange(value, tags)
      if (change) {
        const { relays, mainLegs } = change
        return remember({ ...previous, relays, mainLegs, preferenceGeneration: epoch }, change.tags)
      }
    }
  }
  // A missing or mismatched validator cannot authorize reuse. Ask once for a full snapshot.
  if (previous) return readWorkspace()
  throw new Error('Invalid workspace directory')
}

function parseSnapshot(value: Record<string, unknown>, epoch: number): WorkspaceSnapshot {
  if (!Array.isArray(value.machines)) throw new Error('Invalid workspace computer list')
  return {
    ...parseIdentity(value),
    relays: workspaceRoutes(value.relays),
    mainLegs: workspaceLegs(value.mainLegs),
    providers: Array.isArray(value.providers) ? value.providers.filter(isSocial) : [],
    identities: Array.isArray(value.identities)
      ? value.identities.flatMap((item) =>
          item && isSocial(item.provider)
            ? [
                {
                  provider: item.provider,
                  pictureKey:
                    typeof item.pictureKey === 'string' && /^[\w-]{43}$/.test(item.pictureKey)
                      ? item.pictureKey
                      : undefined,
                  email: typeof item.email === 'string' ? item.email : null,
                },
              ]
            : [],
        )
      : [],
    avatarOrigin:
      isSocial(value.avatarOrigin) ||
      value.avatarOrigin === 'custom' ||
      value.avatarOrigin === 'none'
        ? value.avatarOrigin
        : undefined,
    hasCustomAvatar: value.hasCustomAvatar === true,
    needsPassword: value.needsPassword === true,
    admin: value.admin === true,
    announcement: typeof value.announcement === 'string' ? value.announcement : undefined,
    maintenance: value.maintenance === true,
    preferenceGeneration: epoch,
    sidebarLayout: isAccountSidebar(value.sidebarLayout) ? value.sidebarLayout : undefined,
    preferences: isAccountPreferences(value.preferences) ? value.preferences : undefined,
    machines: value.machines.map((row) => {
      const machine = parseMachine(row)
      if (value.updates) machine.update = parseUpdate(record(value.updates)[machine.id])
      return machine
    }),
    needsEmailVerification: value.needsEmailVerification === true,
  }
}

export async function requestEmailCode(
  proof:
    | { purpose: 'register' | 'reset'; email: string; turnstile: string | null; invite?: string }
    | { purpose: 'verify'; sessionId: string },
  language: string,
): Promise<string> {
  let mobileTicket: string | undefined
  if (proof.purpose !== 'verify' && proof.turnstile === null) {
    const result = await workspaceWrite('/mobile-ticket', 'POST', {
      email: proof.email,
      purpose: proof.purpose === 'register' ? 'signup' : 'reset',
    })
    const { ticket } = record(await result.json())
    if (typeof ticket !== 'string' || !BASE64URL_KEY.test(ticket)) throw new Error('Invalid ticket')
    mobileTicket = ticket
  }
  const response =
    proof.purpose === 'verify'
      ? await workspaceWrite('/verify-email-code', 'POST', { language }, proof.sessionId)
      : await workspaceWrite(
          proof.purpose === 'reset' ? '/reset-code' : '/registration-code',
          'POST',
          {
            email: proof.email,
            invite: proof.invite,
            turnstile: proof.turnstile ?? undefined,
            mobileTicket,
            language,
          },
        )
  const { challengeId } = record(await response.json())
  if (typeof challengeId !== 'string' || !BASE64URL_KEY.test(challengeId))
    throw new Error('Invalid challenge')
  return challengeId
}

export async function authenticate(action: AuthAction, credentials: Credentials): Promise<void> {
  const response = await workspaceWrite(`/${action}`, 'POST', credentials)
  parseIdentity(record(await response.json()))
}

function parseToken(value: unknown, format: RegExp): ExpiringToken {
  const { token, expiresAt } = record(value)
  if (
    typeof token !== 'string' ||
    token.length > 4096 ||
    !format.test(token) ||
    typeof expiresAt !== 'number' ||
    !Number.isSafeInteger(expiresAt) ||
    expiresAt <= Date.now()
  ) {
    throw new Error('Invalid workspace token')
  }
  return { token, expiresAt }
}

export async function issueRelayToken(
  sessionId: string,
): Promise<ExpiringToken & { relays: WorkspaceGrant[]; mainLegs: Record<string, number> }> {
  const response = await workspaceWrite('/relay-token', 'POST', {}, sessionId)
  const data = record(await response.json())
  return {
    ...parseToken(data, RELAY_TOKEN),
    relays: workspaceGrants(data.relays),
    mainLegs: workspaceLegs(data.mainLegs),
  }
}

export async function issueEnrollment(
  origin: string,
  sessionId: string,
): Promise<{ command: string; expiresAt: number }> {
  const url = URL.parse(origin)
  if (
    url?.origin !== origin ||
    (url.protocol !== 'https:' && !(url.protocol === 'http:' && url.hostname === '127.0.0.1')) ||
    !/^[a-z0-9.:[\]-]+$/i.test(url.host)
  ) {
    throw new Error('The workspace requires an HTTPS origin to add a computer')
  }
  const response = await workspaceWrite('/enrollments', 'POST', {}, sessionId)
  const { token, expiresAt } = parseToken(await response.json(), ENROLLMENT_TOKEN)
  return {
    command: `tutti_install="$(curl -fsSL '${origin}/workspace/install.sh')" && printf '%s\\n' '${token}' | sh -c "$tutti_install"`,
    expiresAt,
  }
}
