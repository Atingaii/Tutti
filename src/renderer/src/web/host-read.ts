import type { HostLink } from '@shared/remote/link'
import { mediaRequest } from './media'

interface Read {
  result: Promise<unknown>
  controller: AbortController
  readers: number
}

// Share only concurrent, identical reads on the same authenticated link.
const pending = new WeakMap<HostLink, Map<string, Read>>()
const budgets = new Map([
  ['projects.list', 10000],
  ['projects.groups', 10000],
  ['projects.noProject', 10000],
  ['artifacts.list', 30000],
  ['git.currentPullRequest', 30000],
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
  if (signal?.aborted) return Promise.reject(signal.reason)
  const media = mediaRequest(link, method, params, signal)
  if (media) return media
  const budget = budgets.get(method)
  if (!budget) return link.request(method, params, signal)

  const key = method + ':' + JSON.stringify(params)
  const jobs = pending.get(link) ?? new Map<string, Read>()
  pending.set(link, jobs)
  let job = jobs.get(key)
  if (!job || job.controller.signal.aborted) {
    const controller = new AbortController()
    // A cold launch can spend the entire RPC budget negotiating a transport.
    // The workspace already offers retry while it waits for its first welcome.
    let timer: ReturnType<typeof setTimeout> | undefined
    let unwatch: (() => void) | undefined
    const start = () => {
      unwatch?.()
      timer = setTimeout(() => controller.abort(), budget)
    }
    if (link.state.kind === 'connecting') {
      unwatch = link.onState((state) => {
        if (state.kind === 'connected') start()
      })
    } else start()
    const result = link.request(method, params, controller.signal).finally(() => {
      unwatch?.()
      clearTimeout(timer)
      if (jobs.get(key)?.controller === controller) jobs.delete(key)
    })
    job = { controller, result, readers: 0 }
    jobs.set(key, job)
  }
  return subscribe(job, signal)
}

function subscribe(job: Read, signal?: AbortSignal): Promise<unknown> {
  job.readers++
  if (!signal) return job.result
  return new Promise((resolve, reject) => {
    const cancel = () => {
      reject(signal.reason)
      if (--job.readers === 0) job.controller.abort()
    }
    signal.addEventListener('abort', cancel, { once: true })
    job.result.then(resolve, reject).finally(() => signal.removeEventListener('abort', cancel))
  })
}
