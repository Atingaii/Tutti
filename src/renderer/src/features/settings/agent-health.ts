// Combines host-reported read-only health checks with cached renderer model options (and older-host
// fallbacks) so Settings > Agents and Settings > Harnesses can show one-click diagnostics without
// paid probes or secret exposure.

import type { useTranslation } from 'react-i18next'
import type {
  AgentDetails,
  AgentHealth,
  AgentHealthCheckId,
  AgentHealthItem,
  AgentHealthLevel,
  AgentOptions,
  AgentStatus,
} from '@shared/agent-host'
import {
  checkCustomProxyUrl,
  DEFAULT_AGENT_PROXY,
  DEFAULT_SETTINGS,
  resolveEffectiveAgentProxy,
  type HostSettings,
} from '@shared/settings'
import { redactProxyCredentials } from '@shared/settings-catalog'
import { mediumAgo } from '@renderer/lib/format'

type SettingsT = ReturnType<typeof useTranslation<'settings'>>['t']

export interface ResolvedAgentHealth {
  checkedAt: number | null
  overall: AgentHealthLevel
  checks: AgentHealthItem[]
  recentError: string | null
  fromHost: boolean
}

function overallLevel(checks: readonly AgentHealthItem[]): AgentHealthLevel {
  if (checks.some((item) => item.level === 'error')) return 'error'
  if (checks.some((item) => item.level === 'warn')) return 'warn'
  return 'ok'
}

function mergeModelsCheck(
  base: AgentHealthItem | undefined,
  options: AgentOptions | undefined,
  now: number,
  t: SettingsT,
): AgentHealthItem {
  if (base && base.level !== 'ok') return base
  const modelOption = options?.config.find(
    (item) => item.category === 'model' && item.type === 'select',
  )
  const choices = modelOption?.choices ?? []
  const distinct = choices.filter((choice) => !choice.shownAs)
  const count = distinct.length > 0 ? distinct.length : choices.length
  if (count > 0 && modelOption) {
    const active = choices.find((choice) => choice.value === modelOption.value)
    const activeLabel =
      active?.name ?? (typeof modelOption.value === 'string' ? modelOption.value : '')
    const configured = base?.meta?.configuredModel
    const shownModel = activeLabel || configured || ''
    const detailParts: string[] = []
    if (options?.provisional) detailParts.push(t('agents.health.modelsProvisional'))
    if (options?.observedAt) {
      detailParts.push(
        t('agents.health.modelsObserved', { ago: mediumAgo(options.observedAt, now) }),
      )
    }
    return {
      id: 'models',
      level: options?.provisional ? 'warn' : 'ok',
      summary: shownModel
        ? t('agents.health.modelsAvailableWithDefault', { count, model: shownModel })
        : t('agents.health.modelsAvailable', { count }),
      detail: detailParts.join(' · ') || null,
      meta: {
        ...base?.meta,
        modelCount: count,
      },
    }
  }
  if (base) return base
  return {
    id: 'models',
    level: 'ok',
    summary: t('agents.health.modelsNone'),
    detail: t('agents.health.modelsNoneDetail'),
  }
}

/** Synthesizes basic read-only health checks when talking to an older host without `details.health`. */
function fallbackChecks(
  status: AgentStatus,
  settings: Pick<HostSettings, 'proxy' | 'agentProxies'>,
  t: SettingsT,
): AgentHealthItem[] {
  const items: AgentHealthItem[] = []
  const command = status.cli?.command ?? status.program?.command ?? status.harnessName
  const version = status.cli?.installed?.version ?? status.version
  const cliPath = status.binaryOverride ?? status.cli?.installed?.path ?? status.binaryPath ?? null
  const cliProblem = status.cli?.installed?.problem
  items.push({
    id: 'cli',
    level:
      cliProblem || status.state === 'not-installed'
        ? 'error'
        : status.versionWarning
          ? 'warn'
          : 'ok',
    summary: version ? `${command} ${version}` : command,
    detail: cliPath,
    ...(cliProblem || status.state === 'not-installed'
      ? { meta: { path: cliPath, version, fix: 'open-harness' } }
      : { meta: { path: cliPath, version } }),
  })
  if (status.package) {
    items.push({
      id: 'sdk',
      level: status.failedVersion
        ? 'warn'
        : status.task?.state === 'failed' && status.task.stage === 'sdk'
          ? 'error'
          : 'ok',
      summary: `${status.package.name} ${status.package.version}`,
      detail: status.failedVersion?.reason ?? null,
      meta: {
        packageName: status.package.name,
        version: status.package.version,
        ...(status.failedVersion ? { fix: 'reinstall-sdk' } : {}),
      },
    })
  }
  items.push({
    id: 'auth',
    level:
      status.credentialExpired || status.signIn === 'required'
        ? 'error'
        : status.signIn === 'signed-in' || status.apiKey?.set
          ? 'ok'
          : 'warn',
    summary:
      status.account?.email ??
      status.account?.label ??
      (status.signIn === 'required'
        ? t('agents.signInTitle', { name: status.name })
        : status.signIn),
  })
  const effective = resolveEffectiveAgentProxy(
    settings.proxy ?? DEFAULT_SETTINGS.proxy,
    settings.agentProxies?.[status.id] ?? DEFAULT_AGENT_PROXY,
  )
  const proxyIssue = effective.kind === 'custom' ? checkCustomProxyUrl(effective.url) : null
  items.push({
    id: 'proxy',
    level: proxyIssue ? 'error' : 'ok',
    summary:
      effective.kind === 'direct'
        ? t('agents.proxy.direct')
        : effective.kind === 'custom'
          ? redactProxyCredentials(effective.url)
          : t('agents.proxy.follow'),
    ...(proxyIssue ? { meta: { fix: 'open-proxy' } } : {}),
  })
  return items
}

/** Merges host health diagnostics with renderer-side cached model options. */
export function resolveAgentHealth(input: {
  sources: { custom: string | null; models: string | null; apiProblem: boolean }
  status: AgentStatus
  details: AgentDetails | undefined
  options: AgentOptions | undefined
  settings: Pick<HostSettings, 'proxy' | 'agentProxies'>
  now: number
  t: SettingsT
}): ResolvedAgentHealth {
  const { status, details, options, settings, now, t } = input
  const hostHealth: AgentHealth | undefined = details?.health
  const rawChecks = hostHealth ? [...hostHealth.checks] : fallbackChecks(status, settings, t)
  const { custom, models, apiProblem } = input.sources
  const authIndex = rawChecks.findIndex((item) => item.id === 'auth')
  if (
    (custom || apiProblem) &&
    authIndex !== -1 &&
    (!hostHealth ||
      rawChecks[authIndex]?.level !== 'error' ||
      rawChecks[authIndex]?.meta?.fix === 'sign-in') &&
    !status.credentialExpired &&
    !status.movedAccounts?.refused &&
    !status.providersError
  ) {
    rawChecks[authIndex] = apiProblem
      ? { id: 'auth', level: 'error', summary: t('modelSources.checkApi') }
      : {
          id: 'auth',
          level: 'ok',
          summary: t('modelSources.configured', { name: custom }),
          detail: t('modelSources.localCheck'),
        }
  }
  const modelsIndex = rawChecks.findIndex((item) => item.id === 'models')
  const base = rawChecks[modelsIndex]
  const mergedModels: AgentHealthItem =
    base?.level === 'error'
      ? base
      : apiProblem
        ? { id: 'models', level: 'warn', summary: t('modelSources.checkApi') }
        : models
          ? { id: 'models', level: 'ok', summary: models }
          : mergeModelsCheck(base, options, now, t)
  if (modelsIndex >= 0) rawChecks[modelsIndex] = mergedModels
  else rawChecks.push(mergedModels)
  return {
    checkedAt: hostHealth?.checkedAt ?? null,
    overall: overallLevel(rawChecks),
    checks: rawChecks,
    recentError: hostHealth?.recentError ?? null,
    fromHost: Boolean(hostHealth),
  }
}

/** Formats a secret-free plain-text diagnostic summary suitable for clipboard export. */
export function formatHealthReport(
  status: AgentStatus,
  health: ResolvedAgentHealth,
  itemLabel: (id: AgentHealthCheckId) => string,
): string {
  const lines = [
    `${status.name} (${status.harnessName}) — ${health.overall.toUpperCase()}`,
    ...(health.checkedAt ? [`Checked: ${new Date(health.checkedAt).toISOString()}`] : []),
    ...health.checks.map((item) => {
      const parts = [`[${item.level.toUpperCase()}] ${itemLabel(item.id)}: ${item.summary}`]
      if (item.detail) parts.push(`  ${item.detail}`)
      if (item.action) parts.push(`  Action: ${item.action}`)
      return parts.join('\n')
    }),
    ...(health.recentError ? [`Last error: ${health.recentError}`] : []),
  ]
  return lines
    .join('\n')
    .replace(/[\w.+-]+@[\w.-]+\.[a-z]+/gi, '[email]')
    .replace(/(?:[a-z]:[\\/]users[\\/]|\/(?:Users|home)\/)[^\\/\s]+/gi, '~')
    .replace(/(https?:\/\/)(?:[^/\s]*@)?([^/?#\s]+)[^\s]*/gi, '$1$2')
    .replace(/\b(?:bearer|basic)\s+\S+|\b(?:sk-|gh[pousr]_)[\w-]+/gi, '[redacted]')
    .replace(/((?:api[_-]?key|password|secret|token)\s*[:=]\s*)\S+/gi, '$1[redacted]')
}
