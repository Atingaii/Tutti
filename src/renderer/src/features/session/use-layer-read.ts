import { useCallback, useEffect, useEffectEvent, useState } from 'react'
import { LAYER_READ_TTL_MS } from '@shared/layerfs'
import { onAppEvent } from '@renderer/app/events'
import { errorMessage, sessionHost } from '@renderer/lib/host'
import { useHostPreferenceKey, useHostDisconnected } from '@renderer/stores/hosts'

// A connection change or a revoked grant must also unmount any details opened from this read.
export function useLayerRead<T>(sessionId: string, scope: string, load: () => Promise<T>) {
  const hostId = sessionHost(sessionId)
  const away = useHostDisconnected(hostId)
  const key = JSON.stringify([useHostPreferenceKey(hostId), hostId, sessionId, scope])
  const [revision, bump] = useState(0)
  const [wasAway, setAway] = useState(away)
  if (wasAway !== away) {
    setAway(away)
    bump((v) => v + 1)
  }
  const refresh = useCallback(() => bump((v) => v + 1), [])
  const [read, setRead] = useState<{
    key: string
    revision: number
    data?: T
    issue?: { cause: unknown }
    started?: number
  }>()
  const start = useEffectEvent(load)
  useEffect(() => {
    if (away) return
    let live = true
    const started = Date.now()
    void start().then(
      (data) => {
        if (live) setRead({ key, revision, data, started })
      },
      (error) => {
        if (live) setRead({ key, revision, issue: { cause: error } })
      },
    )
    return () => {
      live = false
    }
  }, [key, revision, away])
  useEffect(
    () =>
      onAppEvent((event) => {
        if (
          event.kind === 'layer-changed' &&
          event.sessionId === sessionId &&
          event.hostId === hostId &&
          (event.issuedOnly ? scope === 'access' : scope !== 'access' || !event.count)
        )
          refresh()
      }),
    [hostId, sessionId, scope, refresh],
  )
  const current = !away && read?.key === key && read.revision === revision ? read : null
  return {
    data: current?.data,
    started: current?.started,
    error: current?.issue ? errorMessage(current.issue.cause) : undefined,
    away,
    refresh,
    revision,
  }
}

export function useLayerExpiry(
  {
    data,
    started,
    refresh,
  }: {
    data?: { hostTimeMs?: number }
    started?: number
    refresh: () => void
  },
  until: number | undefined,
  renewAt?: number,
) {
  const hostTime = data?.hostTimeMs
  useEffect(() => {
    if (started === undefined) return
    // Charge network time to the grant. An older host with a slow clock must not cause a retry loop.
    const remaining = (until ?? Infinity) - (hostTime ?? started)
    const expires = started + (hostTime == null && remaining <= 0 ? LAYER_READ_TTL_MS : remaining)
    const deadline = Math.min(expires, renewAt ?? Infinity)
    if (!Number.isFinite(deadline)) return
    const timer = window.setTimeout(
      refresh,
      Math.max(0, Math.min(deadline - Date.now() + 50, 2_147_000_000)),
    )
    return () => window.clearTimeout(timer)
  }, [hostTime, started, until, renewAt, refresh])
}
