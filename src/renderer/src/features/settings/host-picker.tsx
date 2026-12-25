import { ArrowDown01Icon, ComputerIcon, ServerStack02Icon } from '@hugeicons/core-free-icons'
import { useTranslation } from 'react-i18next'
import { Dropdown, Icon } from '@renderer/components/affect/app-shell'
import { isWorkspace } from '@renderer/lib/platform'
import { useWebHostStore } from '@renderer/stores/web-host'
import { isAway, useHostsStore, useLocalHostLabel, useOtherHosts } from '@renderer/stores/hosts'
import { openHostSettings } from './host-sections'

/**
 * The host whose sections the list's lower part shows: this computer or another host it connects
 * to. One away cannot be reached, so it is listed but cannot be chosen.
 */
export function HostPicker({ hostId }: { hostId: string | null }) {
  const { t } = useTranslation('settings')
  const hosts = useOtherHosts()
  const self = useHostsStore((s) => s.status?.self.name ?? null)
  const primary = useWebHostStore((s) => s.host?.connection.state)
  const selfLabel = self ? t('hostPicker.self', { name: self }) : t('hostPicker.selfUnnamed')
  const selfTriggerLabel = useLocalHostLabel(t('hostPicker.selfUnnamed'))
  const chosen = hostId === null ? null : hosts.find((host) => host.id === hostId)
  const target = hostId === null ? selfTriggerLabel : (chosen?.name ?? t('hostPicker.removed'))
  const connecting =
    isWorkspace && (hostId === null ? primary : chosen?.connection.state) === 'connecting'
  const awayLabel = (state?: string) =>
    state === 'connecting' ? t('hosts.state.connecting') : t('hostPicker.offline')
  return (
    <div className="tutti-settings__scope" data-workspace={isWorkspace || undefined}>
      <span className="ui-as-side__label">{t('hostPicker.label')}</span>
      <Dropdown
        items={[
          {
            label: isWorkspace ? selfTriggerLabel : selfLabel,
            disabled: isWorkspace && primary !== 'online',
            description: isWorkspace && primary !== 'online' ? awayLabel(primary) : undefined,
            checked: hostId === null,
            onSelect: () => openHostSettings(null),
          },
          ...hosts.map((host) => {
            const away = isWorkspace ? host.connection?.state !== 'online' : isAway(host.connection)
            return {
              label: host.name,
              description: away ? awayLabel(host.connection.state) : undefined,
              checked: host.id === hostId,
              disabled: away,
              onSelect: () => openHostSettings(host.id),
            }
          }),
        ]}
        trigger={({ open, toggle }) => (
          <button
            type="button"
            className="ui-ss-select k-select"
            aria-label={
              isWorkspace ? t('hostPicker.target', { name: target }) : t('hostPicker.label')
            }
            aria-haspopup="menu"
            aria-expanded={open}
            onClick={toggle}
          >
            <span className="k-select__lead">
              <Icon icon={hostId === null ? ComputerIcon : ServerStack02Icon} size={14} />
            </span>
            <span className="k-select__value" role="status">
              {connecting ? t('hostPicker.connecting', { name: target }) : target}
            </span>
            <Icon icon={ArrowDown01Icon} size={14} />
          </button>
        )}
      />
    </div>
  )
}
