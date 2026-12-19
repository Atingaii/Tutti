import type { HostLink } from '@shared/remote/link'
import { mediaRequest } from './media'

// Share only idempotent reads on the very same authenticated link. Never
// retry a write after a disconnect, even when the server reply was lost.
const pending = new WeakMap<HostLink, Map<string, Promise<unknown>>>()
const budgets = new Map([
  ['projects.list', 10000],
  ['sessions.list', 10000],
  ['agents.list', 10000],
  ['agents.options', 15000],
  ['sessions.outline', 20000],
  ['sessions.branches', 15000],
  ['usage.summary', 30000],
  ['sessions.page', 30000],
  ['sessions.snapshot', 30000],
])
export function hostRead(link: HostLink, method: string, params: unknown, signal?: AbortSignal) {
  const media = mediaRequest(link, method, params, signal)
  if (media) return media
  const budget = budgets.get(method)
  if (!budget) return link.request(method, params, signal)
  const key = method + JSON.stringify(params)
  const jobs = pending.get(link) ?? new Map<string, Promise<unknown>>()
  pending.set(link, jobs)
  const existing = jobs.get(key)
  if (existing) return existing
  const abort = new AbortController()
  const timer = setTimeout(() => abort.abort(), budget)
  const cancel = () => abort.abort()
  signal?.addEventListener('abort', cancel, { once: true })
  if (signal?.aborted) cancel()
  const result = link.request(method, params, abort.signal).finally(() => {
    clearTimeout(timer)
    signal?.removeEventListener('abort', cancel)
    jobs.delete(key)
  })
  jobs.set(key, result)
  return result
}
