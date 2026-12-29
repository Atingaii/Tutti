import { useMemo } from 'react'
import { useShallow } from 'zustand/react/shallow'
import type { AgentInboxItem } from '@shared/agent-inbox'
import { isRoomBotId } from '@shared/bot-rooms'
import { isAgentInboxDeferred } from '@shared/home-inbox'
import { useAgentInboxStore } from '@renderer/stores/agent-inbox'
import { useSessionsStore } from '@renderer/stores/sessions'

export function inboxGroup(message: AgentInboxItem, now: number) {
  if (message.status !== 'open' || isAgentInboxDeferred(message, now)) return 'seen'
  if (message.kind === 'hand_off') return 'waiting'
  return message.unread ? 'news' : 'seen'
}

// An archived session can be evicted from the session list. Its summary stays actionable
// and carries the archive state for older reports from the same conversation.
export function useInboxMessages() {
  const messages = useAgentInboxStore((s) => s.byId)
  const items = useMemo(() => Object.values(messages), [messages])
  const archived = useSessionsStore(
    useShallow((s) => {
      const ids = new Set<string>()
      for (const m of items) {
        const session = s.byId[m.sessionId]
        if (session ? session.archivedAt != null : m.sessionArchived) ids.add(m.sessionId)
      }
      return ids
    }),
  )
  return useMemo(() => {
    const visible = items.filter(
      (m) => !isRoomBotId(m.botId) && (m.autoArchiveSummary || !archived.has(m.sessionId)),
    )
    return visible.length === items.length
      ? messages
      : Object.fromEntries(visible.map((m) => [m.id, m]))
  }, [items, messages, archived])
}
