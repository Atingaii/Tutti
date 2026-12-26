import { create } from 'zustand'
import type { AutoFixWatch } from '@shared/autofix'
import type { PullRequest } from '@shared/git'
import { toast } from '@renderer/components/ui/toast'
import { errorMessage, hostAt } from '@renderer/lib/host'

export interface AutoFixStore {
  byHost: Record<string, Record<string, AutoFixWatch>>
  pending: Record<string, boolean>
}

export const autoFixHostKey = (hostId: string | null): string => hostId ?? ''

export function autoFixPendingKey(hostId: string | null, prUrl: string): string {
  return `${autoFixHostKey(hostId)}\0${prUrl}`
}

export const useAutoFixStore = create<AutoFixStore>(() => ({
  byHost: {},
  pending: {},
}))

// The set is also the identity of the current read. Only events during that read can
// restore a watch omitted by its snapshot.
const snapshotChanges = new Map<string, Set<string>>()
const closedRevisions = new Map<string, number>()

export function receiveAutoFixWatch(hostId: string | null, watch: AutoFixWatch): void {
  const key = autoFixHostKey(hostId)
  snapshotChanges.get(key)?.add(watch.prUrl)
  useAutoFixStore.setState((state) => {
    const prevHost = state.byHost[key] ?? {}
    return {
      byHost: {
        ...state.byHost,
        [key]: {
          ...prevHost,
          [watch.prUrl]: watch,
        },
      },
    }
  })
}

export async function loadAutoFixSnapshot(hostId: string | null): Promise<void> {
  const key = autoFixHostKey(hostId)
  const changes = new Set<string>()
  snapshotChanges.set(key, changes)
  try {
    const watches = await hostAt(hostId, 'autofix.snapshot', undefined)
    if (snapshotChanges.get(key) !== changes) return
    const next: Record<string, AutoFixWatch> = {}
    for (const watch of watches) {
      next[watch.prUrl] = watch
    }
    useAutoFixStore.setState((state) => {
      for (const url of changes) {
        const existing = state.byHost[key]?.[url]
        const fromSnapshot = next[url]
        if (existing && (!fromSnapshot || existing.updatedAt >= fromSnapshot.updatedAt)) {
          next[url] = existing
        }
      }
      return {
        byHost: {
          ...state.byHost,
          [key]: next,
        },
      }
    })
  } catch (error) {
    console.warn('Could not load AutoFix snapshot', error)
  } finally {
    if (snapshotChanges.get(key) === changes) snapshotChanges.delete(key)
  }
}

export function autoFixHostClosed(hostId: string | null): void {
  const key = autoFixHostKey(hostId)
  snapshotChanges.delete(key)
  closedRevisions.set(key, (closedRevisions.get(key) ?? 0) + 1)
  const prefix = `${key}\0`
  useAutoFixStore.setState((state) => {
    const byHost = { ...state.byHost }
    delete byHost[key]
    const pending = { ...state.pending }
    for (const k of Object.keys(pending)) {
      if (k.startsWith(prefix)) delete pending[k]
    }
    return { byHost, pending }
  })
}

async function runAutoFixAction(
  hostId: string | null,
  prUrl: string,
  action: () => Promise<AutoFixWatch>,
): Promise<AutoFixWatch | null> {
  const pKey = autoFixPendingKey(hostId, prUrl)
  if (useAutoFixStore.getState().pending[pKey]) return null
  const key = autoFixHostKey(hostId)
  const generation = closedRevisions.get(key)
  useAutoFixStore.setState((state) => ({
    pending: { ...state.pending, [pKey]: true },
  }))
  try {
    const watch = await action()
    if (generation !== closedRevisions.get(key)) return null
    receiveAutoFixWatch(hostId, watch)
    return watch
  } catch (error) {
    if (generation === closedRevisions.get(key))
      toast(errorMessage(error), undefined, { tone: 'warning' })
    return null
  } finally {
    useAutoFixStore.setState((state) => {
      if (generation !== closedRevisions.get(key)) return state
      const nextPending = { ...state.pending }
      delete nextPending[pKey]
      return { pending: nextPending }
    })
  }
}

export async function toggleAutoFix(
  hostId: string | null,
  projectPath: string,
  pr: PullRequest,
  enabled?: boolean,
): Promise<AutoFixWatch | null> {
  return runAutoFixAction(hostId, pr.url, () =>
    hostAt(hostId, 'autofix.toggle', { projectPath, pr, enabled }),
  )
}

export async function retryAutoFix(
  hostId: string | null,
  prUrl: string,
): Promise<AutoFixWatch | null> {
  return runAutoFixAction(hostId, prUrl, () => hostAt(hostId, 'autofix.retry', { prUrl }))
}
