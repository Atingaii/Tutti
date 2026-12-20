import { createContext, useContext } from 'react'
import type { CommunityItem } from '@shared/market-community'

type Source = Pick<CommunityItem, 'id' | 'version' | 'official' | 'handle' | 'name' | 'kind'>
export type Review = { item: Source; run: () => void }
export const Context = createContext<((review: Review) => void) | null>(null)
export function useInstallReview() {
  const request = useContext(Context)
  return (item: Source, run: () => void) => request?.({ item, run })
}
