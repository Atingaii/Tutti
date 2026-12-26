import { useEffect, useRef } from 'react'
import type { AvatarPackAvatar, AvatarPackState, InstalledAvatarPack } from '@shared/avatar-packs'
import { avatarPackAssetKey, useAvatarPacksStore } from '@renderer/stores/avatar-packs'
import { useOtherHost, useWorkspaceReadOnly } from '@renderer/stores/hosts'

export function installedPreview(
  hostId: string | null,
  pack: InstalledAvatarPack,
  avatar: AvatarPackAvatar,
) {
  return (
    pack.previews?.[avatar.id] ??
    useAvatarPacksStore.getState().assets[avatarPackAssetKey(hostId, pack, avatar.states.idle)] ??
    null
  )
}

/** Older hosts can serve the installed files without embedding idle previews in the list. */
export function usePackImage(
  hostId: string | null,
  pack: InstalledAvatarPack,
  avatar: AvatarPackAvatar,
  state: AvatarPackState,
) {
  const ref = useRef<HTMLSpanElement>(null)
  const path = avatar.states[state] ?? avatar.states.idle
  const key = avatarPackAssetKey(hostId, pack, path)
  const cached = useAvatarPacksStore((s) => s.assets[key])
  const away = useWorkspaceReadOnly(hostId, useOtherHost(hostId))
  const initial = pack.previews?.[avatar.id]
  const active = path === avatar.states.idle ? (initial ?? cached) : cached
  useEffect(() => {
    if (away || active || !ref.current) return
    const observer = new IntersectionObserver(([entry]) => {
      if (!entry.isIntersecting) return
      observer.disconnect()
      void useAvatarPacksStore.getState().ensureAsset(pack.id, path, hostId)
    })
    observer.observe(ref.current)
    return () => observer.disconnect()
  }, [active, away, hostId, pack.id, path, key])
  return { ref, src: active ?? initial }
}
