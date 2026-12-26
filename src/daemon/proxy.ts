// The proxy of the daemon's own requests, as the app's sessions follow Settings › Advanced: the
// custom proxy, else the proxy variables the daemon runs with, plus automatic NO_PROXY bypass
// for any active self-hosted relay (`ownRelay`).

import { setGlobalProxyFromEnv } from 'node:http'
import type { Platform } from '@shared/platform'
import { checkCustomProxyUrl, type ProxySettings, type SettingsFile } from '@shared/settings'
import type { Env } from '../agent-host/find-command'
import { applyProxy, stripProxyEnv } from '../agent-host/shell-env'
import { normalizeProxyUrl } from '../agent-host/proxy-resolve'
import { proxyFetch } from '../agent-host/proxy-fetch'
import { createLogger } from '../main/log'

const log = createLogger('daemon-proxy')
const PROXY_VARIABLES = ['HTTP_PROXY', 'HTTPS_PROXY', 'ALL_PROXY', 'NO_PROXY'].flatMap((name) => [
  name,
  name.toLowerCase(),
])

/** The proxy variables the process's fetch was last given, as JSON. */
let applied: string | null = null
/** Puts the process's fetch back as it started, before the last proxy was set. */
let restore: (() => void) | null = null

function daemonPlatform(platform: NodeJS.Platform = process.platform): Platform {
  if (platform === 'darwin' || platform === 'win32') return platform
  return 'linux'
}

/**
 * Returns the active self-hosted relay URL from settings when `ownRelayEnabled` is on, or `null`
 * otherwise. Used to automatically add the relay's host/IP to `NO_PROXY`.
 */
export function ownRelayBypassUrl(
  settings:
    { remote?: Pick<SettingsFile['remote'], 'ownRelayEnabled' | 'ownRelay'> } | null | undefined,
): string | null {
  const remote = settings?.remote
  if (!remote?.ownRelayEnabled || !remote.ownRelay?.url) return null
  return remote.ownRelay.url
}

// Adapted from https://github.com/KettuAI/Kettu/blob/23915b72a/src/daemon/proxy.ts
export function daemonProxyProblem(url: string, fromEnv = false): string | null {
  const issue = checkCustomProxyUrl(url)
  if (!fromEnv && issue === 'socks-credentials')
    return 'SOCKS proxy URLs cannot include credentials'
  const normalized = normalizeProxyUrl(url)
  if ((!fromEnv && issue === 'invalid') || !normalized) {
    return 'Use an HTTP, HTTPS or SOCKS5 proxy URL with a valid port'
  }
  const parsed = new URL(normalized)
  if (parsed.port === '0') return 'Proxy ports must be between 1 and 65535'
  if ((parsed.pathname && parsed.pathname !== '/') || /[?#]/.test(url)) {
    return 'A proxy URL cannot include a path, query or fragment'
  }
  return null
}

export function daemonProxyEnv(
  proxy: ProxySettings,
  env: NodeJS.ProcessEnv,
  ownRelayUrl?: string | null,
  platform: NodeJS.Platform = process.platform,
): { variables: Env; warning?: string } {
  if (proxy.mode === 'custom') {
    const problem = daemonProxyProblem(proxy.url)
    if (problem)
      return { variables: stripProxyEnv(env), warning: `${problem}. Connecting directly.` }
  }
  const sanitized = { ...env }
  const invalid: string[] = []
  if (proxy.mode === 'environment') {
    for (const key of PROXY_VARIABLES) {
      if (key.toUpperCase() === 'NO_PROXY') continue
      const raw = env[key]?.trim()
      if (!raw) continue
      if (daemonProxyProblem(raw, true)) {
        invalid.push(key)
        delete sanitized[key]
      } else {
        sanitized[key] = normalizeProxyUrl(raw)!
      }
    }
  }
  return {
    variables: applyProxy(
      sanitized,
      proxy,
      daemonPlatform(platform),
      ownRelayUrl ? { ownRelayUrl } : undefined,
    ),
    ...(invalid.length
      ? { warning: `Ignoring invalid proxy variables: ${invalid.join(', ')}` }
      : {}),
  }
}

function setProcessProxy(variables: Env): () => void {
  // Undici falls back to process.env for missing fields, including values just discarded.
  const saved = new Map<string, string>()
  try {
    for (const name of PROXY_VARIABLES) {
      const value = process.env[name]
      if (value === undefined) continue
      saved.set(name, value)
      delete process.env[name]
    }
    return setGlobalProxyFromEnv(variables)
  } finally {
    for (const [name, value] of saved) process.env[name] = value
  }
}

let applyWarning: string | undefined

export function daemonProxyWarning(): string | undefined {
  return applyWarning
}

/**
 * Computes the effective proxy environment variables (including loopback and optional `ownRelay`
 * bypasses) and applies them to Node's process-global `fetch` when changed.
 */
export function applyDaemonProcessProxy(
  proxy: ProxySettings,
  env: NodeJS.ProcessEnv,
  ownRelayUrl?: string | null,
  platform: NodeJS.Platform = process.platform,
): Env {
  const { variables, warning } = daemonProxyEnv(proxy, env, ownRelayUrl, platform)
  const chosen = JSON.stringify([
    warning,
    ...PROXY_VARIABLES.map((name) => variables[name] ?? null),
  ])
  if (chosen !== applied) {
    restore?.()
    restore = null
    applyWarning = undefined
    if (warning) log.warn(warning)
    try {
      restore = setProcessProxy(variables)
    } catch {
      applyWarning = 'The process proxy could not be applied. Connecting directly.'
      log.warn(applyWarning)
    }
    applied = chosen
  }
  return applyWarning ? stripProxyEnv(variables) : variables
}

/** Resets cached process-global proxy state in unit tests. */
export function resetDaemonProcessProxyForTests(): void {
  restore?.()
  restore = null
  applied = null
  applyWarning = undefined
}

/**
 * A fetch through the proxy `proxy()` sets. Node's fetch takes its proxy from the whole process,
 * so each request first sets it there when the setting changed since the last one.
 */
export function proxiedFetch(
  proxy: () => ProxySettings,
  env: NodeJS.ProcessEnv,
  ownRelayUrl?: () => string | null,
): (url: string, init: RequestInit) => Promise<Response> {
  return (url, init) => {
    const variables = applyDaemonProcessProxy(proxy(), env, ownRelayUrl?.() ?? null)
    if (PROXY_VARIABLES.some((name) => variables[name]?.toLowerCase().startsWith('socks'))) {
      return proxyFetch(() => variables, daemonPlatform())(url, init)
    }
    return fetch(url, init)
  }
}
