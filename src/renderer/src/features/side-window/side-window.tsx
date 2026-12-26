import {
  ArrowReloadHorizontalIcon,
  Cancel01Icon,
  SidebarRightIcon,
} from '@hugeicons/core-free-icons'
import { useTranslation } from 'react-i18next'
import { emitAppEvent } from '@renderer/app/events'
import { PaneIcon, PanelButton } from '@renderer/features/shell/panel-button'
import SideChatPane from '@renderer/features/side-chat/side-chat-rail'
import { showSideChat } from '@renderer/stores/side-chat'
import { EDGES, useSideFrame } from './use-side-frame'
import './side-window.css'

export default function SideWindow({ sessionId }: { sessionId: string }) {
  const { t } = useTranslation('session')
  const { frame, onMoveStart, onResizeStart, onReset } = useSideFrame()
  const close = () => {
    showSideChat(sessionId, 'closed')
    emitAppEvent({ kind: 'focus-composer' })
  }
  return (
    <div className="ks-side-area">
      <section
        ref={frame}
        role="dialog"
        aria-label={t('sideChat.title')}
        className="ks-side-window app-region-no-drag"
      >
        <SideChatPane
          sessionId={sessionId}
          bar={(tools, note) => (
            <div
              className="ks-side__head"
              onPointerDown={onMoveStart}
              onDoubleClick={(event) => {
                if (!(event.target instanceof Element && event.target.closest('button'))) onReset()
              }}
            >
              <span className="ks-side__title" title={note}>
                {t('sideChat.title')}
              </span>
              {tools}
              <PanelButton label={t('sideChat.reset')} onClick={onReset}>
                <PaneIcon icon={ArrowReloadHorizontalIcon} />
              </PanelButton>
              <PanelButton
                label={t('sideChat.dock')}
                onClick={() => showSideChat(sessionId, 'rail')}
              >
                <PaneIcon icon={SidebarRightIcon} />
              </PanelButton>
              <PanelButton label={t('sideChat.close')} onClick={close}>
                <PaneIcon icon={Cancel01Icon} />
              </PanelButton>
            </div>
          )}
        />
        {EDGES.map((edge) => (
          <div
            key={edge}
            className="ks-side__edge"
            data-edge={edge}
            aria-hidden
            onPointerDown={(event) => onResizeStart(event, edge)}
          />
        ))}
      </section>
    </div>
  )
}
