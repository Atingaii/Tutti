import { useEffect, useMemo, useState, useReducer } from 'react'
import type { CommunityItem } from '@shared/market-community'
import { readMarketAvatarPack } from '@shared/avatar-packs'
import { isPublishableKind } from '@shared/market-publish'
import { workspaceMarket } from '@renderer/lib/product'
import { useProfile } from '@renderer/stores/account-preferences'
import { communityScopeKey, type CommunityScope } from '@renderer/stores/marketplace'
import { useCloudOffHere } from '@renderer/features/settings/use-cloud-off-here'
import { communityMatches, type DiscoverSources } from './discover-model'

type PublicRow = Omit<CommunityItem, 'kind'> & {
  modes?: ('light' | 'dark')[]
  kind: CommunityItem['kind'] | 'mcp' | 'avatar-pack' | 'agent'
}
export interface Directory {
  items: PublicRow[]
  checkedAt: number | null
  stale: boolean
}
const freshness = 45000
const interval = 60000
// This endpoint contains only anonymous metadata. It cannot serve installation files.
export function useDirectorySnapshot(avatars = false) {
  const [generation, refresh] = useReducer((n) => n + 1, 0)
  const [saved, setSaved] = useState<{
    session: string
    snapshot: Directory
    avatars: boolean
  } | null>(null)
  const session = useProfile((s) => s.profile?.session)
  const cloudOff = useCloudOffHere()
  const active = workspaceMarket && !cloudOff && !!session
  useEffect(() => {
    if (!active || !session) return
    let disposed = false
    let reading = false
    let checked = 0
    const load = async () => {
      if (document.hidden || reading || !navigator.onLine || Date.now() - checked < freshness)
        return
      reading = true
      try {
        const { workspaceWrite } = await import('@renderer/web/workspace/api')
        if (disposed) return
        const response = await workspaceWrite(
          '/market-directory',
          'POST',
          avatars ? { avatars } : {},
          session,
        )
        const current: Directory = await response.json()
        if (!Array.isArray(current.items) || !Number.isSafeInteger(current.checkedAt))
          throw new Error('Invalid public directory')
        if (!disposed) {
          checked = Date.now()
          setSaved((prev) =>
            prev?.session === session &&
            prev.avatars === avatars &&
            prev.snapshot.checkedAt === current.checkedAt &&
            prev.snapshot.stale === current.stale
              ? prev
              : { session, snapshot: current, avatars },
          )
        }
      } catch {
        if (!disposed)
          setSaved((prev) => ({
            session,
            avatars,
            snapshot:
              prev?.session === session
                ? { ...prev.snapshot, stale: true }
                : { items: [], checkedAt: null, stale: true },
          }))
      } finally {
        reading = false
      }
    }
    const tick = () => void load()
    tick()
    const timer = setInterval(tick, interval)
    document.addEventListener('visibilitychange', tick)
    window.addEventListener('online', tick)
    return () => {
      disposed = true
      clearInterval(timer)
      document.removeEventListener('visibilitychange', tick)
      window.removeEventListener('online', tick)
    }
  }, [session, generation, active, avatars])
  return { snapshot: active && saved?.session === session ? saved.snapshot : null, refresh }
}

// Prefer host-checked previews and localized copy when they describe the same release.
// Older hosts can reject an entire page on seeing a newer listing kind.
export function useDirectorySources(
  src: DiscoverSources,
  scope: CommunityScope,
  snapshot: Directory | null,
  locale: string,
): DiscoverSources {
  const key = communityScopeKey(scope)
  const { kind, q } = scope
  return useMemo(() => {
    if (!snapshot?.checkedAt) return src
    const page = src.communityPages[key]
    if (snapshot.stale && page?.at && !page.error && !page.next && page.items.length) return src
    const known = new Map(page?.items.map((i) => [i.id, i]))
    const items: CommunityItem[] = []
    for (const row of snapshot.items) {
      const type = row.kind === 'mcp' ? 'mcp-server' : row.kind
      if (!isPublishableKind(type) || (kind && type !== kind) || row.visibility !== 'public')
        continue
      const rich = known.get(row.id)
      const {
        id,
        handle,
        slug,
        name,
        description,
        category,
        locales,
        visibility,
        official,
        version,
        installs,
        updatedAt,
      } = row
      const base: CommunityItem = {
        id,
        handle,
        slug,
        name,
        description,
        category,
        locales,
        visibility,
        official,
        version,
        installs,
        updatedAt,
        kind: type,
        ...(row.tags?.length ? { tags: row.tags } : {}),
        ...(type === 'theme' && row.modes?.length ? { themeModes: row.modes } : {}),
      }
      const same =
        rich &&
        rich.kind === type &&
        rich.handle === row.handle &&
        rich.version === row.version &&
        rich.official === row.official
      if (type === 'avatar-pack' && version && row.avatarPack && !(same && rich.avatarPack)) {
        const preview = readMarketAvatarPack(row.avatarPack, id, version)
        if (preview) base.publicAvatarPack = preview
      }
      const entry = same ? { ...rich, ...base, locales: rich.locales ?? base.locales } : base
      if (!q || communityMatches(entry, q, locale)) items.push(entry)
    }
    return {
      ...src,
      communityPages: {
        ...src.communityPages,
        [key]: {
          signedIn: page?.signedIn ?? false,
          items,
          yours: page?.yours ?? [],
          next: null,
          loading: page?.loading ?? false,
          error: null,
          moreError: null,
          at: snapshot.checkedAt,
        },
      },
    }
  }, [src, key, kind, q, snapshot, locale])
}
