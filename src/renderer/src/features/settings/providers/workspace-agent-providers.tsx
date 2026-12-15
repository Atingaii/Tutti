import { useMemo, useState } from 'react'
import { Add01Icon } from '@hugeicons/core-free-icons'
import { useTranslation } from 'react-i18next'
import type { AgentStatus } from '@shared/agent-host'
import {
  resolveProviderRoute,
  routeUpstreamProtocol,
  type AgentProvidersConfig,
  type AgentProviderSelectionInput,
} from '@shared/agent-providers'
import { modelSources } from '@renderer/features/agents/model-sources'
import type { ModelProvider } from '@shared/providers'
import { Icon } from '@renderer/components/affect/app-shell'
import { ProviderMark } from '@renderer/components/providers/provider-mark'
import { Checkbox } from '@renderer/components/ui/checkbox'
import { Dialog } from '@renderer/components/ui/dialog'
import { errorMessage } from '@renderer/lib/host'
import { setAgentProviderConfig } from '@renderer/stores/agent-providers'
import { useHostScope } from '@renderer/stores/host-scope'
import { ensureProtocolBridge } from '@renderer/stores/protocol-bridge'
import { ControlError, SetButton, SettingSelect } from '../controls'
import { RowFrame, RowText } from '../rows'
import {
  SettingsDialogBody,
  SettingsDialogContent,
  SettingsDialogFooter,
  SettingsDialogHeader,
  SettingsField,
} from '../settings-dialog'
import { formatNameList } from './helpers'

interface AgentLibrary {
  status: AgentStatus
  config: AgentProvidersConfig
  providers: ModelProvider[]
}

// Only edited providers have a draft. A null entry explicitly disconnects an existing binding.
export type ProviderDrafts = Map<string, string | null>

function availableModels(status: AgentStatus, provider: ModelProvider) {
  const models = provider.models.filter(
    (m) =>
      !m.missingUpstream &&
      resolveProviderRoute(status.harnessId, provider, null, m).kind !== 'unavailable',
  )
  const enabled = models.filter((m) => m.enabled)
  return enabled.length ? enabled : models
}

export function WorkspaceProviderPicker({
  status,
  providers,
  config,
  initial,
  onAdd,
  onClose,
}: AgentLibrary & {
  initial: ProviderDrafts
  onAdd: (drafts: ProviderDrafts) => void
  onClose: () => void
}) {
  const { t } = useTranslation(['settings', 'common'])
  const { hostId, request } = useHostScope()
  const [changes, setChanges] = useState(initial)
  const [saving, setSaving] = useState(false)
  const [error, setError] = useState<string | null>(null)
  const select = (id: string, model: string | null) =>
    setChanges((prev) => new Map(prev).set(id, model))
  const choices = useMemo(
    () =>
      providers
        .map((provider) => {
          const binding = config.bindings.find((b) => b.providerId === provider.id)
          const route = resolveProviderRoute(status.harnessId, provider, binding)
          const models = availableModels(status, provider)
          return { provider, binding, route, models }
        })
        .sort(
          (a, b) => Number(a.route.kind === 'unavailable') - Number(b.route.kind === 'unavailable'),
        ),
    [config.bindings, providers, status],
  ).map((choice) => {
    const draft = changes.get(choice.provider.id)
    const checked = draft === undefined ? !!choice.binding : draft !== null
    const model = draft || choice.binding?.mainModel || choice.models[0]?.id || ''
    return { ...choice, checked, model }
  })
  const save = async () => {
    setSaving(true)
    setError(null)
    try {
      // Preserve the host's other binding options and any provider absent from a partial list.
      const selections: AgentProviderSelectionInput[] = []
      for (const { providerId } of config.bindings) {
        const mainModel = changes.get(providerId)
        if (mainModel !== null) selections.push({ providerId, ...(mainModel ? { mainModel } : {}) })
      }
      for (const { provider, binding, checked, model } of choices) {
        if (!binding && checked)
          selections.push({ providerId: provider.id, ...(model ? { mainModel: model } : {}) })
      }
      const next = await request('agentProviders.setSelected', { agentId: status.id, selections })
      setAgentProviderConfig(hostId, status.id, next)
      if (choices.some((c) => c.checked && c.route.kind === 'convert')) ensureProtocolBridge(hostId)
      onClose()
    } catch (e) {
      setError(errorMessage(e))
      setSaving(false)
    }
  }
  return (
    <Dialog
      open
      onOpenChange={(open) => {
        if (!open && !saving) onClose()
      }}
    >
      <SettingsDialogContent>
        <SettingsDialogHeader title={t('agents.modelProviders.pickTitle', { name: status.name })}>
          {t('agents.modelProviders.emptyHintPick')}
        </SettingsDialogHeader>
        <SettingsDialogBody className="grid gap-2">
          {!providers.length && (
            <p className="ui-sg-hint">{t('agents.modelProviders.libraryEmpty')}</p>
          )}
          {choices.map(({ provider, route, models, checked, model }) => {
            const protocol = routeUpstreamProtocol(route)
            const disabled = route.kind === 'unavailable'
            const hint = disabled
              ? t(
                  route.availableProtocols.length
                    ? 'agents.modelProviders.incompatProtocol'
                    : 'agents.modelProviders.incompatNoEndpoint',
                  {
                    name: status.name,
                    needs: formatNameList(
                      route.supportedProtocols.map((p) => t(`providers.protocols.${p}`)),
                    ),
                    has: formatNameList(
                      route.availableProtocols.map((p) => t(`providers.protocols.${p}`)),
                    ),
                  },
                )
              : [
                  protocol && t(`providers.protocols.${protocol}`),
                  route.kind === 'convert' && t('agents.modelProviders.convertedBadge'),
                  t('agents.modelProviders.modelCount', { count: models.length }),
                ]
                  .filter(Boolean)
                  .join(' · ')
            return (
              <div
                key={provider.id}
                data-checked={checked || undefined}
                className="tutti-sd__choice"
              >
                <label className={disabled && !checked ? 'cursor-not-allowed!' : undefined}>
                  <Checkbox
                    checked={checked}
                    disabled={saving || (!checked && disabled)}
                    onCheckedChange={(next) => select(provider.id, next ? model : null)}
                  />
                  <ProviderMark
                    name={provider.name}
                    icon={provider.icon}
                    presetId={provider.presetId}
                    local={provider.isLocal}
                    size={22}
                  />
                  <span className="ui-sg-label">
                    <b>{provider.name}</b>
                    <small>{hint}</small>
                  </span>
                </label>
                {checked && !disabled && models.length > 0 && (
                  <div className="tutti-sd__choice-extra">
                    <SettingsField label={t('agents.modelProviders.mainModel')}>
                      <SettingSelect
                        fullWidth
                        disabled={saving}
                        label={t('agents.modelProviders.mainModel')}
                        value={model}
                        options={models.map((m) => ({ value: m.id, label: m.name || m.id }))}
                        onChange={(value) => select(provider.id, value)}
                      />
                    </SettingsField>
                  </div>
                )}
              </div>
            )
          })}
          <ControlError error={error} wrap />
        </SettingsDialogBody>
        <SettingsDialogFooter
          start={
            <SetButton
              disabled={saving}
              variant="ghost"
              icon={<Icon icon={Add01Icon} size={14} />}
              onClick={() => onAdd(changes)}
            >
              {t('agents.modelProviders.addNewProvider')}
            </SetButton>
          }
        >
          <SetButton variant="ghost" disabled={saving} onClick={onClose}>
            {t('common:actions.cancel')}
          </SetButton>
          <SetButton
            loading={saving}
            disabled={!changes.size}
            variant="primary"
            onClick={() => void save()}
          >
            {t('agents.modelProviders.save')}
          </SetButton>
        </SettingsDialogFooter>
      </SettingsDialogContent>
    </Dialog>
  )
}

export function WorkspaceProviderDefault({ status, providers, config }: AgentLibrary) {
  const { t } = useTranslation('settings')
  const { request, hostId } = useHostScope()
  const [saving, setSaving] = useState(false)
  const [error, setError] = useState<string | null>(null)
  const { choice, official } = modelSources(status, config, providers)
  const options = providers.flatMap((p) => {
    const binding = config.bindings.find((b) => b.providerId === p.id)
    if (!binding || resolveProviderRoute(status.harnessId, p, binding).kind === 'unavailable')
      return []
    const model =
      (choice?.kind === 'provider' && choice.providerId === p.id ? choice.model : null) ??
      binding.mainModel
    return [{ value: p.id, label: model ? p.name + ' · ' + model : p.name }]
  })
  if (!options.length) return null
  const change = async (id: string) => {
    setSaving(true)
    setError(null)
    try {
      const next = await request('agentProviders.setDefault', {
        agentId: status.id,
        choice: id ? { kind: 'provider', providerId: id } : { kind: 'official' },
      })
      setAgentProviderConfig(hostId, status.id, next)
    } catch (e) {
      setError(errorMessage(e))
    } finally {
      setSaving(false)
    }
  }
  return (
    <RowFrame
      text={
        <RowText
          name={t('agents.modelProviders.defaultLabel')}
          description={
            error ? <ControlError error={error} wrap /> : t('agents.modelProviders.defaultHint')
          }
        />
      }
    >
      <SettingSelect
        label={t('agents.modelProviders.defaultLabel')}
        value={choice?.kind === 'provider' ? choice.providerId : ''}
        placeholder={t('agents.modelProviders.pickButton')}
        options={
          official || choice?.kind === 'official'
            ? [{ value: '', label: t('agents.modelProviders.officialDefault') }, ...options]
            : options
        }
        disabled={saving}
        onChange={(v) => void change(v)}
      />
    </RowFrame>
  )
}
