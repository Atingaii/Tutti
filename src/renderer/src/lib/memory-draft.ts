import { useState } from 'react'
import type { MemoryDraft, MemoryEditBase, MemoryEntry } from '@shared/memory'

type Edits = Partial<Record<keyof MemoryDraft, { from: string; to: string; createdAt?: number }>>

// Untouched fields follow live updates. Only an edited field keeps the value
// against which the user started typing, even if another save arrives.
export function useMemoryDraft(entry: MemoryEntry | null) {
  const [edits, setEdits] = useState<Edits>({})
  function edit(key: keyof MemoryDraft, to: string): void {
    setEdits((before) => {
      const next = { ...before }
      if (to === (entry?.[key] ?? '')) delete next[key]
      else
        next[key] = {
          from: before[key]?.from ?? entry?.[key] ?? '',
          to,
          createdAt: before[key]?.createdAt ?? entry?.createdAt,
        }
      return next
    })
  }
  const base: MemoryEditBase | undefined = entry
    ? {
        createdAt:
          Object.values(edits).find((edit) => edit.createdAt !== entry.createdAt)?.createdAt ??
          entry.createdAt,
        title: edits.title?.from ?? entry.title,
        description: edits.description?.from ?? entry.description,
        body: edits.body?.from ?? entry.body,
      }
    : undefined
  return {
    title: edits.title?.to ?? entry?.title ?? '',
    description: edits.description?.to ?? entry?.description ?? '',
    body: edits.body?.to ?? entry?.body ?? '',
    setTitle: (value: string) => edit('title', value),
    setDescription: (value: string) => edit('description', value),
    setBody: (value: string) => edit('body', value),
    base,
  }
}
