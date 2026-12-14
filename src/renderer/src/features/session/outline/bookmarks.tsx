import { useTranslation } from 'react-i18next'
import { Bookmark01Icon, BookmarkCheck01Icon } from '@hugeicons/core-free-icons'
import { create } from 'zustand'
import { readJson, writeJson } from '@renderer/lib/storage'
import { sessionHost } from '@renderer/lib/host'
import { useThreadsStore } from '@renderer/stores/threads'
import { toast } from '@renderer/components/ui/toast'
import { Glyph } from '@renderer/features/shell/glyph'
import { getCachedOutline } from './outline-cache'
import type { OutlineRow } from './use-outline'

const empty: OutlineRow[] = []
const marks = create<Record<string, OutlineRow[]>>(() => ({}))
function storageKey(id: string) {
  return 'tutti.bookmarks.v1.' + JSON.stringify([sessionHost(id), id])
}
const stored = new Map<string, OutlineRow[]>()
function read(key: string) {
  const cached = stored.get(key)
  if (cached) return cached
  const value = readJson<OutlineRow[]>(key, empty)
  const result = Array.isArray(value)
    ? value.filter((row) => row && typeof row.entryId === 'string' && typeof row.label === 'string')
    : empty
  if (stored.size >= 100) stored.delete(stored.keys().next().value!)
  stored.set(key, result)
  return result
}
export function useBookmarks(id: string) {
  const key = storageKey(id)
  return marks((s) => s[key] ?? read(key))
}
export function positionHint(sessionId: string, entryId: string) {
  const listed = getCachedOutline(sessionId)
  const exact = listed?.find((e) => e.entryId === entryId)
  if (exact) return exact.pos
  const replica = useThreadsStore.getState().replicas[sessionId]
  const order = replica?.state?.order
  const at = order?.indexOf(entryId) ?? -1
  if (!order || at < 0) return null
  const split = replica?.gap
  const tailAt = split ? order.indexOf(split.first) : -1
  if (split && tailAt >= 0 && at >= tailAt) return split.tail + at - tailAt
  return (replica?.older ?? 0) + at
}
export function useBookmarkAction(sessionId: string, entryId: string) {
  const { t } = useTranslation('session')
  const key = storageKey(sessionId)
  const saved = marks((s) => (s[key] ?? read(key)).some((row) => row.entryId === entryId))
  const label = t(saved ? 'navigation.remove' : 'navigation.save')
  return {
    key: 'bookmark',
    tip: label,
    label,
    icon: <Glyph icon={saved ? BookmarkCheck01Icon : Bookmark01Icon} />,
    onClick: () => {
      const entry = useThreadsStore.getState().replicas[sessionId]?.state?.byId[entryId]
      if (
        !entry ||
        (entry.kind !== 'user' && entry.kind !== 'agent') ||
        entryId.startsWith('sending-')
      )
        return
      const text = (
        entry.kind === 'user'
          ? entry.content.map((c) => (c.type === 'text' ? c.text : '')).join(' ')
          : entry.kind === 'agent'
            ? entry.markdown
            : ''
      )
        .trim()
        .slice(0, 120)
      const rows = marks.getState()[key] ?? read(key)
      const next = saved
        ? rows.filter((row) => row.entryId !== entryId)
        : [
            {
              entryId,
              label: text || t('thread.outline.noText'),
              pos: positionHint(sessionId, entryId),
              at: entry.at ?? null,
              text,
              titled: false,
            },
            ...rows,
          ]
      if (!writeJson(key, next)) return toast(t('navigation.storageError'))
      stored.delete(key)
      marks.setState({ [key]: next })
    },
  }
}
