import { useState } from 'react'
import { useTranslation } from 'react-i18next'
import { Dropdown } from '@renderer/components/affect/app-shell'
import { toast } from '@renderer/components/ui/toast'
import { useProfile } from '@renderer/stores/account-preferences'
import { useHostScope } from '@renderer/stores/host-scope'
import { useHostProviders, useProvidersActions } from '@renderer/stores/providers'
import { refreshSshVault, useHostSshState } from '@renderer/stores/ssh-vault'
import { accountHosts } from '@renderer/web/workspace/account-sync'
import { ControlError, SetButton } from './controls'

interface Source {
  id: string | null
  name: string
}
interface Template {
  label: string
  copy(): Promise<void>
}

function CopyMenu({ source, items }: { source: Source; items: Template[] }) {
  const { t } = useTranslation('settings')
  const [busy, setBusy] = useState(false)
  const [failed, setFailed] = useState(false)
  const { hostId } = useHostScope()
  const profile = useProfile((s) => s.profile)
  const copy = async (item: Template) => {
    setBusy(true)
    setFailed(false)
    try {
      if (
        !profile ||
        profile !== useProfile.getState().profile ||
        ![source.id, hostId].every((id) =>
          accountHosts(profile).some((host) => host.online && host.id === id),
        )
      ) {
        setFailed(true)
        return
      }
      await item.copy()
      toast(t('accountScope.copied'))
    } catch {
      setFailed(true)
    } finally {
      setBusy(false)
    }
  }
  if (!items.length && !failed) return null
  return (
    <div className="mt-2">
      <Dropdown
        items={items.map((item) => ({ label: item.label, onSelect: () => void copy(item) }))}
        trigger={({ toggle }) => (
          <SetButton disabled={busy} onClick={toggle}>
            {t('accountScope.copy', { name: source.name })}
          </SetButton>
        )}
      />
      {failed && <ControlError error={t('accountScope.copyFailed')} />}
    </div>
  )
}

function portableEndpoint(value: string) {
  try {
    const url = new URL(value)
    return (
      url.protocol === 'https:' &&
      !url.username &&
      !url.password &&
      !url.search &&
      !url.hash &&
      !['localhost', '[::1]', '0.0.0.0'].includes(url.hostname) &&
      !url.hostname.startsWith('127.')
    )
  } catch {
    return false
  }
}

export function ProviderTemplates({ source }: { source: Source }) {
  const { hostId } = useHostScope()
  const { createProvider } = useProvidersActions()
  const target = useHostProviders(hostId)
  const { providers } = useHostProviders(source.id)
  if (!target.loaded) return null
  return (
    <CopyMenu
      source={source}
      items={providers.flatMap((provider) => {
        const { name, endpoints, models, authKind } = provider
        if (
          provider.isLocal ||
          provider.kind === 'plugin' ||
          !Object.values(endpoints).every(portableEndpoint) ||
          target.providers.some((p) => p.name === name || p.id === provider.id)
        )
          return []
        return [
          {
            label: name,
            copy: async () => {
              await createProvider({ name, endpoints, models, authKind })
            },
          },
        ]
      })}
    />
  )
}

export function ServerTemplates({ source }: { source: Source }) {
  const scope = useHostScope()
  const target = useHostSshState(scope.hostId).snapshot
  const from = useHostSshState(source.id).snapshot
  if (!target || !from) return null
  return (
    <CopyMenu
      source={source}
      items={from.servers.flatMap((server) => {
        const { alias, host, port, username, groups, tier } = server
        if (
          server.deletedAt ||
          server.jumpServerId ||
          /^(localhost|127\.|::1|\[::1\]|0\.0\.0\.0)/i.test(host) ||
          target.servers.some(
            (s) =>
              s.alias === alias || (s.host === host && s.port === port && s.username === username),
          )
        )
          return []
        return [
          {
            label: alias,
            copy: async () => {
              await scope.api.sshVault.upsertServer({ alias, host, port, username, groups, tier })
              await refreshSshVault(scope)
            },
          },
        ]
      })}
    />
  )
}
