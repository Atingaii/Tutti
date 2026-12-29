import { useMemo } from 'react'
import { findProjectForPath } from '@shared/project-ownership'
import { hostPath } from '@renderer/lib/host-paths'
import { useNow } from '@renderer/lib/use-now'
import { useProjectsStore } from '@renderer/stores/projects'
import { inboxGroup, useInboxMessages } from './inbox-messages'
import type { InboxRequestItem } from './inbox-model'
import { useOverviewUiStore } from './use-overview'

export function useInboxScope(requests: InboxRequestItem[], filter: string | null) {
  const now = useNow()
  const projects = useProjectsStore((s) => s.projects)
  const messages = useInboxMessages()
  const recent = useOverviewUiStore((s) => s.recentDoneBlocking)
  return useMemo(() => {
    const counts = new Map<
      string,
      { key: string; name: string | null; count: number; isNoProject: boolean }
    >()
    const owners = new Map<string, string>()
    function keyFor(path?: string) {
      if (!path) return ''
      const known = owners.get(path)
      if (known) return known
      const key = findProjectForPath(projects, path)?.path ?? path
      owners.set(path, key)
      return key
    }
    function count(path?: string) {
      const key = keyFor(path)
      const prev = counts.get(key)
      if (prev) prev.count++
      else
        counts.set(key, {
          key,
          name: key ? hostPath(key).split(/[/\\]/).pop() || key : null,
          count: 1,
          isNoProject: !key,
        })
    }
    const pathFor = (r: InboxRequestItem) =>
      r.source === 'task' ? r.task.projectPath : r.projectPath
    for (const r of requests) count(pathFor(r))
    for (const r of recent) count(r.projectPath)
    for (const m of Object.values(messages)) count(m.projectPath)
    const key = filter !== null && counts.has(filter) ? filter : null
    const matches = (path?: string) => key === null || key === keyFor(path)
    const visible =
      key === null
        ? messages
        : Object.fromEntries(Object.entries(messages).filter(([, m]) => matches(m.projectPath)))
    const blocking = key === null ? requests : requests.filter((r) => matches(pathFor(r)))
    const done = key === null ? recent : recent.filter((r) => matches(r.projectPath))
    let totalWaitingCount = blocking.length
    let totalUnreadNewsCount = 0
    for (const m of Object.values(visible)) {
      const group = inboxGroup(m, now)
      if (group === 'waiting') totalWaitingCount++
      if (group === 'news') totalUnreadNewsCount++
    }
    return {
      key,
      projects: [...counts.values()],
      totalCount: requests.length + recent.length + Object.keys(messages).length,
      totalWaitingCount,
      totalUnreadNewsCount,
      visible,
      blocking,
      done,
    }
  }, [messages, requests, recent, projects, filter, now])
}

export type InboxScope = ReturnType<typeof useInboxScope>
