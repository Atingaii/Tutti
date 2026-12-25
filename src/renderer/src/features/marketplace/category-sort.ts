import { useState } from 'react'
import type { CatalogSort } from '@shared/marketplace-discover'
import { readJson, writeJson } from '@renderer/lib/storage'
import type { DiscoverKind } from './discover-model'

/** A category has its own page component and keeps its sort when revisited. */
export function useCategorySort(category: Exclude<DiscoverKind, 'all'>) {
  const key = 'tutti.market.sort.' + category
  const [sort, setSort] = useState<CatalogSort>(() => {
    const saved = readJson<unknown>(key, null)
    return saved === 'recent' || saved === 'az' ? saved : 'popular'
  })
  return [
    sort,
    (next: CatalogSort) => {
      setSort(next)
      writeJson(key, next)
    },
  ] as const
}
