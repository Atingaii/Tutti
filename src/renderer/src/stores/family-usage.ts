// Web snapshots belong to the signed-in workspace. Desktop reads live only while the menu is open.
import { useEffect, useEffectEvent, useId, useMemo, useRef } from 'react'
import type { SessionUsage } from '@shared/thread'
import { create } from 'zustand'
import { useShallow } from 'zustand/react/shallow'
import {
  mergeFamilyUsageSources,
  type MemberUsageState,
  type SessionFamily,
} from '@renderer/features/session/session-family-model'
import { hostAt } from '@renderer/lib/host'
import { isWorkspace } from '@renderer/lib/platform'
import { USAGE_VISIT_FRESH_MS } from '@renderer/lib/usage-freshness'
import { hostOfSession } from './sessions'
import { useWorkspaceStore } from './workspace'

const MAX_BATCHES = 32
const ACTIVE_MS = 12_000
const SETTLE_MS = 32_000
const CHANGE_MS = 1_000
const PREFETCH_MS = 150

interface Batch {
  key: string
  host: string | null
  ids: string[]
  active: boolean
  status: string
}

interface Snapshot {
  ids: string[]
  host: string | null
  rows?: Record<string, MemberUsageState>
  status: string
  readAt: number
  failed: boolean
  dirty: boolean
}

const useSnapshots = create<ReadonlyMap<string, Snapshot>>(() => new Map())
const pending = new Map<
  string,
  { host: string | null; job: Promise<void>; dirty: boolean; ids: string[] }
>()
const watchers = new Set<(host: string | null, affected?: ReadonlySet<string>) => void>()

if (isWorkspace) {
  useWorkspaceStore.subscribe((next, previous) => {
    if (next.historyScope === previous.historyScope && next.email === previous.email) return
    pending.clear()
    useSnapshots.setState(new Map(), true)
  })
}

// Keep the complete membership of each host together. Two forks can share a log,
// and the host needs both IDs in the same request to avoid charging it twice.
function batchesFor(
  family: SessionFamily,
  scope = useWorkspaceStore.getState().historyScope,
  desktopMenu?: string,
): Batch[] {
  const groups = new Map<string | null, Batch>()
  for (const { summary, status } of family.members) {
    const host = hostOfSession(summary)
    let batch = groups.get(host)
    if (!batch) {
      batch = { key: '', host, ids: [], active: false, status: '' }
      groups.set(host, batch)
    }
    batch.ids.push(summary.id)
    const active =
      status === 'running' ||
      status === 'starting' ||
      status === 'background' ||
      status === 'waiting'
    batch.active ||= active
    batch.status += desktopMenu ? status + '/' : active ? '1' : '0'
  }
  for (const batch of groups.values()) {
    batch.key = JSON.stringify([scope, desktopMenu, batch.host, batch.ids])
  }
  return [...groups.values()]
}

function save(key: string, snapshot: Snapshot): void {
  const next = new Map(useSnapshots.getState())
  next.delete(key)
  next.set(key, snapshot)
  if (isWorkspace && next.size > MAX_BATCHES) next.delete(next.keys().next().value!)
  useSnapshots.setState(next, true)
}

export function familyUsageChanged(host: string | null, sessionIds?: string[]): void {
  if (!isWorkspace) return
  const affected = Array.isArray(sessionIds) ? new Set(sessionIds) : undefined
  for (const request of pending.values()) {
    if (request.host === host && (!affected || request.ids.some((id) => affected.has(id))))
      request.dirty = true
  }
  const current = useSnapshots.getState()
  let next: Map<string, Snapshot> | undefined
  for (const [key, entry] of current) {
    if (
      entry.host !== host ||
      entry.dirty ||
      (affected && !entry.ids.some((id) => affected.has(id)))
    )
      continue
    next ??= new Map(current)
    next.set(key, { ...entry, dirty: true })
  }
  if (next) useSnapshots.setState(next, true)
  for (const notify of watchers) notify(host, affected)
}

function refresh(batch: Batch, force = false): Promise<void> {
  const { key, host, ids, status, active } = batch
  const running = pending.get(key)
  if (running) return running.job
  const old = useSnapshots.getState().get(key)
  if (
    !force &&
    old &&
    !old.dirty &&
    !old.failed &&
    status === old.status &&
    Date.now() - old.readAt < (active ? ACTIVE_MS : USAGE_VISIT_FRESH_MS)
  ) {
    return Promise.resolve()
  }
  const job = Promise.resolve()
    .then(() => hostAt(host, 'sessions.usages', { sessionIds: ids }))
    .then(({ sessions }) => {
      const request = pending.get(key)
      if (request?.job !== job) return
      const returned = new Map(sessions.map(({ sessionId, usage }) => [sessionId, usage]))
      const rows: Record<string, MemberUsageState> = {}
      for (const id of ids) rows[id] = { loadState: 'ready', usage: returned.get(id) ?? null }
      save(key, {
        host,
        ids,
        rows,
        status,
        readAt: Date.now(),
        failed: false,
        dirty: request.dirty,
      })
    })
    .catch(() => {
      if (pending.get(key)?.job !== job) return
      save(key, {
        host,
        ids,
        rows: old?.rows,
        status,
        readAt: old?.readAt ?? 0,
        failed: true,
        dirty: true,
      })
    })
    .finally(() => {
      if (pending.get(key)?.job === job) pending.delete(key)
    })
  pending.set(key, { host, job, dirty: false, ids })
  return job
}

export function useFamilyPrefetch(family: SessionFamily | null) {
  const timer = useRef<ReturnType<typeof setTimeout> | undefined>(undefined)
  const cancel = () => clearTimeout(timer.current)
  useEffect(() => () => clearTimeout(timer.current), [family?.root.id])
  if (!isWorkspace || !family) return {}
  const prepare = () => {
    cancel()
    timer.current = setTimeout(() => {
      if (!document.hidden) for (const batch of batchesFor(family)) void refresh(batch)
    }, PREFETCH_MS)
  }
  return {
    onMouseEnter: prepare,
    onMouseLeave: cancel,
    onPointerDown: cancel,
  }
}

// Attach timers only while the menu is open. Coalesce writes during a read into
// one trailing refresh so a busy group never cancels its own first response.
function watchBatch(batch: Batch, recentlyUpdated: boolean): () => void {
  let closed = false
  let busy = false
  let again = false
  let settle = !batch.active && recentlyUpdated
  let poll: ReturnType<typeof setTimeout> | undefined
  let changed: ReturnType<typeof setTimeout> | undefined

  const read = async (force: boolean) => {
    if (closed || document.hidden) return
    if (busy) {
      again ||= force
      return
    }
    clearTimeout(poll)
    clearTimeout(changed)
    changed = undefined
    busy = true
    await refresh(batch, force)
    busy = false
    if (closed || document.hidden) return
    const snapshot = useSnapshots.getState().get(batch.key)
    if (
      again ||
      (snapshot && !snapshot.failed && (snapshot.dirty || snapshot.status !== batch.status))
    ) {
      again = false
      notify(batch.host)
    } else if (batch.active || settle || (isWorkspace && snapshot?.failed)) {
      const period = batch.active || snapshot?.failed ? ACTIVE_MS : SETTLE_MS
      const age = !snapshot || snapshot.failed ? 0 : Date.now() - snapshot.readAt
      poll = setTimeout(
        () => {
          settle = false
          void read(true)
        },
        Math.max(0, period - age),
      )
    }
  }
  const notify = (host: string | null, affected?: ReadonlySet<string>) => {
    if (affected && !batch.ids.some((id) => affected.has(id))) return
    if (batch.host !== host || document.hidden || changed !== undefined) return
    changed = setTimeout(() => {
      changed = undefined
      void read(true)
    }, CHANGE_MS)
  }
  const visible = () => {
    if (!document.hidden) void read(!isWorkspace)
  }
  watchers.add(notify)
  document.addEventListener('visibilitychange', visible)
  void read(false)
  return () => {
    closed = true
    watchers.delete(notify)
    clearTimeout(poll)
    clearTimeout(changed)
    document.removeEventListener('visibilitychange', visible)
    if (!isWorkspace) {
      pending.delete(batch.key)
      const next = new Map(useSnapshots.getState())
      if (next.delete(batch.key)) useSnapshots.setState(next, true)
    }
  }
}

export function useFamilyUsage(
  family: SessionFamily,
  liveUsageById?: Readonly<Record<string, SessionUsage | null>>,
) {
  const scope = useWorkspaceStore((s) => s.historyScope)
  const menuId = useId()
  const batches = useMemo(
    () => batchesFor(family, scope, isWorkspace ? undefined : menuId),
    [family, scope, menuId],
  )
  const snapshots = useSnapshots(useShallow((cache) => batches.map(({ key }) => cache.get(key))))
  const signature = JSON.stringify(batches.map(({ key, status }) => [key, status]))
  const watch = useEffectEvent(() => {
    const recent = family.members.some(({ summary }) => Date.now() - summary.updatedAt < 45_000)
    return batches.map((batch) => watchBatch(batch, recent))
  })
  useEffect(() => {
    const cleanup = watch()
    return () => cleanup.forEach((stop) => stop())
  }, [signature])

  return useMemo(() => {
    const rows: Record<string, MemberUsageState> = {}
    let stale = false
    batches.forEach((batch, i) => {
      const snapshot = snapshots[i]
      if (snapshot?.rows) {
        Object.assign(rows, snapshot.rows)
        stale ||= snapshot.failed
      } else if (snapshot?.failed) {
        stale ||= batch.ids.some((id) => Boolean(liveUsageById?.[id]))
        for (const id of batch.ids) rows[id] = { loadState: 'error', usage: null }
      }
    })
    // Only desktop has live replicas here. Web thread totals can lag the request ledger.
    const readAt = Math.min(...snapshots.map((snapshot) => snapshot?.readAt ?? 0))
    return {
      usageById: mergeFamilyUsageSources(family.members, liveUsageById ?? {}, rows, true),
      stale,
      readAt: Number.isFinite(readAt) ? readAt : 0,
      reload: async () => {
        await Promise.all(batches.map((batch) => refresh(batch, true)))
      },
    }
  }, [family.members, batches, snapshots, liveUsageById])
}
