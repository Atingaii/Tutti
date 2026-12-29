import { useShallow } from 'zustand/react/shallow'
import { useThreadsStore } from '@renderer/stores/threads'

interface HandoffIndex {
  all: string[]
  byMessage: Map<string, string[]>
}

// The ordering is stable across streamed patches. Only cache ids, never the receipt's status.
const indexes = new WeakMap<readonly string[], HandoffIndex>()

export function useHandoffs(sessionId: string | null | undefined, messageId?: string) {
  return useThreadsStore(
    useShallow((s) => {
      const state = sessionId ? s.replicas[sessionId]?.state : undefined
      if (!state) return []
      let index = indexes.get(state.order)
      if (!index) {
        index = { all: [], byMessage: new Map() }
        for (const id of state.order) {
          const row = state.byId[id]
          if (row?.kind !== 'bot_handoff') continue
          index.all.push(id)
          if (!row.messageId) continue
          const list = index.byMessage.get(row.messageId) ?? []
          list.push(id)
          index.byMessage.set(row.messageId, list)
        }
        indexes.set(state.order, index)
      }
      const ids = messageId === undefined ? index.all : index.byMessage.get(messageId)
      return (ids ?? []).flatMap((id) => {
        const row = state.byId[id]
        return row?.kind === 'bot_handoff' ? [row] : []
      })
    }),
  )
}
