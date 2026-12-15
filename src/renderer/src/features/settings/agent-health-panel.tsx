// Compact, accessible one-click health check group shared by Settings > Agents and
// Settings > Harnesses. Runs only read-only local detection and cached option reads (no paid
// probes, no secret exposure, no disruptive restarts).

import { useState } from 'react'
import { Alert02Icon, AlertCircleIcon, RefreshIcon, Tick02Icon } from '@hugeicons/core-free-icons'
import { useTranslation } from 'react-i18next'
import type { AgentHealthFix, AgentHealthItem, AgentStatus } from '@shared/agent-host'
import { Icon } from '@renderer/components/affect/app-shell'
import { mediumAgo } from '@renderer/lib/format'
import { errorMessage } from '@renderer/lib/host'
import { isWorkspace } from '@renderer/lib/platform'
import { useNow } from '@renderer/lib/use-now'
import { modelSources } from '@renderer/features/agents/model-sources'
import { useAgentProviderConfig } from '@renderer/stores/agent-providers'
import { requestFleetHarnessUpdates } from '@renderer/features/updates/harness-updates'
import {
  optionsLoaded,
  optionsOn,
  readHostAgentOptions,
  useAgentOptionsStore,
} from '@renderer/stores/agent-options'
import { useHostScope } from '@renderer/stores/host-scope'
import { openHarnessSettings, openSettingsRow } from '@renderer/stores/view'
import { formatHealthReport, resolveAgentHealth } from './agent-health'
import { useAction } from './agent-helpers'
import { WithCode } from './agent-parts'
import { ControlError, CopyAction, Pill, SetButton } from './controls'
import { openInstall } from './harness-install'
import { GroupLabel, RowFrame, RowGroup, RowShell, RowText } from './rows'

const JUST_CHECKED_MS = 60_000

function LevelBadge({ level }: { level: 'ok' | 'warn' | 'error' }) {
  const { t } = useTranslation('settings')
  if (level === 'ok') {
    return (
      <Pill tone="success">
        <Icon icon={Tick02Icon} size={12} />
        {t('agents.health.statusOk')}
      </Pill>
    )
  }
  if (level === 'warn') {
    return (
      <Pill tone="warning">
        <Icon icon={Alert02Icon} size={12} />
        {t('agents.health.statusWarn')}
      </Pill>
    )
  }
  return (
    <span className="ui-ss-badge k-badge-error">
      <Icon icon={AlertCircleIcon} size={12} />
      {t('agents.health.statusError')}
    </span>
  )
}

function HealthFixAction({
  status,
  fix,
  surface,
}: {
  status: AgentStatus
  fix: AgentHealthFix
  surface: 'agent' | 'harness'
}) {
  const { api, hostId, request, useAgentsStore } = useHostScope()
  const { t } = useTranslation('settings')
  const [act, busy, error] = useAction()

  if (fix === 'sign-in') return null
  if (fix === 'open-harness' && surface === 'harness') return null

  const label =
    fix === 'open-harness'
      ? t('agents.health.fix.openHarness')
      : fix === 'open-proxy'
        ? t('agents.health.fix.openProxy')
        : fix === 'choose-binary'
          ? t('agents.health.fix.chooseBinary')
          : fix === 'install'
            ? t('agents.health.fix.install')
            : fix === 'update-cli'
              ? t('agents.health.fix.updateCli')
              : fix === 'update-sdk'
                ? t('agents.health.fix.updateSdk')
                : fix === 'reinstall-sdk'
                  ? t('agents.health.fix.reinstallSdk')
                  : t('agents.health.fix.retry')

  const onClick = () => {
    switch (fix) {
      case 'open-harness':
        openHarnessSettings(status.harnessId)
        break
      case 'open-proxy':
        openSettingsRow('advanced', null, 'proxy')
        break
      case 'choose-binary':
        act(() => api.dialogs.chooseAgentBinary(status.harnessId))
        break
      case 'install':
        void openInstall(status.harnessId, hostId)
        break
      case 'update-cli':
        if (isWorkspace) {
          void requestFleetHarnessUpdates([{ hostId, agentId: status.id }])
        } else {
          void useAgentsStore.getState().updateCli(status.harnessId)
        }
        break
      case 'update-sdk':
        void useAgentsStore.getState().update(status.harnessId)
        break
      case 'reinstall-sdk':
        act(() => request('agents.reinstall', { agentId: status.harnessId }))
        break
      case 'retry':
        act(() => request('agents.retry', { agentId: status.id }))
        break
    }
  }

  return (
    <>
      <ControlError error={error} />
      <SetButton size="sm" variant="ghost" loading={busy} onClick={onClick}>
        {label}
      </SetButton>
    </>
  )
}

function HealthItemRow({
  status,
  item,
  surface,
}: {
  status: AgentStatus
  item: AgentHealthItem
  surface: 'agent' | 'harness'
}) {
  const { t } = useTranslation('settings')
  const dotTone = item.level === 'ok' ? 'ok' : item.level === 'warn' ? 'new' : 'bad'
  const label = t(`agents.health.items.${item.id}`)
  const fix = item.meta?.fix
  return (
    <RowFrame
      text={
        <RowText
          name={
            <span className="k-end">
              <span aria-hidden className="k-dot" data-tone={dotTone} />
              <span>{label}</span>
            </span>
          }
          description={
            <>
              <span className={item.level === 'error' ? 'k-danger' : undefined} data-selectable="">
                <WithCode text={item.summary} />
              </span>
              {item.detail && (
                <>
                  <br />
                  <span className="k-muted k-break" data-selectable="">
                    <WithCode text={item.detail} />
                  </span>
                </>
              )}
              {item.action && (
                <>
                  <br />
                  <span className="k-muted" data-selectable="">
                    {item.action}
                  </span>
                </>
              )}
            </>
          }
        />
      }
    >
      {fix && <HealthFixAction status={status} fix={fix} surface={surface} />}
    </RowFrame>
  )
}

/** Accessible one-click health check section for an agent or harness settings page. */
export function AgentHealthGroup({
  status,
  surface,
}: {
  status: AgentStatus
  surface: 'agent' | 'harness'
}) {
  const { hostId, useAgentsStore, useSettingsStore } = useHostScope()
  const { t } = useTranslation('settings')
  const details = useAgentsStore((s) => s.details[status.id])
  const settings = useSettingsStore((s) => s.settings)
  const options = useAgentOptionsStore((s) => optionsOn(s, hostId)[status.id])
  const loadedOptions = useAgentOptionsStore((s) => optionsLoaded(s, hostId))
  const now = useNow()

  const [checking, setChecking] = useState(false)
  const [checkedFor, setCheckedFor] = useState<string | null>(null)
  const [runError, setRunError] = useState<string | null>(null)

  const { providers, config } = useAgentProviderConfig(hostId, status.id)
  const health = resolveAgentHealth({
    sources: modelSources(status, config, providers),
    status,
    details,
    options,
    settings,
    now,
    t,
  })

  const expanded = checkedFor === status.id || health.overall !== 'ok'
  const checkedAt = health.checkedAt
  const timeText =
    checkedAt !== null
      ? now - checkedAt < JUST_CHECKED_MS
        ? t('agents.health.checkedJustNow')
        : t('agents.health.checkedAgo', { ago: mediumAgo(checkedAt, now) })
      : null

  const runHealthCheck = async (): Promise<void> => {
    if (checking) return
    setChecking(true)
    setRunError(null)
    try {
      await useAgentsStore.getState().check(status.id)
      await useAgentsStore.getState().loadDetails(status.id)
      if (hostId !== null && !loadedOptions) {
        await readHostAgentOptions(hostId).catch(() => {})
      }
      setCheckedFor(status.id)
    } catch (error) {
      setRunError(errorMessage(error))
      setCheckedFor(status.id)
    } finally {
      setChecking(false)
    }
  }

  const reportText = () =>
    formatHealthReport(status, health, (id) => t(`agents.health.items.${id}`))

  return (
    <section
      className="k-group"
      aria-label={t('agents.health.group')}
      aria-busy={checking || undefined}
    >
      <GroupLabel
        group={{
          id: 'health',
          label: t('agents.health.group'),
          actions: (
            <>
              {(expanded || health.fromHost) && <LevelBadge level={health.overall} />}
              {timeText && <span className="k-muted k-head-meta">{timeText}</span>}
              {expanded && <CopyAction text={reportText} label={t('agents.health.copy')} />}
            </>
          ),
        }}
      />
      <div aria-live="polite">
        <RowGroup>
          <RowFrame
            text={
              <RowText
                name={t('agents.health.title')}
                description={
                  expanded ? t('agents.health.description') : t('agents.health.notChecked')
                }
              />
            }
          >
            <SetButton
              loading={checking}
              icon={<Icon icon={RefreshIcon} size={14} />}
              onClick={() => void runHealthCheck()}
            >
              {checking ? t('agents.health.checking') : t('agents.health.button')}
            </SetButton>
          </RowFrame>
          {runError && (
            <RowShell>
              <p role="alert" className="k-error" data-wrap="" data-selectable="">
                {runError}
              </p>
            </RowShell>
          )}
          {expanded &&
            health.checks.map((item) => (
              <HealthItemRow key={item.id} status={status} item={item} surface={surface} />
            ))}
          {expanded && health.recentError && (
            <RowFrame
              text={
                <RowText
                  name={t('agents.health.recentError')}
                  description={
                    <span className="k-danger k-break" data-selectable="">
                      <WithCode text={health.recentError} />
                    </span>
                  }
                />
              }
            >
              {status.state === 'failed' && (
                <HealthFixAction status={status} fix="retry" surface={surface} />
              )}
            </RowFrame>
          )}
        </RowGroup>
      </div>
    </section>
  )
}
