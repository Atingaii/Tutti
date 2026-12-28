// Adapted from https://github.com/KettuAI/Kettu/blob/v0.1.112/src/renderer/src/features/session/composer/mention-hosts.tsx
import { useTranslation } from 'react-i18next'
import type { MentionableHostRow } from '@shared/host-mentions'
import { platformName } from '@shared/platform'
import { HostIcon } from '@renderer/features/settings/remote-parts'
import { cn } from '@renderer/lib/utils'
/** A single computer row inside the `@` mention popover (offline computers are greyed out and disabled). */
export function HostMentionItem({
  id,
  row,
  highlighted,
  onHighlight,
  onChoose,
}: {
  id: string
  row: MentionableHostRow
  highlighted: boolean
  onHighlight: () => void
  onChoose: (row: MentionableHostRow) => void
}) {
  const { t } = useTranslation('composer')
  const disabled = !row.selectable
  const tooltip = disabled
    ? row.disabledReason === 'unaddressable'
      ? t('mentions.computerUnaddressableTooltip', { name: row.name })
      : row.disabledReason === 'connecting'
        ? t('mentions.computerConnectingTooltip', { name: row.name })
        : t('mentions.computerOfflineTooltip', { name: row.name })
    : [
        row.name,
        row.hostName && row.hostName !== row.name ? row.hostName : null,
        platformName(row.platform),
      ]
        .filter(Boolean)
        .join(' · ')

  const badge = row.isCurrent
    ? t('delegation.current')
    : row.isLocal
      ? t('place.thisComputer')
      : null

  return (
    <div
      role="option"
      id={id}
      aria-selected={highlighted && !disabled}
      aria-disabled={disabled || undefined}
      data-highlighted={highlighted && !disabled ? '' : undefined}
      data-disabled={disabled ? '' : undefined}
      data-mention-host={row.key}
      onMouseDown={(event) => event.preventDefault()}
      onMouseMove={() => {
        if (!disabled) onHighlight()
      }}
      onClick={() => {
        if (!disabled) onChoose(row)
      }}
      title={tooltip}
      className={cn(
        'flex min-h-7.5 cursor-default items-center gap-2 rounded-md px-2 text-menu outline-none select-none',
        disabled && 'opacity-50',
      )}
    >
      <HostIcon platform={row.platform} className="size-3.75 shrink-0 text-icon" />
      <span className="flex min-w-0 flex-1 items-baseline gap-1.5 overflow-hidden whitespace-nowrap">
        <span className="min-w-0 truncate font-medium text-primary">{row.name}</span>
        {badge && (
          <span className="shrink-0 rounded bg-subtle px-1 py-0.5 text-caption leading-none text-tertiary">
            {badge}
          </span>
        )}
        {row.hostName && row.hostName !== row.name && (
          <span className="min-w-0 truncate text-hint text-tertiary">{row.hostName}</span>
        )}
      </span>
      <span className="ml-4 flex shrink-0 items-center gap-1.5">
        {row.status === 'online' ? (
          <span className="inline-flex shrink-0 items-center gap-1 text-caption text-success whitespace-nowrap">
            <span aria-hidden className="size-1.5 rounded-full bg-success" />
            <span>{t('crossHostDelegation.hostOnline')}</span>
          </span>
        ) : row.status === 'standby' ? (
          <span className="shrink-0 text-caption text-tertiary whitespace-nowrap">
            {t('mentions.computerStandby')}
          </span>
        ) : row.status === 'connecting' ? (
          <span className="shrink-0 text-caption text-tertiary whitespace-nowrap">
            {t('crossHostDelegation.hostConnecting')}
          </span>
        ) : (
          <span className="shrink-0 text-caption text-tertiary whitespace-nowrap">
            {t('mentions.sessionsOffline')}
          </span>
        )}
      </span>
    </div>
  )
}
