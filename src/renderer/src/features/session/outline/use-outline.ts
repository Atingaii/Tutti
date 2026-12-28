import { useCallback, useEffect, useMemo, useSyncExternalStore } from 'react'
import { useTranslation } from 'react-i18next'
import { useShallow } from 'zustand/react/shallow'
import {
  firstLine,
  isOutlinePrompt,
  outlineSender,
  outlineText,
  resolveOutlineTotalTurns,
} from '@shared/outline'
import type { ThreadState } from '@shared/thread'
import { errorMessage, host } from '@renderer/lib/host'
import { useSettingsStore } from '@renderer/stores/settings'
import { useThreadsStore } from '@renderer/stores/threads'
import {
  getCachedOutline,
  hasFreshOutline,
  outlineCacheEpoch,
  patchCachedOutlineTitles,
  runOutlineFetch,
  subscribeOutline,
  touchCachedOutline,
} from './outline-cache'

const EMPTY_IDS: string[] = []
const userIdsByOrder = new WeakMap<readonly string[], string[]>()

function userIdsOf(state: ThreadState | null | undefined): string[] {
  if (!state) return EMPTY_IDS
  let cached = userIdsByOrder.get(state.order)
  if (cached !== undefined) return cached
  const next: string[] = []
  for (const id of state.order) {
    const entry = state.byId[id]
    if (isOutlinePrompt(entry, true)) {
      next.push(id)
    }
  }
  cached = next.length > 0 ? next : EMPTY_IDS
  userIdsByOrder.set(state.order, cached)
  return cached
}

/** A row of the outline; `pos` is null for a message the host has not listed yet. */
export interface OutlineRow {
  offset?: number
  entryId: string
  pos: number | null
  /** The title, or the first line until it has one. */
  label: string
  titled: boolean
  /** The message's text as far as the outline reads it, which the filter matches. */
  text: string
  /** When it was sent, when known. */
  at: number | null
}

/**
 * The session's user messages: the host's list, which reaches pages not loaded yet, joined with
 * those the replica holds that it does not list yet, such as one just sent. Cached across session
 * switches so clicking back and forth does not re-query SQLite unless entries changed or the list
 * is explicitly opened.
 */
export function useOutline(sessionId: string): {
  rows: OutlineRow[]
  totalTurns: number | null
  /** For the list opening: lists again, and asks for the missing titles if the setting allows. */
  opened: () => void
  /** Refreshes the outline rows from local storage without triggering an LLM title request. */
  refresh: () => void
} {
  const { t } = useTranslation('session')
  const hasState = useThreadsStore((s) => s.replicas[sessionId]?.state !== undefined)
  const older = useThreadsStore((s) => s.replicas[sessionId]?.older ?? null)
  const gap = useThreadsStore((s) => s.replicas[sessionId]?.gap)
  // Subscribe only to user message IDs (cached per `state.order`) so non-user entries never
  // re-render the outline rail or re-run `ReadingTracker.setMessages`.
  const userIds = useThreadsStore(useShallow((s) => userIdsOf(s.replicas[sessionId]?.state)))
  const userIdSet = useMemo(() => new Set(userIds), [userIds])

  const subscribe = useCallback(
    (listener: () => void) => subscribeOutline(sessionId, listener),
    [sessionId],
  )
  const getSnapshot = useCallback(() => getCachedOutline(sessionId), [sessionId])
  const listed = useSyncExternalStore(subscribe, getSnapshot)

  useEffect(() => {
    touchCachedOutline(sessionId)
  }, [sessionId])

  const refresh = useCallback(
    (force = false) => {
      if (!force && hasFreshOutline(sessionId)) return
      void runOutlineFetch(
        sessionId,
        () =>
          host('sessions.outline', { sessionId, includeDelegated: true }).then(
            ({ entries }) => entries,
          ),
        (error: unknown) => {
          console.warn(`Could not list the outline of ${sessionId}: ${errorMessage(error)}`)
        },
      )
    },
    [sessionId],
  )

  const known = useMemo(() => new Set(listed?.map((entry) => entry.entryId)), [listed])
  // Ignore optimistic local `sending-*` entries; the host only lists persisted entries once echoed.
  const hasUnlisted =
    listed === null || userIds.some((id) => !id.startsWith('sending-') && !known.has(id))
  const hasRemoved =
    hasState &&
    listed !== null &&
    listed.some(
      (entry) =>
        (older === null || entry.pos >= older) &&
        !(gap && entry.pos >= gap.next && entry.pos < gap.tail) &&
        !userIdSet.has(entry.entryId),
    )
  const needsRefresh = hasUnlisted || hasRemoved
  useEffect(() => {
    if (needsRefresh) refresh(true)
  }, [needsRefresh, userIds, refresh])

  const rows = useMemo(() => {
    function label(text: string, senderName?: string) {
      if (senderName === undefined) return text
      const source = senderName
        ? t('thread.outline.from', { name: senderName })
        : t('thread.outline.delegated')
      return text ? [source, text].join(' · ') : source
    }
    const out: OutlineRow[] = (listed ?? []).map((entry) => ({
      entryId: entry.entryId,
      pos: entry.pos,
      label: label(entry.title ?? entry.text, entry.senderName),
      // Keep delegated prompts out of automatic title requests.
      titled: entry.title !== null || entry.senderName !== undefined,
      text: entry.body ?? entry.text,
      at: entry.at ?? null,
    }))
    const byId = useThreadsStore.getState().replicas[sessionId]?.state?.byId
    // Older hosts omit delegated messages. Keep loaded ones next to the right turn.
    const before = new Map<string, OutlineRow[]>()
    let pending: OutlineRow[] = []
    for (const id of userIds) {
      if (known.has(id)) {
        if (pending.length) {
          before.set(id, pending)
          pending = []
        }
        continue
      }
      const entry = byId?.[id]
      if (!isOutlinePrompt(entry, true)) continue
      const text = outlineText(entry.content)
      const sender = entry.from ? outlineSender(entry.from.title, entry.from.bot?.name) : undefined
      pending.push({
        entryId: id,
        pos: null,
        label: label(firstLine(text), sender),
        titled: sender !== undefined,
        text,
        at: entry.at ?? null,
      })
    }
    const merged = before.size
      ? out.flatMap((row) => [...(before.get(row.entryId) ?? []), row])
      : out
    return pending.length ? merged.concat(pending) : merged
  }, [sessionId, listed, known, userIds, t])

  const totalTurns = useMemo(() => {
    const byId = useThreadsStore.getState().replicas[sessionId]?.state?.byId
    const steered = userIds.filter((id) => {
      const entry = byId?.[id]
      return entry?.kind === 'user' && entry.steered
    })
    return resolveOutlineTotalTurns({
      listed,
      loadedUserIds: userIds,
      loadedSteeredIds: steered,
      hasState,
      older,
      gap: gap ? { from: gap.next, before: gap.tail } : null,
    })
  }, [sessionId, listed, userIds, hasState, older, gap])

  const opened = useCallback(() => {
    refresh()
    if (!useSettingsStore.getState().settings.thread.outlineSummaries) return
    if (rows.every((row) => row.titled || row.label === '')) return
    const epoch = outlineCacheEpoch(sessionId)
    host('sessions.outlineTitles', { sessionId })
      .then(({ titles }) => {
        patchCachedOutlineTitles(sessionId, titles, epoch)
      })
      .catch((error: unknown) => {
        console.warn(`Could not title the outline of ${sessionId}: ${errorMessage(error)}`)
      })
  }, [sessionId, rows, refresh])

  return { rows, totalTurns, opened, refresh }
}
