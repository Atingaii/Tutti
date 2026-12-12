import { randomUUID } from 'node:crypto'
import { link, readFile, rm } from 'node:fs/promises'
import os from 'node:os'
import path from 'node:path'
import { normalizeDeviceName } from '@shared/remote/device'
import { importKeyPair } from '@shared/remote/noise'
import { isAccountId, isClientId } from '@shared/remote/protocol'
import { encodeRelayBytes, importRelayKey, RELAY_HOST_ID, relayHostId } from '@shared/remote/relay'
import { loadPlatformPrimitives } from '@shared/remote/primitives'
import type { WorkspaceBinding } from '@shared/remote/workspace'
import { sealToken, writeAccount } from '../main/account/store'
import { writeFileAtomic } from '../main/json-file'
import {
  loadDeviceHostKey,
  loadHostKey,
  loadRelayHostKey,
  NO_SYSTEM_ENCRYPTION,
  prepareDataFolder,
} from './key'

function bindingFile(data: string): string {
  return path.join(data, 'remote', 'workspace.json')
}

export function workspaceAccountFile(data: string): string {
  return path.join(data, 'remote', 'workspace-account.json')
}

function workspaceOrigin(value: unknown): string | null {
  if (typeof value !== 'string') return null
  const url = URL.parse(value)
  if (url?.origin !== value) return null
  if (url.protocol === 'https:') return value
  return url.protocol === 'http:' && url.hostname === '127.0.0.1' ? value : null
}

export async function readWorkspaceBinding(data: string): Promise<WorkspaceBinding | null> {
  let saved: string
  try {
    saved = await readFile(bindingFile(data), 'utf8')
  } catch (error) {
    if ((error as NodeJS.ErrnoException).code === 'ENOENT') return null
    throw error
  }
  const { origin, accountId, familyId, relayId } = JSON.parse(saved) as WorkspaceBinding
  if (
    !workspaceOrigin(origin) ||
    !isAccountId(accountId) ||
    !isClientId(familyId) ||
    typeof relayId !== 'string' ||
    !RELAY_HOST_ID.test(relayId)
  ) {
    throw new Error('The workspace binding is invalid')
  }
  return { origin, accountId, familyId, relayId }
}

// A migration gets one trial boot. A crash before the installer confirms the new
// relay leaves the durable binding untouched and the next boot uses the original.
export async function startupWorkspaceBinding(data: string): Promise<WorkspaceBinding | null> {
  const binding = await readWorkspaceBinding(data)
  if (!binding) return null
  const trial = bindingFile(data) + '.trial'
  let text: string
  try {
    text = await readFile(trial, 'utf8')
    await rm(trial)
  } catch (error) {
    if ((error as NodeJS.ErrnoException).code === 'ENOENT') return binding
    throw error
  }
  const { from, to, expires, familyId } = JSON.parse(text)
  if (
    from !== binding.origin ||
    familyId !== binding.familyId ||
    !(expires > Date.now()) ||
    !workspaceOrigin(to)?.startsWith('https://')
  )
    return binding
  return { ...binding, origin: to }
}

async function enrollmentToken(input: NodeJS.ReadableStream): Promise<string> {
  let text = ''
  for await (const chunk of input) {
    text += String(chunk)
    if (text.length > 256) throw new Error('Invalid computer registration token')
  }
  const token = text.trim()
  if (!/^[a-zA-Z0-9_-]{32,128}$/.test(token)) {
    throw new Error('Invalid computer registration token')
  }
  return token
}

// Do not include arbitrary network errors here. They can contain proxy credentials.
function registrationError(origin: string, error: unknown): Error {
  const cause = error instanceof Error ? error.cause : null
  const code = cause instanceof Error ? (cause as NodeJS.ErrnoException).code : undefined
  const reason = code && /^[A-Z0-9_]+$/.test(code) ? ` (${code})` : ''
  const hint =
    code === 'ENOTFOUND' || code === 'EAI_AGAIN'
      ? 'Check DNS and the proxy address.'
      : code && /CERT|TLS|SSL|ISSUER/.test(code)
        ? 'Check the system clock and trusted CA certificates.'
        : 'Check the network and HTTPS_PROXY / NO_PROXY settings.'
  return new Error(
    `Cannot reach ${origin} during registration${reason}. ${hint} Retry with a fresh command.`,
  )
}

export async function enrollWorkspace(
  data: string,
  originText: string,
  input: NodeJS.ReadableStream,
  warn: (message: string) => void,
  request: (url: string, init: RequestInit) => Promise<Response>,
): Promise<void> {
  if (process.platform !== 'linux' || process.getuid?.() === 0) {
    throw new Error('Join the workspace on Linux as the user who will run the daemon')
  }
  const origin = workspaceOrigin(originText)
  if (!origin) throw new Error('The workspace must be an HTTPS origin')
  const previous = await readWorkspaceBinding(data)
  if (previous && previous.origin !== origin) {
    throw new Error('This daemon already belongs to another workspace')
  }
  const token = await enrollmentToken(input)
  await loadPlatformPrimitives()
  await prepareDataFolder(data)
  const [host, device, relay] = await Promise.all([
    loadHostKey(data, warn),
    loadDeviceHostKey(data, warn),
    loadRelayHostKey(data),
  ])
  const [hostKeyPair, deviceKeyPair, relayKeyPair] = await Promise.all([
    importKeyPair(Buffer.from(host.privateKey, 'base64')),
    importKeyPair(Buffer.from(device.privateKey, 'base64')),
    importRelayKey(Buffer.from(relay.privateKey, 'base64')),
  ])
  const relayId = await relayHostId(relayKeyPair.publicKey)
  if (previous && previous.relayId !== relayId) {
    throw new Error("Restore this daemon's identity before joining the workspace again")
  }
  const relayKey = encodeRelayBytes(relayKeyPair.publicKey)
  const hostKey = encodeRelayBytes(hostKeyPair.publicKey)
  const deviceKey = encodeRelayBytes(deviceKeyPair.publicKey)
  const name = normalizeDeviceName(os.hostname()) ?? 'Linux'
  const proof = JSON.stringify([
    'kettu-workspace/enroll/1',
    token,
    relayId,
    relayKey,
    hostKey,
    deviceKey,
    name,
  ])
  const signature = encodeRelayBytes(await relayKeyPair.sign(new TextEncoder().encode(proof)))
  const response = await request(`${origin}/api/workspace/enroll`, {
    method: 'POST',
    headers: { 'content-type': 'application/json' },
    body: JSON.stringify({ token, relayId, relayKey, hostKey, deviceKey, name, signature }),
    redirect: 'error',
    signal: AbortSignal.timeout(15_000),
  }).catch((error: unknown) => {
    throw registrationError(origin, error)
  })
  if (!response.ok) {
    if (response.status === 409) throw new Error('This daemon belongs to another account')
    throw new Error(
      `Registration refused (${response.status}). Create a fresh command in My computers.`,
    )
  }
  const result: unknown = await response.json()
  if (!result || typeof result !== 'object')
    throw new Error('The workspace returned an invalid registration')
  const {
    account,
    subscription,
    familyId,
    refresh_token: refreshToken,
  } = result as {
    account?: { id?: unknown; email?: unknown }
    subscription?: { status?: unknown }
    familyId?: unknown
    refresh_token?: unknown
  }
  if (
    !isAccountId(account?.id) ||
    typeof account.email !== 'string' ||
    !isClientId(familyId) ||
    typeof subscription?.status !== 'string' ||
    typeof refreshToken !== 'string' ||
    refreshToken.length === 0 ||
    refreshToken.length > 512
  ) {
    throw new Error('The workspace returned an invalid registration')
  }
  const binding: WorkspaceBinding = { origin, accountId: account.id, familyId, relayId }
  if (previous && (previous.accountId !== binding.accountId || previous.familyId !== familyId)) {
    throw new Error('This daemon already belongs to another account')
  }
  if (!previous) {
    const file = bindingFile(data)
    const staged = `${file}.${randomUUID()}.pending`
    try {
      await writeFileAtomic(staged, JSON.stringify(binding), 0o600)
      await link(staged, file)
    } finally {
      await rm(staged, { force: true })
    }
  }
  await writeAccount(workspaceAccountFile(data), {
    profile: { id: account.id, email: account.email, name: null, avatarUrl: null },
    subscription: subscription.status,
    ...(await sealToken(refreshToken, NO_SYSTEM_ENCRYPTION)),
  })
}
