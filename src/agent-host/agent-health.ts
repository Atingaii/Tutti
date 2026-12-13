// Read-only, secret-free health diagnostics for an agent and its harness: inspects CLI path and
// version, SDK/runtime integrity, authentication state, effective proxy (plus fast loopback-only
// reachability), endpoint configuration, and model metadata without sending paid probes or
// restarting running sessions.

import { stat } from 'node:fs/promises'
import net from 'node:net'
import type {
  AgentHealth,
  AgentHealthItem,
  AgentHealthLevel,
  AgentStatus,
} from '@shared/agent-host'
import type { Platform } from '@shared/platform'
import {
  checkCustomProxyUrl,
  DEFAULT_AGENT_PROXY,
  DEFAULT_SETTINGS,
  resolveEffectiveAgentProxy,
  type HostSettings,
} from '@shared/settings'
import { configuredClaudeAccount, hasClaudeAuthToken } from './claude/reports'
import { getEnv, type Env } from './find-command'
import { t } from './i18n'
import {
  isLoopbackHost,
  normalizeProxyUrl,
  redactCredentialsInText,
  redactProxyUrl,
} from './proxy-resolve'
import { isObject } from './settings-file'

const EXPIRING_SOON_MS = 24 * 60 * 60 * 1000
const LOCAL_PROXY_PROBE_MS = 400

const SENSITIVE_QUERY_RE =
  /([?&](?:key|api[_-]?key|token|access[_-]?token|refresh[_-]?token|auth|secret|password|sig|signature)=)[^&\s"'<>]+/gi
const AUTH_SCHEME_RE = /\b(Bearer|Basic)\s+[A-Za-z0-9._~+/=-]{8,}/gi
const SECRET_TOKEN_RE =
  /\b(?:sk-ant-[A-Za-z0-9_-]{8,}|sk-(?:proj-|svcacct-|org-)?[A-Za-z0-9_-]{12,}|AIza[0-9A-Za-z_-]{20,}|(?:ghp|gho|ghu|ghs|ghr|github_pat)_[A-Za-z0-9_]{12,}|xox[baprs]-[A-Za-z0-9-]{10,})\b/g
const HEADER_SECRET_RE =
  /((?:authorization|x-api-key|api-key|x-auth-token|proxy-authorization)\s*[:=]\s*)[^\r\n,;]+/gi

/** Strips URL credentials, query secrets, bearer tokens, and common API key patterns from text. */
export function sanitizeDiagnosticText(text: string): string {
  return redactCredentialsInText(text)
    .replace(SENSITIVE_QUERY_RE, '$1<redacted>')
    .replace(AUTH_SCHEME_RE, '$1 <redacted>')
    .replace(SECRET_TOKEN_RE, '<redacted>')
    .replace(HEADER_SECRET_RE, '$1<redacted>')
}

export type EndpointSanitizeResult =
  { ok: true; redacted: string; insecure: boolean } | { ok: false; redacted: string }

/** Validates an HTTP(S) endpoint URL and strips any embedded credentials, query string, or hash. */
export function sanitizeEndpointUrl(raw: string): EndpointSanitizeResult {
  const trimmed = raw.trim()
  if (!trimmed || /\s/.test(trimmed)) {
    return { ok: false, redacted: sanitizeDiagnosticText(trimmed) }
  }
  const parsed = URL.parse(trimmed)
  if (
    !parsed ||
    !parsed.hostname ||
    (parsed.protocol !== 'http:' && parsed.protocol !== 'https:')
  ) {
    return { ok: false, redacted: sanitizeDiagnosticText(trimmed) }
  }
  const cleanPath = parsed.pathname === '/' ? '' : parsed.pathname.replace(/\/+$/, '')
  const redacted = `${parsed.origin}${cleanPath}`
  const insecure = parsed.protocol === 'http:' && !isLoopbackHost(parsed.hostname)
  return { ok: true, redacted, insecure }
}

/**
 * Checks whether a loopback proxy address is accepting TCP connections locally. Never dials remote
 * hosts so health checks emit zero external network traffic.
 */
export function probeLocalProxy(
  proxyUrl: string,
  timeoutMs = LOCAL_PROXY_PROBE_MS,
): Promise<'ok' | 'unreachable' | 'skipped'> {
  const parsed = URL.parse(proxyUrl)
  if (!parsed || !parsed.hostname || !isLoopbackHost(parsed.hostname)) {
    return Promise.resolve('skipped')
  }
  const host = parsed.hostname.replace(/^\[|\]$/g, '')
  const defaultPort = parsed.protocol === 'https:' ? 443 : parsed.protocol === 'socks5:' ? 1080 : 80
  const port = parsed.port ? Number(parsed.port) : defaultPort
  if (!Number.isInteger(port) || port <= 0 || port > 65535) {
    return Promise.resolve('skipped')
  }
  return new Promise((resolve) => {
    let settled = false
    const done = (result: 'ok' | 'unreachable'): void => {
      if (settled) return
      settled = true
      socket.destroy()
      resolve(result)
    }
    const socket = net.createConnection({ host, port })
    socket.setTimeout(timeoutMs)
    socket.once('connect', () => done('ok'))
    socket.once('timeout', () => done('unreachable'))
    socket.once('error', () => done('unreachable'))
  })
}

async function defaultIsFile(file: string): Promise<boolean> {
  try {
    return (await stat(file)).isFile()
  } catch {
    return false
  }
}

function readSettingEnv(
  settings: Record<string, unknown> | null | undefined,
  name: string,
  platform: Platform,
): string | undefined {
  if (!settings || !isObject(settings.env)) return undefined
  if (platform !== 'win32') {
    const value = settings.env[name]
    return typeof value === 'string' ? value : undefined
  }
  const wanted = name.toUpperCase()
  for (const [key, value] of Object.entries(settings.env)) {
    if (key.toUpperCase() === wanted && typeof value === 'string') return value
  }
  return undefined
}

function effectiveEnv(
  env: Readonly<Env>,
  claudeSettings: Record<string, unknown> | null | undefined,
  name: string,
  platform: Platform,
): { value: string; source: 'settings' | 'env' } | null {
  const fromSettings = readSettingEnv(claudeSettings, name, platform)
  if (fromSettings !== undefined) {
    const trimmed = fromSettings.trim()
    return trimmed ? { value: trimmed, source: 'settings' } : null
  }
  const fromEnv = getEnv(env, name, platform)?.trim()
  return fromEnv ? { value: fromEnv, source: 'env' } : null
}

function readEnvProxyVar(
  env: Readonly<Env>,
  platform: Platform,
  harnessId: AgentStatus['harnessId'],
): { variable: string; raw: string; noProxy: string | null } | null {
  const names =
    harnessId === 'zcode'
      ? ['ZCODE_HTTP_PROXY', 'HTTPS_PROXY', 'HTTP_PROXY', 'ALL_PROXY']
      : ['HTTPS_PROXY', 'HTTP_PROXY', 'ALL_PROXY']
  const readOne = (name: string): string | null => {
    const upper = getEnv(env, name, platform)?.trim()
    if (upper) return upper
    if (platform !== 'win32') {
      const lower = getEnv(env, name.toLowerCase(), platform)?.trim()
      if (lower) return lower
    }
    return null
  }
  const noProxy = (harnessId === 'zcode' ? readOne('ZCODE_NO_PROXY') : null) ?? readOne('NO_PROXY')
  for (const name of names) {
    const raw = readOne(name)
    if (raw) return { variable: name, raw, noProxy }
  }
  return null
}

function overallOf(checks: readonly AgentHealthItem[]): AgentHealthLevel {
  if (checks.some((item) => item.level === 'error')) return 'error'
  if (checks.some((item) => item.level === 'warn')) return 'warn'
  return 'ok'
}

export interface AgentHealthInput {
  status: AgentStatus
  env: Readonly<Env>
  platform: Platform
  settings: Pick<HostSettings, 'proxy' | 'agentProxies'>
  node: { nodePath: string | null; nodeVersion: string | null; npmPath: string | null }
  /** Entry file of the currently selected SDK/adapter install on disk, if any. */
  packageEntry: string | null
  /** Last `--version` probe failure for a binary harness, if any. */
  binaryVersionFailure?: string | null
  /** Merged user `settings.json` + `settings.local.json` for Claude Code, when applicable. */
  claudeSettings?: Record<string, unknown> | null
  now?: number
  isFile?(file: string): Promise<boolean>
  probeProxy?(url: string): Promise<'ok' | 'unreachable' | 'skipped'>
}

async function checkCli(
  input: AgentHealthInput,
  isFile: (file: string) => Promise<boolean>,
): Promise<AgentHealthItem> {
  const { status } = input
  const installed = status.cli?.installed ?? null
  const command =
    status.cli?.command ?? status.program?.command ?? status.binaryCommand ?? status.harnessName
  const resolvedPath =
    status.binaryOverride ??
    installed?.path ??
    status.binaryPath ??
    status.unusedProgram?.path ??
    null
  const version = installed?.version ?? status.version ?? null
  const notes: string[] = []
  if (installed?.variable)
    notes.push(t('agent.health.cli.envOverride', { variable: installed.variable }))
  else if (status.binaryOverride) notes.push(t('agent.health.cli.binaryOverride'))
  else if (status.cli?.method)
    notes.push(t('agent.health.cli.method', { method: status.cli.method }))
  if (status.cli?.update?.version) {
    notes.push(t('agent.health.cli.updateAvailable', { version: status.cli.update.version }))
  } else if (status.cli?.newerVersion) {
    notes.push(t('agent.health.cli.updateAvailable', { version: status.cli.newerVersion }))
  }

  const metaBase = {
    path: resolvedPath,
    version,
  }

  if (installed?.problem) {
    const { problem } = installed
    if (problem.kind === 'unsupported' && problem.reason === 'windows-shim') {
      return {
        id: 'cli',
        level: 'error',
        summary: t('agent.health.cli.windowsShim', { command }),
        detail: [resolvedPath, ...notes].filter(Boolean).join(' · ') || null,
        action: t('agent.health.cli.windowsShimAction'),
        meta: { ...metaBase, fix: 'choose-binary' },
      }
    }
    if (problem.kind === 'unsupported') {
      return {
        id: 'cli',
        level: 'error',
        summary: t('agent.health.cli.unsupported', { command }),
        detail: [resolvedPath, ...notes].filter(Boolean).join(' · ') || null,
        action: t('agent.health.cli.unsupportedAction'),
        meta: { ...metaBase, fix: 'choose-binary' },
      }
    }
    if (problem.kind === 'too-old') {
      return {
        id: 'cli',
        level: 'error',
        summary: t('agent.health.cli.tooOld', {
          command,
          version: version ?? '?',
          minimum: problem.minimum,
        }),
        detail: [resolvedPath, ...notes].filter(Boolean).join(' · ') || null,
        action: t('agent.health.cli.tooOldAction', { command, minimum: problem.minimum }),
        meta: { ...metaBase, fix: status.cli?.update ? 'update-cli' : 'open-harness' },
      }
    }
    return {
      id: 'cli',
      level: 'error',
      summary: t('agent.health.cli.failed', { command }),
      detail: sanitizeDiagnosticText(problem.reason),
      action: t('agent.health.cli.unsupportedAction'),
      meta: { ...metaBase, fix: 'choose-binary' },
    }
  }

  if (status.reason) {
    if (status.reason.kind === 'not-installed') {
      return {
        id: 'cli',
        level: 'error',
        summary: t('agent.health.cli.missing', { command }),
        detail: status.detail ? sanitizeDiagnosticText(status.detail) : null,
        action: t('agent.health.cli.missingAction', { name: status.harnessName }),
        meta: { ...metaBase, fix: 'install' },
      }
    }
    if (status.reason.kind === 'too-old') {
      return {
        id: 'cli',
        level: 'error',
        summary: t('agent.health.cli.tooOld', {
          command,
          version: status.reason.installed ?? '?',
          minimum: status.reason.minimum,
        }),
        detail: resolvedPath,
        action: t('agent.health.cli.tooOldAction', { command, minimum: status.reason.minimum }),
        meta: { ...metaBase, fix: status.cli?.update ? 'update-cli' : 'open-harness' },
      }
    }
    if (status.reason.kind === 'cannot-run') {
      return {
        id: 'cli',
        level: 'error',
        summary: t('agent.health.cli.unsupported', { command }),
        detail: sanitizeDiagnosticText(status.reason.why),
        action: t('agent.health.cli.unsupportedAction'),
        meta: { ...metaBase, fix: 'choose-binary' },
      }
    }
  }

  if (resolvedPath && !(await isFile(resolvedPath))) {
    return {
      id: 'cli',
      level: 'error',
      summary: t('agent.health.cli.fileMissing'),
      detail: resolvedPath,
      action: t('agent.health.cli.unsupportedAction'),
      meta: { ...metaBase, fix: 'choose-binary' },
    }
  }

  if (status.task?.state === 'failed' && status.task.stage === 'cli') {
    return {
      id: 'cli',
      level: 'warn',
      summary: version
        ? t('agent.health.cli.ok', { command, version })
        : t('agent.health.cli.okNoVersion', { command }),
      detail: status.task.error ? sanitizeDiagnosticText(status.task.error) : resolvedPath,
      action: status.cli?.update
        ? t('agent.health.cli.updateAvailable', { version: status.cli.update.version })
        : null,
      meta: { ...metaBase, fix: status.cli?.update ? 'update-cli' : 'open-harness' },
    }
  }

  if (status.versionWarning) {
    const { broken, supported, version: warnVer } = status.versionWarning
    return {
      id: 'cli',
      level: 'warn',
      summary:
        broken || !supported
          ? t('agent.health.cli.versionBroken', { command, version: warnVer })
          : t('agent.health.cli.versionUnsupported', {
              command,
              version: warnVer,
              supported,
            }),
      detail: [resolvedPath, ...notes].filter(Boolean).join(' · ') || null,
      meta: { ...metaBase, fix: status.cli?.update ? 'update-cli' : 'open-harness' },
    }
  }

  if (!version && input.binaryVersionFailure) {
    return {
      id: 'cli',
      level: 'warn',
      summary: t('agent.health.cli.failed', { command }),
      detail: sanitizeDiagnosticText(input.binaryVersionFailure),
      meta: { ...metaBase, fix: 'open-harness' },
    }
  }

  return {
    id: 'cli',
    level: 'ok',
    summary: version
      ? t('agent.health.cli.ok', { command, version })
      : t('agent.health.cli.okNoVersion', { command }),
    detail: [resolvedPath, ...notes].filter(Boolean).join(' · ') || null,
    meta: metaBase,
  }
}

async function checkSdk(
  input: AgentHealthInput,
  isFile: (file: string) => Promise<boolean>,
): Promise<AgentHealthItem | null> {
  const { status, node, packageEntry } = input
  const pkg = status.package
  const reason = status.reason
  if (
    !pkg &&
    reason?.kind !== 'needs-node' &&
    reason?.kind !== 'needs-npm' &&
    reason?.kind !== 'needs-uv'
  ) {
    return null
  }
  const packageName = pkg?.name ?? status.harnessName
  if (reason?.kind === 'needs-node') {
    return {
      id: 'sdk',
      level: 'error',
      summary: reason.installed
        ? t('agent.health.sdk.nodeOutdated', {
            installed: reason.installed,
            required: reason.minimum ?? '',
          })
        : t('agent.health.sdk.nodeMissing'),
      detail: status.detail ? sanitizeDiagnosticText(status.detail) : null,
      meta: { packageName, version: pkg?.version ?? null, fix: 'open-harness' },
    }
  }
  if (reason?.kind === 'needs-npm') {
    return {
      id: 'sdk',
      level: 'error',
      summary: t('agent.health.sdk.npmMissing'),
      action: t('agent.health.sdk.npmMissingAction', { package: packageName }),
      meta: { packageName, version: pkg?.version ?? null, fix: 'open-harness' },
    }
  }
  if (reason?.kind === 'needs-uv') {
    return {
      id: 'sdk',
      level: 'error',
      summary: reason.installed
        ? t('agent.health.sdk.uvOutdated', {
            installed: reason.installed,
            required: reason.minimum ?? '',
          })
        : t('agent.health.sdk.uvMissing'),
      detail: status.detail ? sanitizeDiagnosticText(status.detail) : null,
      meta: { packageName, fix: 'open-harness' },
    }
  }
  if (!pkg) return null

  if (
    status.task?.state === 'failed' &&
    (status.task.stage === 'sdk' || status.task.stage === 'adapter')
  ) {
    return {
      id: 'sdk',
      level: pkg.installed ? 'warn' : 'error',
      summary: t('agent.health.sdk.updateFailed'),
      detail: status.task.error ? sanitizeDiagnosticText(status.task.error) : null,
      action: t('agent.health.sdk.updateFailedAction'),
      meta: {
        packageName,
        version: pkg.version,
        fix: status.update ? 'update-sdk' : 'reinstall-sdk',
      },
    }
  }

  if (status.failedVersion) {
    return {
      id: 'sdk',
      level: 'warn',
      summary: t('agent.health.sdk.fallback', {
        runs: status.failedVersion.runs ?? pkg.version,
        failed: status.failedVersion.version,
      }),
      detail: sanitizeDiagnosticText(status.failedVersion.reason),
      action: t('agent.health.sdk.fallbackAction', {
        package: packageName,
        failed: status.failedVersion.version,
      }),
      meta: { packageName, version: pkg.version, fix: 'reinstall-sdk' },
    }
  }

  if (!pkg.installed) {
    if (!node.npmPath) {
      return {
        id: 'sdk',
        level: 'error',
        summary: t('agent.health.sdk.npmMissing'),
        action: t('agent.health.sdk.npmMissingAction', { package: packageName }),
        meta: { packageName, version: pkg.version, fix: 'open-harness' },
      }
    }
    return {
      id: 'sdk',
      level: 'ok',
      summary: t('agent.health.sdk.onFirstUse', { package: packageName, version: pkg.version }),
      detail: t('agent.health.sdk.onFirstUseReady'),
      meta: { packageName, version: pkg.version },
    }
  }

  if (packageEntry && !(await isFile(packageEntry))) {
    return {
      id: 'sdk',
      level: 'error',
      summary: t('agent.health.sdk.entryMissing', { package: packageName, version: pkg.version }),
      action: t('agent.health.sdk.entryMissingAction', { package: packageName }),
      meta: { packageName, version: pkg.version, fix: 'reinstall-sdk' },
    }
  }

  const runtimeNote =
    !pkg.isSdk && node.nodeVersion
      ? t('agent.health.sdk.runtimeOk', { version: node.nodeVersion })
      : null
  return {
    id: 'sdk',
    level: 'ok',
    summary: t('agent.health.sdk.ok', { package: packageName, version: pkg.version }),
    detail: runtimeNote,
    meta: { packageName, version: pkg.version },
  }
}

function checkAuth(input: AgentHealthInput, now: number): AgentHealthItem {
  const { status, env, platform, claudeSettings } = input
  if (status.movedAccounts?.refused) {
    return {
      id: 'auth',
      level: 'error',
      summary: t('agent.health.auth.movedRefused', { name: status.harnessName }),
      detail: status.movedAccounts.audience,
      meta: { fix: 'open-harness' },
    }
  }
  if (status.credentialExpired) {
    return {
      id: 'auth',
      level: 'error',
      summary: t('agent.health.auth.expired'),
      action: t('agent.health.auth.expiredAction'),
      meta: { fix: 'sign-in' },
    }
  }
  if (status.providers !== undefined) {
    if (status.providersError) {
      return {
        id: 'auth',
        level: 'error',
        summary: t('agent.health.auth.providersError'),
        detail: sanitizeDiagnosticText(status.providersError),
      }
    }
    const connected = status.providers.filter((p) => p.accounts.some((a) => !a.needsAuth)).length
    if (connected > 0) {
      return {
        id: 'auth',
        level: 'ok',
        summary: t('agent.health.auth.providersConnected', { count: connected }),
      }
    }
    return {
      id: 'auth',
      level: status.signIn === 'required' ? 'error' : 'warn',
      summary: t('agent.health.auth.providersNone'),
      action: t('agent.health.auth.requiredAction'),
      meta: { fix: 'sign-in' },
    }
  }
  if (status.modelProviders !== undefined) {
    const providers = status.modelProviders ?? []
    if (providers.length > 0) {
      return {
        id: 'auth',
        level: 'ok',
        summary: t('agent.health.auth.providersConnected', { count: providers.length }),
      }
    }
  }

  const envMethods = status.authMethods.filter((method) => method.type === 'env')
  const setEnvVars = envMethods.flatMap((m) =>
    (m.envVars ?? []).filter((v) => v.set).map((v) => v.name),
  )
  const missingRequiredEnv = envMethods.flatMap((m) =>
    (m.envVars ?? []).filter((v) => !v.optional && !v.set).map((v) => v.name),
  )

  if (status.harnessId === 'claude-code') {
    const claudeVars: string[] = []
    for (const name of [
      'ANTHROPIC_API_KEY',
      'ANTHROPIC_AUTH_TOKEN',
      'ANTHROPIC_FOUNDRY_API_KEY',
      'CLAUDE_CODE_USE_BEDROCK',
      'CLAUDE_CODE_USE_VERTEX',
      'CLAUDE_CODE_USE_FOUNDRY',
      'CLAUDE_CODE_USE_MANTLE',
    ]) {
      if (effectiveEnv(env, claudeSettings, name, platform)) claudeVars.push(name)
    }
    const configured = configuredClaudeAccount(env, claudeSettings ?? {}, platform)
    if (configured && configured.kind !== 'none') {
      return {
        id: 'auth',
        level: 'ok',
        summary: t('agent.health.auth.configured', { label: configured.label }),
        detail:
          claudeVars.length > 0
            ? t('agent.health.auth.configuredVars', { vars: claudeVars.join(', ') })
            : null,
        meta: { envVars: claudeVars },
      }
    }
    const customBase = effectiveEnv(env, claudeSettings, 'ANTHROPIC_BASE_URL', platform)
    const hasAuth =
      hasClaudeAuthToken(env, claudeSettings ?? {}, platform) ||
      effectiveEnv(env, claudeSettings, 'ANTHROPIC_API_KEY', platform) !== null ||
      effectiveEnv(env, claudeSettings, 'ANTHROPIC_CUSTOM_HEADERS', platform) !== null
    if (customBase && !hasAuth && status.signIn !== 'signed-in') {
      return {
        id: 'auth',
        level: 'warn',
        summary: t('agent.health.auth.customEndpointNoAuth'),
        action: t('agent.health.auth.customEndpointNoAuthAction'),
      }
    }
  }

  if (status.signIn === 'required') {
    return {
      id: 'auth',
      level: 'error',
      summary: t('agent.health.auth.required'),
      detail:
        missingRequiredEnv.length > 0
          ? t('agent.health.auth.missingEnv', { vars: missingRequiredEnv.join(', ') })
          : null,
      action: t('agent.health.auth.requiredAction'),
      meta: {
        ...(missingRequiredEnv.length > 0 ? { envVars: missingRequiredEnv } : {}),
        fix: 'sign-in',
      },
    }
  }

  const account = status.account
  if (account && account.kind !== 'none') {
    const expiringSoon =
      account.kind === 'account' &&
      account.signInEnds !== undefined &&
      account.signInEnds - now < EXPIRING_SOON_MS
    if (
      account.kind === 'account' &&
      account.signInEnds !== undefined &&
      account.signInEnds <= now
    ) {
      return {
        id: 'auth',
        level: 'error',
        summary: t('agent.health.auth.expired'),
        action: t('agent.health.auth.expiredAction'),
        meta: { fix: 'sign-in' },
      }
    }
    const summary = account.email
      ? t('agent.health.auth.signedInEmail', { email: account.email, label: account.label })
      : account.kind === 'account'
        ? t('agent.health.auth.signedIn', { label: account.label })
        : t('agent.health.auth.configured', { label: account.label })
    return {
      id: 'auth',
      level: expiringSoon ? 'warn' : 'ok',
      summary,
      detail: expiringSoon
        ? t('agent.health.auth.expiringSoon')
        : setEnvVars.length > 0
          ? t('agent.health.auth.configuredVars', { vars: setEnvVars.join(', ') })
          : null,
      ...(setEnvVars.length > 0 ? { meta: { envVars: setEnvVars } } : {}),
    }
  }

  if (status.apiKey?.set) {
    return {
      id: 'auth',
      level: 'ok',
      summary: t('agent.health.auth.apiKeySet'),
    }
  }
  if (setEnvVars.length > 0) {
    return {
      id: 'auth',
      level: 'ok',
      summary: t('agent.health.auth.configuredVars', { vars: setEnvVars.join(', ') }),
      meta: { envVars: setEnvVars },
    }
  }
  if (missingRequiredEnv.length > 0) {
    return {
      id: 'auth',
      level: 'warn',
      summary: t('agent.health.auth.missingEnv', { vars: missingRequiredEnv.join(', ') }),
      action: t('agent.health.auth.requiredAction'),
      meta: { envVars: missingRequiredEnv, fix: 'sign-in' },
    }
  }

  return {
    id: 'auth',
    level: 'warn',
    summary: t('agent.health.auth.unknown'),
    detail: t('agent.health.auth.unknownDetail'),
  }
}

async function checkProxy(
  input: AgentHealthInput,
  probeProxy: (url: string) => Promise<'ok' | 'unreachable' | 'skipped'>,
): Promise<AgentHealthItem> {
  const { status, env, platform, settings } = input
  const globalProxy = settings.proxy ?? DEFAULT_SETTINGS.proxy
  const agentProxy = settings.agentProxies?.[status.id] ?? DEFAULT_AGENT_PROXY
  const effective = resolveEffectiveAgentProxy(globalProxy, agentProxy)

  if (effective.kind === 'direct') {
    return {
      id: 'proxy',
      level: 'ok',
      summary: t('agent.health.proxy.direct'),
    }
  }

  if (effective.kind === 'custom') {
    const issue = checkCustomProxyUrl(effective.url)
    if (issue === 'socks-credentials') {
      return {
        id: 'proxy',
        level: 'error',
        summary: t('agent.health.proxy.socksCredentials'),
        action: t('agent.health.proxy.invalidAction'),
        meta: { fix: 'open-proxy' },
      }
    }
    const normalized = issue === null ? normalizeProxyUrl(effective.url) : null
    if (issue !== null || !normalized) {
      return {
        id: 'proxy',
        level: 'error',
        summary: t('agent.health.proxy.invalid'),
        action: t('agent.health.proxy.invalidAction'),
        meta: { fix: 'open-proxy' },
      }
    }
    const redacted = redactProxyUrl(normalized)
    const reachability = await probeProxy(normalized)
    if (reachability === 'unreachable') {
      return {
        id: 'proxy',
        level: 'error',
        summary: t('agent.health.proxy.localUnreachable', { url: redacted }),
        action: t('agent.health.proxy.localUnreachableAction'),
        meta: { redactedUrl: redacted, fix: 'open-proxy' },
      }
    }
    const noProxy = effective.noProxy.trim()
    return {
      id: 'proxy',
      level: 'ok',
      summary: t(
        effective.source === 'agent'
          ? 'agent.health.proxy.customAgent'
          : 'agent.health.proxy.customGlobal',
        { url: redacted },
      ),
      detail: noProxy ? t('agent.health.proxy.noProxy', { list: noProxy }) : null,
      meta: { redactedUrl: redacted },
    }
  }

  const fromEnv = readEnvProxyVar(env, platform, status.harnessId)
  if (!fromEnv) {
    return {
      id: 'proxy',
      level: 'ok',
      summary: t('agent.health.proxy.environmentDirect'),
    }
  }
  const normalized = normalizeProxyUrl(fromEnv.raw)
  if (!normalized) {
    return {
      id: 'proxy',
      level: 'error',
      summary: t('agent.health.proxy.invalid'),
      detail: fromEnv.variable,
      action: t('agent.health.proxy.invalidAction'),
      meta: { envVars: [fromEnv.variable], fix: 'open-proxy' },
    }
  }
  const redacted = redactProxyUrl(normalized)
  const reachability = await probeProxy(normalized)
  if (reachability === 'unreachable') {
    return {
      id: 'proxy',
      level: 'error',
      summary: t('agent.health.proxy.localUnreachable', { url: redacted }),
      detail: fromEnv.variable,
      action: t('agent.health.proxy.localUnreachableAction'),
      meta: { redactedUrl: redacted, envVars: [fromEnv.variable], fix: 'open-proxy' },
    }
  }
  return {
    id: 'proxy',
    level: 'ok',
    summary: t('agent.health.proxy.envProxy', { variable: fromEnv.variable, url: redacted }),
    detail: fromEnv.noProxy ? t('agent.health.proxy.noProxy', { list: fromEnv.noProxy }) : null,
    meta: { redactedUrl: redacted, envVars: [fromEnv.variable] },
  }
}

function checkEndpoint(input: AgentHealthInput): AgentHealthItem {
  const { status, env, platform, claudeSettings } = input
  const harness = status.harnessId

  if (harness === 'claude-code') {
    const cloudFlags: readonly [string, string][] = [
      ['CLAUDE_CODE_USE_BEDROCK', 'AWS Bedrock'],
      ['CLAUDE_CODE_USE_VERTEX', 'Google Vertex AI'],
      ['CLAUDE_CODE_USE_FOUNDRY', 'Azure AI Foundry'],
      ['CLAUDE_CODE_USE_MANTLE', 'Mantle'],
    ]
    for (const [variable, provider] of cloudFlags) {
      const hit = effectiveEnv(env, claudeSettings, variable, platform)
      if (hit && (hit.value === '1' || hit.value.toLowerCase() === 'true')) {
        const foundryUrl =
          variable === 'CLAUDE_CODE_USE_FOUNDRY'
            ? effectiveEnv(env, claudeSettings, 'ANTHROPIC_FOUNDRY_BASE_URL', platform)
            : null
        if (foundryUrl) {
          const parsed = sanitizeEndpointUrl(foundryUrl.value)
          if (!parsed.ok) {
            return {
              id: 'endpoint',
              level: 'error',
              summary: t('agent.health.endpoint.invalid', { source: 'ANTHROPIC_FOUNDRY_BASE_URL' }),
              action: t('agent.health.endpoint.invalidAction'),
            }
          }
          return {
            id: 'endpoint',
            level: parsed.insecure ? 'warn' : 'ok',
            summary: t('agent.health.endpoint.cloud', { provider }),
            detail: parsed.redacted,
            ...(parsed.insecure ? { action: t('agent.health.endpoint.insecureHttpAction') } : {}),
            meta: {
              redactedUrl: parsed.redacted,
              envVars: [variable, 'ANTHROPIC_FOUNDRY_BASE_URL'],
            },
          }
        }
        return {
          id: 'endpoint',
          level: 'ok',
          summary: t('agent.health.endpoint.cloud', { provider }),
          detail: t('agent.health.endpoint.fromSource', { source: variable }),
          meta: { envVars: [variable] },
        }
      }
    }
    const customBase = effectiveEnv(env, claudeSettings, 'ANTHROPIC_BASE_URL', platform)
    if (customBase) {
      const source =
        customBase.source === 'settings'
          ? 'settings.json (ANTHROPIC_BASE_URL)'
          : 'ANTHROPIC_BASE_URL'
      const parsed = sanitizeEndpointUrl(customBase.value)
      if (!parsed.ok) {
        return {
          id: 'endpoint',
          level: 'error',
          summary: t('agent.health.endpoint.invalid', { source }),
          action: t('agent.health.endpoint.invalidAction'),
          meta: { envVars: ['ANTHROPIC_BASE_URL'] },
        }
      }
      return {
        id: 'endpoint',
        level: parsed.insecure ? 'warn' : 'ok',
        summary: t('agent.health.endpoint.custom', { url: parsed.redacted }),
        detail: parsed.insecure
          ? t('agent.health.endpoint.insecureHttp')
          : t('agent.health.endpoint.fromSource', { source }),
        ...(parsed.insecure ? { action: t('agent.health.endpoint.insecureHttpAction') } : {}),
        meta: { redactedUrl: parsed.redacted, envVars: ['ANTHROPIC_BASE_URL'] },
      }
    }
    return {
      id: 'endpoint',
      level: 'ok',
      summary: t('agent.health.endpoint.default', { name: status.harnessName }),
      detail: 'https://api.anthropic.com',
      meta: { redactedUrl: 'https://api.anthropic.com' },
    }
  }

  const candidateVars =
    harness === 'codex'
      ? ['OPENAI_BASE_URL']
      : harness === 'deepseek'
        ? ['DEEPSEEK_BASE_URL', 'OPENAI_BASE_URL']
        : harness === 'gemini'
          ? ['GOOGLE_GEMINI_BASE_URL', 'GEMINI_API_BASE_URL']
          : ['ANTHROPIC_BASE_URL', 'OPENAI_BASE_URL']

  for (const variable of candidateVars) {
    const raw = getEnv(env, variable, platform)?.trim()
    if (!raw) continue
    const parsed = sanitizeEndpointUrl(raw)
    if (!parsed.ok) {
      return {
        id: 'endpoint',
        level: 'error',
        summary: t('agent.health.endpoint.invalid', { source: variable }),
        action: t('agent.health.endpoint.invalidAction'),
        meta: { envVars: [variable] },
      }
    }
    return {
      id: 'endpoint',
      level: parsed.insecure ? 'warn' : 'ok',
      summary: t('agent.health.endpoint.custom', { url: parsed.redacted }),
      detail: parsed.insecure
        ? t('agent.health.endpoint.insecureHttp')
        : t('agent.health.endpoint.fromSource', { source: variable }),
      ...(parsed.insecure ? { action: t('agent.health.endpoint.insecureHttpAction') } : {}),
      meta: { redactedUrl: parsed.redacted, envVars: [variable] },
    }
  }

  return {
    id: 'endpoint',
    level: 'ok',
    summary: t('agent.health.endpoint.default', { name: status.harnessName }),
  }
}

function checkModelsBaseline(input: AgentHealthInput): AgentHealthItem {
  const { status, env, platform, claudeSettings } = input
  if (status.modelProviders && status.modelProviders.length > 0) {
    const count = status.modelProviders.reduce((sum, p) => sum + p.models, 0)
    return {
      id: 'models',
      level: count > 0 ? 'ok' : 'warn',
      summary: t('agent.health.models.providerCount', {
        count,
        providers: status.modelProviders.length,
      }),
      meta: { modelCount: count },
    }
  }
  let configuredModel: string | null = null
  if (status.harnessId === 'claude-code') {
    const fromEnv = effectiveEnv(env, claudeSettings, 'ANTHROPIC_MODEL', platform)?.value
    const fromFile =
      typeof claudeSettings?.model === 'string' && claudeSettings.model.trim() !== ''
        ? claudeSettings.model.trim()
        : null
    configuredModel = fromEnv ?? fromFile
  } else if (status.harnessId === 'codex') {
    configuredModel = getEnv(env, 'OPENAI_MODEL', platform)?.trim() || null
  }
  if (configuredModel) {
    return {
      id: 'models',
      level: 'ok',
      summary: t('agent.health.models.configured', { model: configuredModel }),
      meta: { configuredModel },
    }
  }
  return {
    id: 'models',
    level: 'ok',
    summary: t('agent.health.models.notReadYet'),
    detail: t('agent.health.models.notReadYetDetail'),
  }
}

function pickRecentError(input: AgentHealthInput): string | null {
  const { status, binaryVersionFailure } = input
  const raw =
    (status.task?.state === 'failed' ? status.task.error : null) ??
    status.failedVersion?.reason ??
    (status.state === 'failed' ? status.detail : null) ??
    status.providersError ??
    status.limitsError ??
    binaryVersionFailure ??
    null
  if (!raw || !raw.trim()) return null
  return sanitizeDiagnosticText(raw.trim())
}

/** Builds a non-disruptive, secret-free diagnostic report for an agent and its harness. */
export async function buildAgentHealth(input: AgentHealthInput): Promise<AgentHealth> {
  const now = input.now ?? Date.now()
  const isFile = input.isFile ?? defaultIsFile
  const probeProxy = input.probeProxy ?? probeLocalProxy
  const [cli, sdk, proxy] = await Promise.all([
    checkCli(input, isFile),
    checkSdk(input, isFile),
    checkProxy(input, probeProxy),
  ])
  const auth = checkAuth(input, now)
  const endpoint = checkEndpoint(input)
  const models = checkModelsBaseline(input)
  const checks = [cli, ...(sdk ? [sdk] : []), auth, proxy, endpoint, models]
  return {
    checkedAt: now,
    overall: overallOf(checks),
    checks,
    recentError: pickRecentError(input),
  }
}
