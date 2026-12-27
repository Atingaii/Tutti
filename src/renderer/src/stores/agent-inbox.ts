// Multi-host Zustand store for non-blocking Agent inbox messages (`agentInbox.*`).
// Fetches open + done messages from the local host and every connected remote host,
// applies live `agentInbox.changed` events, and performs optimistic updates for actions.

import { create } from 'zustand'
import {
  AGENT_INBOX_DEFAULT_LATER_MS,
  defaultAgentInboxAnswerLabel,
  type AgentInboxAnswer,
  type AgentInboxItem,
} from '@shared/agent-inbox'
import {
  applyAgentInboxEvent,
  applyAgentInboxList,
  applyAgentInboxMarkAllRead,
  createEmptyAgentInboxState,
  removeAgentInboxHost,
  type AgentInboxChangedPayload,
  type AgentInboxStoreState,
} from '@shared/home-inbox'
import { errorMessage, hostAt, learnAgentInboxHost } from '@renderer/lib/host'
import { PendingSnapshots } from '@renderer/lib/pending-snapshots'

interface AgentInboxStore extends AgentInboxStoreState {
  /** Local host completed initial load (even if empty or unsupported). */
  loaded: boolean
  error: string | null
  load(hostId?: string | null): Promise<void>
  receive(event: AgentInboxChangedPayload, hostId: string | null): void
  hostClosed(hostId: string): void
  answer(id: string, answer: AgentInboxAnswer, label?: string): Promise<AgentInboxItem>
  markRead(id: string, unread?: boolean): Promise<void>
  markAllRead(): Promise<void>
  later(id: string, until?: number): Promise<AgentInboxItem>
  reopen(id: string): Promise<AgentInboxItem>
  archive(id: string): Promise<AgentInboxItem>
}

export const useAgentInboxStore = create<AgentInboxStore>()((set, get) => {
  const allRead = Symbol('allRead')
  const loads = new PendingSnapshots<string | null, string | symbol>()
  const settledEdits = new WeakMap<AgentInboxItem, AgentInboxItem>()
  const markedRead = new WeakSet<AgentInboxItem>()

  function receive(event: AgentInboxChangedPayload, hostId: string | null): void {
    const changed = event.allRead ? allRead : (event.removedId ?? event.item?.id)
    if (changed) loads.changed(hostId, changed)
    if (event.item) learnAgentInboxHost(event.item.id, hostId)
    set((state) => {
      if (event.removedId && state.hosts[event.removedId] !== hostId) return state
      if (event.allRead) {
        for (const [id, item] of Object.entries(state.byId)) {
          if (state.hosts[id] === hostId) markedRead.add(item)
        }
      }
      return applyAgentInboxEvent(state, hostId, event)
    })
  }

  async function change(
    id: string,
    edit: (item: AgentInboxItem) => AgentInboxItem,
    request: (hostId: string | null) => Promise<{ item: AgentInboxItem }>,
  ): Promise<AgentInboxItem> {
    const prev = get().byId[id]
    const hostId = get().hosts[id] ?? null
    const optimistic = prev && edit(prev)
    const ownsItem = () =>
      optimistic !== undefined && get().byId[id] === optimistic && get().hosts[id] === hostId
    const keepMarkedRead = (item: AgentInboxItem) =>
      optimistic && markedRead.has(optimistic) && item.unread ? { ...item, unread: false } : item
    if (optimistic) set((state) => applyAgentInboxEvent(state, hostId, { item: optimistic }))
    try {
      const { item } = await request(hostId)
      const next = keepMarkedRead(item)
      if (optimistic) settledEdits.set(optimistic, next)
      if (ownsItem()) receive({ item: next }, hostId)
      else learnAgentInboxHost(item.id, get().hosts[item.id] ?? null)
      return item
    } catch (error) {
      if (optimistic) {
        let item = prev
        // A later edit can still hold an earlier optimistic item as its rollback value.
        for (let settled = settledEdits.get(item); settled; settled = settledEdits.get(item)) {
          item = settled
        }
        item = keepMarkedRead(item)
        settledEdits.set(optimistic, item)
        if (ownsItem()) set((state) => applyAgentInboxEvent(state, hostId, { item }))
      }
      throw error
    }
  }

  return {
    ...createEmptyAgentInboxState(),
    loaded: false,
    error: null,

    async load(hostId = null) {
      const changed = loads.begin(hostId)
      try {
        const { items } = await hostAt(hostId, 'agentInbox.list', { status: 'all' })
        if (loads.finish(hostId, changed)) {
          set((state) => {
            const read = changed.has(allRead)
            const merged = items
              .filter((item) => !changed.has(item.id))
              .map((item) => (read && item.unread ? { ...item, unread: false } : item))
            for (const id of changed) {
              if (typeof id === 'string' && state.hosts[id] === hostId && state.byId[id]) {
                merged.push(state.byId[id])
              }
            }
            const next = applyAgentInboxList(state, hostId, merged)
            return hostId === null ? { ...next, loaded: true, error: null } : next
          })
        }
        for (const item of items) learnAgentInboxHost(item.id, get().hosts[item.id] ?? null)
      } catch (error) {
        // Older remote hosts may not expose `agentInbox.list`.
        if (loads.finish(hostId, changed) && hostId === null) {
          set({ loaded: true, error: errorMessage(error) })
        }
      }
    },

    receive,

    hostClosed(hostId) {
      loads.close(hostId)
      set((state) => removeAgentInboxHost(state, hostId))
    },

    answer(id, answer, label) {
      return change(
        id,
        (item) => {
          const at = Date.now()
          return {
            ...item,
            status: 'done',
            unread: false,
            laterAt: undefined,
            updatedAt: at,
            done: {
              answer,
              at,
              label: label?.trim() || defaultAgentInboxAnswerLabel(item, answer),
              ...(item.artifacts?.length ? { artifacts: item.artifacts } : {}),
            },
          }
        },
        (hostId) =>
          hostAt(hostId, 'agentInbox.answer', { id, answer, ...(label ? { label } : {}) }),
      )
    },

    async markRead(id, unread = false) {
      const prev = get().byId[id]
      if (!prev || prev.unread === unread) return
      try {
        await change(
          id,
          (item) => ({ ...item, unread }),
          (hostId) => hostAt(hostId, 'agentInbox.markRead', { id, unread }),
        )
      } catch {
        // A failed automatic read is silent.
      }
    },

    async markAllRead() {
      const { state: optimistic, affectedHosts } = applyAgentInboxMarkAllRead(get())
      if (affectedHosts.length === 0) return
      set(optimistic)
      const results = await Promise.allSettled(
        affectedHosts.map((hostId) => hostAt(hostId, 'agentInbox.markAllRead', {})),
      )
      const anyFailed = results.some((r) => r.status === 'rejected')
      if (anyFailed) {
        await Promise.allSettled(affectedHosts.map((hostId) => get().load(hostId)))
      }
    },

    later(id, until) {
      const targetUntil = until ?? Date.now() + AGENT_INBOX_DEFAULT_LATER_MS
      return change(
        id,
        (item) => ({ ...item, unread: false, laterAt: targetUntil, updatedAt: Date.now() }),
        (hostId) =>
          hostAt(hostId, 'agentInbox.later', { id, ...(until !== undefined ? { until } : {}) }),
      )
    },

    reopen(id) {
      return change(
        id,
        (item) => ({
          ...item,
          status: 'open',
          done: undefined,
          laterAt: undefined,
          updatedAt: Date.now(),
        }),
        (hostId) => hostAt(hostId, 'agentInbox.reopen', { id }),
      )
    },

    archive(id) {
      return change(
        id,
        (item) => {
          const at = Date.now()
          return {
            ...item,
            status: 'done',
            unread: false,
            laterAt: undefined,
            updatedAt: at,
            done: {
              answer: 'archive',
              at,
              label: 'Archived',
              outcome: 'Archived',
              ...(item.artifacts?.length ? { artifacts: item.artifacts } : {}),
            },
          }
        },
        (hostId) => hostAt(hostId, 'agentInbox.archive', { id }),
      )
    },
  }
})

/** A connection to another host opened: read its non-blocking inbox messages. */
export function agentInboxHostOpened(hostId: string): void {
  void useAgentInboxStore.getState().load(hostId)
}

/** The connection to another host ended: drop its cached inbox messages. */
export function agentInboxHostClosed(hostId: string): void {
  useAgentInboxStore.getState().hostClosed(hostId)
}
