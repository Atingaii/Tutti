import { useEffect, useRef, useState } from 'react'
import { MARKET_PREVIEW_LIMITS, MARKET_ICON_TYPES } from '@shared/market-publish'
import type { CommunityItem } from '@shared/market-community'
import { useCloudOffHere } from '@renderer/features/settings/use-cloud-off-here'
import { type HostScope, useHostScope } from '@renderer/stores/host-scope'
import { useOtherHost, useWorkspaceReadOnly } from '@renderer/stores/hosts'

interface Artwork {
  id: string
  hash: string
  listeners: Set<(url: string) => void>
}

const MAX_CACHE = 16 * 1024 * 1024
const queues = new WeakMap<HostScope, ArtworkQueue>()

class ArtworkQueue {
  private readonly cache = new Map<string, string>()
  private bytes = 0
  private readonly work = new Map<string, Artwork>()
  private readonly reading = new Set<Artwork>()

  constructor(private readonly scope: HostScope) {}

  subscribe(id: string, hash: string, listener: (url: string) => void): () => void {
    const key = id + '@' + hash
    const hit = this.cache.get(key)
    if (hit) {
      this.cache.delete(key)
      this.cache.set(key, hit)
      listener(hit)
      return () => {}
    }
    const job = this.work.get(key) ?? { id, hash, listeners: new Set<(url: string) => void>() }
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
    if (!url || !job.listeners.size) return
    this.cache.set(key, url)
    this.bytes += url.length
    for (const [old, value] of this.cache) {
      if (this.bytes <= MAX_CACHE) break
      this.cache.delete(old)
      this.bytes -= value.length
    }
    for (const fn of job.listeners) fn(url)
  }

  private async read({ id, hash, listeners }: Artwork) {
    if (!listeners.size || document.hidden) return null
    const image = await this.scope.request('market.communityArtwork', { id, hash })
    if (
      !listeners.size ||
      !image ||
      !MARKET_ICON_TYPES.includes(image.type) ||
      !(image.bytes instanceof ArrayBuffer) ||
      !image.bytes.byteLength ||
      image.bytes.byteLength > MARKET_PREVIEW_LIMITS.bytes
    )
      return null
    const { bytes, type } = image
    return new Promise<string | null>((resolve) => {
      const reader = new FileReader()
      reader.onloadend = () => resolve(typeof reader.result === 'string' ? reader.result : null)
      reader.readAsDataURL(new Blob([bytes], { type }))
    })
  }
}

export function useCommunityArtwork(item: CommunityItem) {
  const scope = useHostScope()
  const disabled = useCloudOffHere()
  const away = useWorkspaceReadOnly(scope.hostId, useOtherHost(scope.hostId))
  const ref = useRef<HTMLElement>(null)
  const { id, artworkHash: hash } = item
  const [loaded, setLoaded] = useState<{
    scope: HostScope
    id: string
    hash: string
    url: string
  } | null>(null)
  useEffect(() => {
    if (!hash || disabled || away || !ref.current) return
    let stop: (() => void) | undefined
    let visible = false
    const refresh = () => {
      if (!visible || document.hidden) {
        stop?.()
        stop = undefined
        setLoaded(null)
      } else if (!stop) {
        let queue = queues.get(scope)
        if (!queue) {
          queue = new ArtworkQueue(scope)
          queues.set(scope, queue)
        }
        stop = queue.subscribe(id, hash, (url) => setLoaded({ scope, id, hash, url }))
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
  }, [disabled, away, hash, id, scope])
  const url =
    !disabled && loaded?.scope === scope && loaded.id === id && loaded.hash === hash
      ? loaded.url
      : null
  return { ref, url }
}
