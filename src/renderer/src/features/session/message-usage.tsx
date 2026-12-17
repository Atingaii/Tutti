import { isWeb } from '@renderer/lib/platform'
import { useState } from 'react'
import type { MouseEvent } from 'react'
import { ChartLineData01Icon, Copy01Icon } from '@hugeicons/core-free-icons'
import { useTranslation } from 'react-i18next'
import { create } from 'zustand'
import {
  DropdownMenu,
  DropdownMenuContent,
  DropdownMenuItem,
} from '@renderer/components/ui/dropdown-menu'
import { MenuGlyph } from '@renderer/features/shell/glyph'
import { copyOutlinePrompt } from './outline/copy-prompt'

type Selection = { sessionId: string; since: number }
export const useSelection = create<{ current: Selection | null }>(() => ({ current: null }))

export function showUsageSince(sessionId: string, since: number) {
  useSelection.setState({ current: { sessionId, since } })
}

export function useMessageUsageMenu(sessionId: string, entryId: string, since?: number) {
  const { t } = useTranslation('session')
  const [anchor, setAnchor] = useState<DOMRect | null>(null)
  const open = (event: MouseEvent) => {
    if (
      isWeb ||
      !since ||
      event.defaultPrevented ||
      entryId.startsWith('sending-') ||
      window.getSelection()?.toString() ||
      (event.target instanceof Element &&
        event.target.closest('a,button,input,textarea,[contenteditable=true]'))
    )
      return
    event.preventDefault()
    event.stopPropagation()
    setAnchor(new DOMRect(event.clientX, event.clientY))
  }
  return {
    open,
    menu:
      anchor && since ? (
        <DropdownMenu
          open
          onOpenChange={(next) => {
            if (!next) setAnchor(null)
          }}
        >
          <DropdownMenuContent
            anchor={{ getBoundingClientRect: () => anchor }}
            side="bottom"
            align="start"
          >
            <DropdownMenuItem
              onClick={() =>
                void copyOutlinePrompt(sessionId, entryId, t('thread.outline.copiedPrompt'))
              }
            >
              <MenuGlyph icon={Copy01Icon} />
              {t('thread.outline.copyPrompt')}
            </DropdownMenuItem>
            <DropdownMenuItem onClick={() => showUsageSince(sessionId, since)}>
              <MenuGlyph icon={ChartLineData01Icon} />
              {t('usageSince.action')}
            </DropdownMenuItem>
          </DropdownMenuContent>
        </DropdownMenu>
      ) : null,
  }
}
