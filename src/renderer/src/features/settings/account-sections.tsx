import { accountCategory, personal, type Category } from './account-categories'
import { useState, type ReactNode } from 'react'
import { useTranslation } from 'react-i18next'
import { Skeleton } from '@renderer/components/ui/skeleton'
import { isWorkspace } from '@renderer/lib/platform'
import { AgentMarkHost } from '@renderer/components/agents/agent-mark-host'
import { savePreferences, useProfile } from '@renderer/stores/account-preferences'
import {
  hostScope,
  hostScopeOpened,
  HostScopeContext,
  LOCAL_SCOPE,
  useHostScope,
  useSettingsHostStore,
} from '@renderer/stores/host-scope'
import { useHostsStore, useLocalHostLabel } from '@renderer/stores/hosts'
import { useWebHostStore } from '@renderer/stores/web-host'
import { accountHosts } from '@renderer/web/workspace/account-sync'
import { ProviderTemplates, ServerTemplates } from './account-templates'
import { ControlError, SetButton, SettingSelect, SettingSwitch } from './controls'
import { openHostSettings } from './host-sections'
import type { SectionDef } from './model'
import { useProvidersSection } from './providers/providers-section'
import { PageHeader, RowLine, RowText, SectionBody } from './rows'
import {
  useArchivedSection,
  useArtifactsSection,
  useSharingSection,
  useTerminalSection,
  useUsageSection,
} from './section-defs'
import { useSshServersSection } from './ssh-servers/ssh-servers-section'

function MachineBody({ section }: { section: SectionDef }) {
  const keys: readonly string[] = accountCategory(section.id) ? personal[section.id] : []
  const rows = section.rows
    .filter((row) => !keys.includes(row.id))
    .map((row) =>
      row.id === 'shell' && row.group ? { ...row, group: { ...row.group, unlabeled: true } } : row,
    )
  return (
    <>
      <SectionBody section={{ ...section, rows }} />
      {section.footer}
    </>
  )
}
function Providers({ heading }: { heading?: ReactNode }) {
  const section = useProvidersSection()
  return (
    <>
      {heading && (
        <div className="flex flex-wrap items-center justify-between gap-2">
          {heading}
          {section.addButton}
        </div>
      )}
      <MachineBody section={section} />
    </>
  )
}
function Servers() {
  return <MachineBody section={useSshServersSection()} />
}
function Archive() {
  return <MachineBody section={useArchivedSection()} />
}
function Sharing() {
  return <MachineBody section={useSharingSection()} />
}
function Artifacts() {
  return <MachineBody section={useArtifactsSection()} />
}
function Terminal() {
  return <MachineBody section={useTerminalSection()} />
}
function Usage() {
  return <MachineBody section={useUsageSection()} />
}
const sections = {
  providers: Providers,
  'ssh-servers': Servers,
  archived: Archive,
  sharing: Sharing,
  artifacts: Artifacts,
  terminal: Terminal,
  usage: Usage,
}

function MachineSettings({ category, heading }: { category: Category; heading?: ReactNode }) {
  const { t } = useTranslation('settings')
  const scope = useHostScope()
  const loaded = scope.useSettingsStore((s) => s.loaded)
  const failed = scope.useSettingsStore((s) => s.readFailed)
  if ((!loaded || failed) && scope.hostId !== null)
    return (
      <>
        {heading}
        {failed ? (
          <div className="flex items-center justify-between">
            {t('hostPicker.failed')}
            <SetButton onClick={() => hostScopeOpened(scope.hostId!)}>
              {t('hostPicker.retry')}
            </SetButton>
          </div>
        ) : (
          <Skeleton className="h-12" />
        )}
      </>
    )
  const Section = sections[category]
  return <Section heading={heading} />
}

export function AccountSections({ page, category }: { page: SectionDef; category: Category }) {
  const { t } = useTranslation('settings')
  const profile = useProfile((s) => s.profile)
  const incomplete = useProfile((s) => s.incomplete)
  const self = useLocalHostLabel(t('hostPicker.selfUnnamed'))
  useHostsStore((s) => s.status)
  useWebHostStore((s) => s.host?.connection.state)
  const connected = profile ? accountHosts(profile) : []
  const machines = isWorkspace ? connected : [{ id: null, name: self, online: true }, ...connected]
  const chosen = useSettingsHostStore((s) => s.hostId)
  const selected =
    machines.find((m) => m.id === chosen) ?? machines.find((m) => m.online) ?? machines[0]
  const pickUsage = category === 'usage' && selected
  const shown = pickUsage ? [selected] : machines
  const keys: readonly string[] = personal[category]
  const local = page.rows.filter((row) => keys.includes(row.id))
  return (
    <section>
      <PageHeader title={page.title}>{t(`accountScope.${category}`)}</PageHeader>
      {incomplete && <ControlError error={t('accountScope.pending')} />}
      {local.length > 0 && (
        <HostScopeContext.Provider value={LOCAL_SCOPE}>
          <SectionBody section={{ ...page, rows: local }} />
        </HostScopeContext.Provider>
      )}
      {machines.length === 0 && <p className="text-muted-foreground">{t('accountScope.empty')}</p>}
      {pickUsage && (
        <div className="mt-6 flex min-w-0 flex-wrap items-center gap-2 border-t pt-4">
          <SettingSelect
            label={t('hostPicker.label')}
            align="start"
            value={selected.id ?? ''}
            options={machines.map((m) => ({
              value: m.id ?? '',
              label: m.name || self,
              hint: m.online ? t('accountScope.online') : t('hostPicker.offline'),
            }))}
            onChange={(id) => openHostSettings(id || null)}
          />
          <span className="text-xs text-muted-foreground">
            {selected.online ? t('accountScope.online') : t('hostPicker.unavailable')}
          </span>
        </div>
      )}
      {shown.map(({ id, name, online }) => {
        const providerHeader = isWorkspace && category === 'providers' && online
        const heading = !pickUsage && (
          <h3 className="flex min-w-0 items-center gap-2 text-base font-semibold">
            <span className="truncate">{name || self}</span>
            <span className="shrink-0 text-xs font-normal text-muted-foreground">
              {online ? t('accountScope.online') : t('hostPicker.offline')}
            </span>
          </h3>
        )
        // Item pages live outside the list. Pin their origin before a nested action navigates.
        const select = () => {
          if (useSettingsHostStore.getState().hostId !== id)
            useSettingsHostStore.setState({ hostId: id })
        }
        return (
          <section
            key={id ?? ''}
            className={pickUsage ? 'min-w-0' : 'mt-6 min-w-0 border-t pt-4'}
            onClickCapture={select}
            onFocusCapture={select}
          >
            {!providerHeader && heading}
            {online && (
              <HostScopeContext.Provider value={id === null ? LOCAL_SCOPE : hostScope(id)}>
                <AgentMarkHost.Provider value={id}>
                  {providerHeader && <MachineSettings category="providers" heading={heading} />}
                  {(isWorkspace || id !== null) &&
                    connected
                      .filter((other) => other.id !== id && other.online)
                      .map((other) =>
                        category === 'providers' ? (
                          <ProviderTemplates key={other.id ?? ''} source={other} />
                        ) : category === 'ssh-servers' ? (
                          <ServerTemplates key={other.id ?? ''} source={other} />
                        ) : null,
                      )}
                  {!providerHeader && <MachineSettings category={category} />}
                </AgentMarkHost.Provider>
              </HostScopeContext.Provider>
            )}
          </section>
        )
      })}
    </section>
  )
}

export function AccountMemorySwitch() {
  const { t } = useTranslation('settings')
  const enabled = useProfile((s) => s.profile?.preferences.syncMemory === true)
  const incomplete = useProfile((s) => s.incomplete)
  const [busy, setBusy] = useState(false)
  const [failed, setFailed] = useState(false)
  const change = async (next: boolean) => {
    setBusy(true)
    setFailed(false)
    try {
      await savePreferences({ syncMemory: next })
    } catch {
      setFailed(true)
    } finally {
      setBusy(false)
    }
  }
  return (
    <>
      <RowLine
        text={
          <RowText name={t('accountScope.memory')} description={t('accountScope.memoryDetail')} />
        }
      >
        <SettingSwitch
          label={t('accountScope.memory')}
          checked={enabled}
          disabled={busy}
          onChange={change}
        />
      </RowLine>
      {(failed || incomplete) && <ControlError error={t('accountScope.pending')} />}
    </>
  )
}
