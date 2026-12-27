import { useTranslation } from 'react-i18next'
import type { AgentStatus } from '@shared/agent-host'
import { useModelsWithheld } from '@renderer/features/agents/use-models-withheld'
import { openHostSettingsRow } from '@renderer/features/settings/host-sections'
import { cn } from '@renderer/lib/utils'

/**
 * Says that the agent left out whole vendors for where it connects from, with a button to the
 * proxy it connects through.
 */
export function ModelsWithheld({
  hostId,
  status,
  onLeave,
  className,
}: {
  hostId: string | null
  status: AgentStatus
  onLeave?: () => void
  className?: string
}) {
  const { t } = useTranslation('composer')
  if (!useModelsWithheld(hostId, status)) return null
  return (
    <div className={cn('flex items-center gap-2.5 text-muted-foreground', className)}>
      <span
        className="min-w-0 flex-1 truncate text-left"
        title={t('agentPicker.withheld.hint', { agent: status.harnessName })}
      >
        {t('agentPicker.withheld.text')}
      </span>
      <button
        type="button"
        className="shrink-0 cursor-pointer text-foreground hover:underline"
        onClick={() => {
          onLeave?.()
          openHostSettingsRow(hostId, 'agents', status.id, 'proxy')
        }}
      >
        {t('agentPicker.withheld.open')}
      </button>
    </div>
  )
}
