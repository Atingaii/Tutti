import { useCallback, useEffect, useMemo, useRef, useState } from 'react'
import { useShallow } from 'zustand/react/shallow'
import type { ConversationHit, HostParams, SearchIndexing } from '@shared/agent-host'
import { longEnough, queryWords } from '@shared/search-fold'
import { errorMessage, hostAt } from '@renderer/lib/host'
import { isHostOnline, otherHosts, useHostsStore, useOtherHosts } from '@renderer/stores/hosts'
import { useWebHostStore } from '@renderer/stores/web-host'
import { useWindowHosts } from '@renderer/stores/window-host'
import type { SessionQuery } from './session-query'

/** How long the query rests before the hosts are asked. */
const DEBOUNCE_MS = 120
/** An answer later than this is slow: the results shown meanwhile stay, or rows stand in for them. */
const SLOW_MS = 150
/** A host that has not answered by now is named, so a slow one is known to be what is awaited. */
const WAITING_MS = 1_500

export interface ConversationHits {
  /** Only answers to the active query from hosts that are still available. */
  hits: ConversationHit[]
  /** The query is too short to ask for. */
  short: boolean
  /** Some host has not answered the query yet. */
  searching: boolean
  /** It has taken longer than a quick answer does. */
  slow: boolean
  /** The hosts still awaited once it has taken long, null being this computer. */
  waiting: (string | null)[]
  /** How far the hosts' indexes are, summed, while any is being built; null when none is. */
  indexing: SearchIndexing | null
  /** Why the hosts that failed could not answer; empty when none did. */
  failures: string[]
  /** The names of the hosts that were offline, so not asked. */
  away: string[]
  retry: () => void
}

interface Answer {
  hits: ConversationHit[]
  indexing?: SearchIndexing | null
  failure?: string
}

interface Plan {
  key: string
  hosts: (string | null)[]
  params: HostParams<'sessions.search'>
}

interface Answers {
  plan: Plan
  byHost: Map<string | null, Answer>
}

interface Read {
  key: string
  result: Promise<Answer>
}

const NO_HITS: ConversationHit[] = []

/** Keep unchanged hosts' reads in flight when another host drops out or rejoins. */
export function useConversationHits(
  query: SessionQuery,
  includeArchived = false,
): ConversationHits {
  const words = useMemo(() => queryWords(query.text), [query.text])
  const ready = query.area !== 'title' && longEnough(words)
  const shown = useWindowHosts()
  const others = useOtherHosts()
  const primaryId = useWebHostStore((s) => s.host?.id)
  const primaryName = useWebHostStore((s) => s.host?.name)
  const connected = useWebHostStore((s) => !s.host || isHostOnline(s.host.connection))
  const hosts = useHostsStore(
    useShallow((s) =>
      shown.filter((id) =>
        id === null ? connected : isHostOnline(otherHosts(s).find((h) => h.id === id)?.connection),
      ),
    ),
  )
  const [attempt, setAttempt] = useState(0)
  const [rested, setRested] = useState('')
  const [answers, setAnswers] = useState<Answers | null>(null)
  const [slowFor, setSlowFor] = useState<Plan | null>(null)
  const [waitingFor, setWaitingFor] = useState<Plan | null>(null)
  const reads = useRef(new Map<string | null, Read>())
  const text = words.join(' ')
  const { filters } = query
  const key = ready ? JSON.stringify([primaryId, attempt, includeArchived, text, filters]) : ''

  useEffect(() => {
    if (!key) return
    const timer = setTimeout(() => setRested(key), DEBOUNCE_MS)
    return () => clearTimeout(timer)
  }, [key])

  const plan = useMemo<Plan | null>(() => {
    if (!key || key !== rested) return null
    const params: Plan['params'] = { query: text }
    if (includeArchived) params.includeArchived = true
    if (filters) params.filters = filters
    return { key, hosts, params }
  }, [key, rested, text, filters, includeArchived, hosts])

  useEffect(() => {
    const pending = reads.current
    for (const [id, read] of pending) {
      if (!plan || read.key !== plan.key || !plan.hosts.includes(id)) pending.delete(id)
    }
    if (!plan || !plan.hosts.length) return
    let live = true
    for (const id of plan.hosts) {
      let read = pending.get(id)
      if (!read) {
        read = {
          key: plan.key,
          result: hostAt(id, 'sessions.search', plan.params).catch((error: unknown) => ({
            hits: NO_HITS,
            failure: errorMessage(error),
          })),
        }
        pending.set(id, read)
      }
      void read.result.then((answer) => {
        if (!live) return
        setAnswers((current) => {
          const byHost = new Map(current?.plan === plan ? current.byHost : [])
          byHost.set(id, answer)
          return { plan, byHost }
        })
      })
    }
    const slow = setTimeout(() => setSlowFor(plan), SLOW_MS)
    const waiting = setTimeout(() => setWaitingFor(plan), WAITING_MS)
    return () => {
      live = false
      clearTimeout(slow)
      clearTimeout(waiting)
    }
  }, [plan])

  const retry = useCallback(() => setAttempt((count) => count + 1), [])
  const fresh = answers?.plan === plan ? answers.byHost : null
  const hits = useMemo(
    () => (fresh ? Array.from(fresh.values()).flatMap((item) => item.hits) : NO_HITS),
    [fresh],
  )
  const searching = ready && (!plan || (fresh?.size ?? 0) < hosts.length)
  const responses = fresh ? Array.from(fresh.values()) : []
  const building = responses.flatMap((answer) => answer.indexing ?? [])
  return {
    hits,
    short: query.area !== 'title' && query.text.trim() !== '' && !ready,
    searching,
    slow: searching && !!plan && slowFor === plan,
    waiting: searching && plan && waitingFor === plan ? hosts.filter((id) => !fresh?.has(id)) : [],
    indexing: building.length
      ? {
          done: building.reduce((sum, item) => sum + item.done, 0),
          total: building.reduce((sum, item) => sum + item.total, 0),
        }
      : null,
    failures: responses.flatMap((answer) => answer.failure ?? []),
    away: plan
      ? shown.flatMap((id) => {
          if (hosts.includes(id)) return []
          if (id === null) return primaryName ?? []
          return others.find((h) => h.id === id)?.name ?? id
        })
      : [],
    retry,
  }
}
