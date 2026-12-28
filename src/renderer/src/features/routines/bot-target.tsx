import { useTranslation } from 'react-i18next'
import { ArrowDown01Icon } from '@hugeicons/core-free-icons'
import { botRoutineWorkspaces, botRoutineWorkspaceValue } from '@shared/bot-routine-workspace'
import type { BotView } from '@shared/bots'
import { Icon } from '@renderer/components/affect/app-shell'
import {
  DropdownMenu,
  DropdownMenuContent,
  DropdownMenuRadioGroup,
  DropdownMenuRadioItem,
  DropdownMenuTrigger,
} from '@renderer/components/ui/dropdown-menu'
import { onHost } from '@renderer/lib/host-paths'
import { useProjectsStore } from '@renderer/stores/projects'
import { Row } from './kit'

export default function BotTarget({
  bot,
  hostId,
  projectPath,
  chosen,
  unavailable,
  onProject,
}: {
  bot: BotView | null
  hostId: string | null
  projectPath: string | null
  chosen: boolean
  unavailable: boolean
  onProject: (path: string | null) => void
}) {
  const { t } = useTranslation('routines')
  const projects = useProjectsStore((s) => s.projects)
  const path = botRoutineWorkspaceValue(projectPath)
  const choices = bot ? botRoutineWorkspaces(bot, projects, hostId, null) : []
  // Keep the order stable while moving between choices, including a previously
  // saved subfolder of a grant that is not itself a sidebar project.
  if (path && !unavailable && !choices.some((choice) => choice.path === path))
    choices.push({ path, name: path })
  const selected = choices.find((choice) => choice.path === path)
  const unique =
    selected && !choices.some((choice) => choice !== selected && choice.name === selected.name)
  const workspace = t('routine.botWorkspace')
  const label = path
    ? unique
      ? selected.name
      : path
    : chosen
      ? workspace
      : t('routine.chooseTarget')
  const note = !bot
    ? t('page.botUnavailable')
    : unavailable
      ? t('routine.botTargetUnavailable')
      : t('routine.botTargetHint', { name: bot.name })
  return (
    <Row
      title={t('routine.botTarget')}
      note={
        unavailable ? (
          <span role="status" className="text-danger">
            {note}
          </span>
        ) : (
          note
        )
      }
    >
      <DropdownMenu>
        <DropdownMenuTrigger
          className="ui-ss-select ui-spf-lang k-select k-routine__target"
          aria-label={t('routine.botTarget')}
          title={path || label}
          disabled={!bot}
        >
          <span>{label}</span>
          <Icon icon={ArrowDown01Icon} size={14} />
        </DropdownMenuTrigger>
        <DropdownMenuContent align="end" className="max-w-[min(24rem,var(--available-width))]">
          <DropdownMenuRadioGroup
            value={chosen && !unavailable ? path : null}
            onValueChange={(value: string) => onProject(value ? onHost(hostId, value) : null)}
          >
            <DropdownMenuRadioItem value="" closeOnClick>
              {workspace}
            </DropdownMenuRadioItem>
            {choices.map((choice) => (
              <DropdownMenuRadioItem key={choice.path} value={choice.path} closeOnClick>
                <span className="min-w-0 wrap-anywhere">
                  <span className="block">{choice.name}</span>
                  {choice.name !== choice.path && (
                    <span className="block text-small text-secondary">{choice.path}</span>
                  )}
                </span>
              </DropdownMenuRadioItem>
            ))}
          </DropdownMenuRadioGroup>
        </DropdownMenuContent>
      </DropdownMenu>
    </Row>
  )
}
