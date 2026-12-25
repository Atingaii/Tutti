import type { CommunityItem } from '@shared/market-community'
import { communitySubject } from './tile-art'
import { ItemTile } from './tiles'
import { useCommunityArtwork } from './use-community-artwork'

export function CommunityTile({ item }: { item: CommunityItem }) {
  return item.kind === 'agent-plugin' && item.artworkHash ? (
    <PluginTile item={item} />
  ) : (
    <ItemTile subject={communitySubject(item)} />
  )
}

function PluginTile({ item }: { item: CommunityItem }) {
  const { ref, url } = useCommunityArtwork(item)
  return <ItemTile ref={ref} subject={communitySubject(url ? { ...item, icon: url } : item)} />
}
