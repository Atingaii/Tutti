// Host-scoped store for installed Bot avatar packs (`avatarPacks.*` RPCs) and lazy asset data URLs.

import { create } from 'zustand'
import type { AvatarPackProblem, InstalledAvatarPack } from '@shared/avatar-packs'
import { hostAt } from '@renderer/lib/host'

interface AvatarPacksState {
  installingByHost: Record<string, ReadonlySet<string>>
  packsByHost: Record<string, InstalledAvatarPack[]>
  loadingByHost: Record<string, boolean>
  failedByHost: Record<string, boolean>
  assets: Record<string, string>
  refresh: (hostId?: string | null) => Promise<InstalledAvatarPack[]>
  installFolder: (
    folderPath: string,
    hostId?: string | null,
  ) => Promise<
    { ok: true; pack: InstalledAvatarPack } | { ok: false; problems: AvatarPackProblem[] }
  >
  installMarketplace: (
    listingId: string,
    hostId?: string | null,
    version?: string,
  ) => Promise<InstalledAvatarPack>
  remove: (packId: string, hostId?: string | null) => Promise<void>
  ensureAsset: (packId: string, assetPath: string, hostId?: string | null) => Promise<string | null>
}

export const EMPTY_AVATAR_PACKS: InstalledAvatarPack[] = []

const hostKey = (hostId?: string | null) => JSON.stringify(hostId ?? null)
const refreshToken = new Map<string, symbol>()
export function avatarPackAssetKey(hostId: string | null, pack: InstalledAvatarPack, path: string) {
  return (
    hostKey(hostId) + '\0' + JSON.stringify([pack.id, pack.version, pack.installedAt]) + '\0' + path
  )
}
function pruneAssets(
  assets: Record<string, string>,
  hostId: string | null,
  packs: InstalledAvatarPack[],
) {
  const hostPrefix = hostKey(hostId) + '\0'
  const valid = new Set(packs.map((p) => avatarPackAssetKey(hostId, p, '')))
  return Object.fromEntries(
    Object.entries(assets).filter(
      ([key]) => !key.startsWith(hostPrefix) || valid.has(key.slice(0, key.lastIndexOf('\0') + 1)),
    ),
  )
}

const installs = new Map<string, Promise<InstalledAvatarPack>>()
const assetInFlight = new Map<string, Promise<string | null>>()

export const useAvatarPacksStore = create<AvatarPacksState>((set, get) => ({
  packsByHost: {},
  installingByHost: {},
  loadingByHost: {},
  failedByHost: {},
  assets: {},

  async refresh(hostId = null) {
    const key = hostKey(hostId)
    const token = Symbol()
    refreshToken.set(key, token)
    set((s) => ({ loadingByHost: { ...s.loadingByHost, [key]: true } }))
    let packs: InstalledAvatarPack[] = []
    let failed = false
    try {
      const response = await hostAt(hostId, 'avatarPacks.list', undefined)
      if (Array.isArray(response?.packs)) packs = response.packs
      else failed = true
    } catch {
      // A pre-avatar host has no list method. Keep the public directory preview-only here.
      failed = true
    }
    if (refreshToken.get(key) !== token) return get().packsByHost[key] ?? EMPTY_AVATAR_PACKS
    refreshToken.delete(key)
    set((s) => ({
      packsByHost: failed ? s.packsByHost : { ...s.packsByHost, [key]: packs },
      loadingByHost: { ...s.loadingByHost, [key]: false },
      failedByHost: { ...s.failedByHost, [key]: failed },
      assets: failed ? s.assets : pruneAssets(s.assets, hostId, packs),
    }))
    return packs
  },

  async installFolder(folderPath, hostId = null) {
    const res = await hostAt(hostId ?? null, 'avatarPacks.installFolder', { path: folderPath })
    if (res.ok) {
      await get().refresh(hostId)
    }
    return res
  },

  installMarketplace(listingId, hostId = null, version) {
    const owner = hostKey(hostId)
    const key = JSON.stringify([hostId, listingId])
    const current = installs.get(key)
    if (current) return current
    const pending = (busy: boolean) =>
      set((state) => {
        const ids = new Set(state.installingByHost[owner])
        if (busy) ids.add(listingId)
        else ids.delete(listingId)
        const installingByHost = { ...state.installingByHost }
        if (ids.size) installingByHost[owner] = ids
        else delete installingByHost[owner]
        return { installingByHost }
      })
    const task = Promise.resolve()
      .then(async () => {
        const { pack } = await hostAt(hostId, 'avatarPacks.installMarketplace', {
          id: listingId,
          ...(version && { version }),
        })
        await get().refresh(hostId)
        return pack
      })
      .finally(() => {
        installs.delete(key)
        pending(false)
      })
    installs.set(key, task)
    pending(true)
    return task
  },

  async remove(packId, hostId = null) {
    await hostAt(hostId ?? null, 'avatarPacks.remove', { id: packId })
    await get().refresh(hostId)
  },

  async ensureAsset(packId, assetPath, hostId = null) {
    const current = () => get().packsByHost[hostKey(hostId)]?.find((p) => p.id === packId)
    const pack = current()
    if (!pack) return null
    const cacheKey = avatarPackAssetKey(hostId, pack, assetPath)
    const cached = get().assets[cacheKey]
    if (cached) return cached
    const pending = assetInFlight.get(cacheKey)
    if (pending) return pending
    const task = hostAt(hostId ?? null, 'avatarPacks.asset', { packId, path: assetPath })
      .then((res) => {
        const active = current()
        if (active && avatarPackAssetKey(hostId, active, assetPath) === cacheKey && res?.dataUrl) {
          set((s) => ({ assets: { ...s.assets, [cacheKey]: res.dataUrl } }))
          return res.dataUrl
        }
        return null
      })
      .catch(() => null)
      .finally(() => {
        assetInFlight.delete(cacheKey)
      })
    assetInFlight.set(cacheKey, task)
    return task
  },
}))

export function avatarPackHostKey(hostId?: string | null): string {
  return hostKey(hostId)
}
