import { useEffect, useRef, useState, useReducer } from 'react'
import { MARKET_PREVIEW_LIMITS, MARKET_ICON_TYPES } from '@shared/market-publish'
import type { CommunityItem, MarketAvatarMotion } from '@shared/market-community'
import {
  AVATAR_PACK_MAX_IMAGE_BYTES,
  validateAvatarAssetBytes,
  type AvatarPackImageMime,
} from '@shared/avatar-packs'
import { useCloudOffHere } from '@renderer/features/settings/use-cloud-off-here'
import { type HostScope, useHostScope } from '@renderer/stores/host-scope'
import { useProfile } from '@renderer/stores/account-preferences'
import { useOtherHost, useWorkspaceReadOnly } from '@renderer/stores/hosts'

interface PublicSample {
  session: string
  version: string
}

async function publicSample(
  sample: PublicSample,
  id: string,
  hash: string,
  avatar: AvatarPackImageMime,
) {
  const { workspaceWrite } = await import('@renderer/web/workspace/api')
  if (useProfile.getState().profile?.session !== sample.session) return null
  const response = await workspaceWrite(
    '/market-avatar',
    'POST',
    { id, version: sample.version, hash },
    sample.session,
  )
  const result = await response.json()
  if (
    useProfile.getState().profile?.session !== sample.session ||
    result?.type !== avatar ||
    typeof result.data !== 'string' ||
    result.data.length > 4 * Math.ceil(AVATAR_PACK_MAX_IMAGE_BYTES / 3)
  )
    return null
  const bytes = Uint8Array.from(atob(result.data), (char) => char.charCodeAt(0))
  const digest = await crypto.subtle.digest('SHA-256', bytes)
  const actual = Array.from(new Uint8Array(digest), (b) => b.toString(16).padStart(2, '0')).join('')
  return actual === hash ? { type: avatar, bytes: bytes.buffer } : null
}

interface Artwork {
  id: string
  hash: string
  source?: PublicSample
  avatar?: AvatarPackImageMime
  listeners: Set<(url: string | null) => void>
}

const MAX_CACHE = 16 * 1024 * 1024
const queues = new WeakMap<HostScope, ArtworkQueue>()

class ArtworkQueue {
  private readonly cache = new Map<string, string>()
  private bytes = 0
  private readonly work = new Map<string, Artwork>()
  private readonly reading = new Set<Artwork>()

  constructor(private readonly scope: HostScope) {}

  subscribe(
    id: string,
    hash: string,
    listener: (url: string | null) => void,
    avatar?: AvatarPackImageMime,
    source?: PublicSample,
  ): () => void {
    const key = JSON.stringify([id, hash, avatar, source?.session, source?.version])
    const hit = this.cache.get(key)
    if (hit) {
      this.cache.delete(key)
      this.cache.set(key, hit)
      listener(hit)
      return () => {}
    }
    const job = this.work.get(key) ?? {
      id,
      hash,
      source,
      avatar,
      listeners: new Set<(url: string | null) => void>(),
    }
    job.listeners.add(listener)
    this.work.set(key, job)
    this.drain()
    return () => {
      job.listeners.delete(listener)
      if (!job.listeners.size && this.work.get(key) === job) this.work.delete(key)
    }
  }

  private drain() {
    for (const [key, job] of this.work) {
      if (this.reading.size >= 2) break
      if (this.reading.has(job)) continue
      this.reading.add(job)
      void this.load(key, job).finally(() => {
        this.reading.delete(job)
        this.drain()
      })
    }
  }

  private async load(key: string, job: Artwork) {
    const url = await this.read(job).catch(() => null)
    if (this.work.get(key) !== job) return
    this.work.delete(key)
    if (!url) {
      for (const fn of job.listeners) fn(null)
      return
    }
    if (!job.listeners.size) return
    this.cache.set(key, url)
    this.bytes += url.length
    for (const [old, value] of this.cache) {
      if (this.bytes <= MAX_CACHE) break
      this.cache.delete(old)
      this.bytes -= value.length
    }
    for (const fn of job.listeners) fn(url)
  }

  private async read({ id, hash, avatar, source, listeners }: Artwork) {
    if (!listeners.size || document.hidden) return null
    const image =
      source && avatar
        ? await publicSample(source, id, hash, avatar)
        : await this.scope.request('market.communityArtwork', { id, hash })
    if (
      !listeners.size ||
      !image ||
      !(image.bytes instanceof ArrayBuffer) ||
      !image.bytes.byteLength ||
      image.bytes.byteLength > MARKET_PREVIEW_LIMITS.bytes
    )
      return null
    const { bytes, type } = image
    if (avatar) {
      if (
        type !== avatar ||
        bytes.byteLength > AVATAR_PACK_MAX_IMAGE_BYTES ||
        !validateAvatarAssetBytes(new Uint8Array(bytes), avatar).ok
      )
        return null
    } else if (type === 'image/svg+xml' || !MARKET_ICON_TYPES.includes(type)) return null
    return new Promise<string | null>((resolve) => {
      const reader = new FileReader()
      reader.onloadend = () => resolve(typeof reader.result === 'string' ? reader.result : null)
      reader.readAsDataURL(new Blob([bytes], { type }))
    })
  }
}

function artworkQueue(scope: HostScope): ArtworkQueue {
  let queue = queues.get(scope)
  if (!queue) {
    queue = new ArtworkQueue(scope)
    queues.set(scope, queue)
  }
  return queue
}

/** Resolve a sample rig through the same authenticated and bounded queue as the state buttons. */
export function resolveMotionArtwork(
  scope: HostScope,
  item: CommunityItem,
  motion: MarketAvatarMotion,
  ready: (result: MarketAvatarMotion) => void,
) {
  const entries = Object.entries(motion?.artwork ?? {})
  if (!motion || !entries.length) {
    ready(motion)
    return
  }
  const prefix = `/api/v1/marketplace/listings/${item.id}/versions/${item.version}/files/`
  const refs = new Map(
    item.avatarPack?.sample.flatMap((a) => Object.values(a.states)).map((ref) => [ref.url, ref]),
  )
  const assets = { ...motion.assets }
  let pending = entries.length
  const stops: Array<() => void> = []
  for (const [path, hash] of entries) {
    const ref = refs.get(prefix + path)
    if (!ref || ref.sha256 !== hash) {
      for (const stop of stops) stop()
      ready(null)
      return
    }
    stops.push(
      artworkQueue(scope).subscribe(
        item.id,
        hash,
        (url) => {
          if (!url) {
            ready(null)
            return
          }
          assets[path] = url
          if (--pending === 0) ready({ rigs: motion.rigs, assets })
        },
        ref.type,
      ),
    )
  }
  return () => {
    for (const stop of stops) stop()
  }
}

export function useCommunityArtwork(
  item: Pick<CommunityItem, 'id' | 'artworkHash'>,
  avatar?: AvatarPackImageMime,
  publicVersion?: string,
) {
  const session = useProfile((s) => (publicVersion ? s.profile?.session : undefined))
  const [attempt, retry] = useReducer((n: number) => n + 1, 0)
  const scope = useHostScope()
  const disabled = useCloudOffHere()
  const away = useWorkspaceReadOnly(scope.hostId, useOtherHost(scope.hostId))
  const ref = useRef<HTMLElement>(null)
  const { id, artworkHash: hash } = item
  const [loaded, setLoaded] = useState<{
    scope: HostScope
    id: string
    hash: string
    avatar?: AvatarPackImageMime
    session?: string
    publicVersion?: string
    attempt: number
    url: string | null
  } | null>(null)
  useEffect(() => {
    if (!hash || disabled || away || !ref.current || (publicVersion && !session)) return
    let stop: (() => void) | undefined
    let visible = false
    const refresh = () => {
      if (!visible || document.hidden) {
        stop?.()
        stop = undefined
        setLoaded(null)
      } else if (!stop) {
        stop = artworkQueue(scope).subscribe(
          id,
          hash,
          (url) => setLoaded({ scope, id, hash, avatar, session, publicVersion, attempt, url }),
          avatar,
          publicVersion && session ? { session, version: publicVersion } : undefined,
        )
      }
    }
    const observer = new IntersectionObserver(([entry]) => {
      visible = entry.isIntersecting
      refresh()
    })
    observer.observe(ref.current)
    document.addEventListener('visibilitychange', refresh)
    return () => {
      observer.disconnect()
      document.removeEventListener('visibilitychange', refresh)
      stop?.()
    }
  }, [disabled, away, hash, id, scope, avatar, attempt, publicVersion, session])
  const current =
    !disabled &&
    loaded?.scope === scope &&
    loaded.id === id &&
    loaded.hash === hash &&
    loaded.avatar === avatar &&
    loaded.session === session &&
    loaded.publicVersion === publicVersion &&
    loaded.attempt === attempt
      ? loaded
      : null
  return { ref, url: current?.url ?? null, failed: current?.url === null, retry }
}
