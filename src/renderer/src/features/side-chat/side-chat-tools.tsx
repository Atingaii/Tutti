import {
  ArrowExpand01Icon,
  Clock01Icon,
  Delete02Icon,
  Download04Icon,
  MessageAdd01Icon,
} from '@hugeicons/core-free-icons'
import { useTranslation } from 'react-i18next'
import type { SideChatView } from '@shared/thread'
import {
  DropdownMenu,
  DropdownMenuContent,
  DropdownMenuItem,
  DropdownMenuTrigger,
} from '@renderer/components/ui/dropdown-menu'
import { PaneIcon, PanelButton } from '@renderer/features/shell/panel-button'
import { host, errorMessage } from '@renderer/lib/host'
import { useSessionsStore } from '@renderer/stores/sessions'
import { showSideChat } from '@renderer/stores/side-chat'
import { exportSideChat } from './export-side-chat'

export function SideChatTools({
  sessionId,
  side,
  floating,
  busy,
  clear,
  onError,
}: {
  sessionId: string
  side: SideChatView | null
  floating: boolean
  busy: boolean
  clear(): void
  onError(reason: string): void
}) {
  const { t } = useTranslation('session')
  const summary = useSessionsStore((s) => s.byId[sessionId])
  const chat = side?.chat
  const empty = !side?.entries.length
  const open = (chatId?: string) => {
    void host('sessions.sideOpen', { sessionId, chatId }).catch((reason: unknown) =>
      onError(errorMessage(reason)),
    )
  }
  return (
    <>
      {chat && (
        <>
          <PanelButton label={t('sideChat.new')} disabled={busy || empty} onClick={() => open()}>
            <PaneIcon icon={MessageAdd01Icon} />
          </PanelButton>
          <DropdownMenu>
            <DropdownMenuTrigger
              disabled={busy || !chat.others.length}
              render={
                <button
                  type="button"
                  className="kp-tool"
                  aria-label={t('sideChat.history')}
                  title={t('sideChat.history')}
                />
              }
            >
              <PaneIcon icon={Clock01Icon} />
            </DropdownMenuTrigger>
            <DropdownMenuContent align="end" className="max-w-xs">
              {chat.others.map(({ id, title }) => (
                <DropdownMenuItem key={id} onClick={() => open(id)}>
                  <span className="truncate">{title || t('sideChat.new')}</span>
                </DropdownMenuItem>
              ))}
            </DropdownMenuContent>
          </DropdownMenu>
        </>
      )}
      <PanelButton
        label={t('sideChat.export')}
        disabled={empty || !summary}
        onClick={() => {
          if (summary) exportSideChat(summary, chat?.id)
        }}
      >
        <PaneIcon icon={Download04Icon} />
      </PanelButton>
      <PanelButton
        label={t('sideChat.clear')}
        disabled={empty && !side?.queue?.length}
        onClick={clear}
      >
        <PaneIcon icon={Delete02Icon} />
      </PanelButton>
      {chat && !floating && (
        <PanelButton label={t('sideChat.float')} onClick={() => showSideChat(sessionId, 'window')}>
          <PaneIcon icon={ArrowExpand01Icon} />
        </PanelButton>
      )}
    </>
  )
}
