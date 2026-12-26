import { useEffect, useState } from 'react'
import type { SessionCommandSummary } from '@shared/agent-host'
import { useOutputsEpoch } from '@renderer/features/sidebar/use-outputs'
import { hostAt, sessionHost } from '@renderer/lib/host'
import { useThreadsStore } from '@renderer/stores/threads'

const NONE: SessionCommandSummary[] = []

interface History {
  key: string
  before: number
  commands: SessionCommandSummary[]
}

/** The saved prefix is independent of live patches and survives loading more transcript pages. */
export function useCommandHistory(sessionId: string, summaryHost: string | null) {
  const hostId = sessionHost(sessionId) ?? summaryHost
  const before = useThreadsStore((s) => {
    const replica = s.replicas[sessionId]
    return replica?.state ? (replica.gap?.tail ?? replica.older) : null
  })
  const epoch = useOutputsEpoch()
  const key = useThreadsStore((s) => {
    const replica = s.replicas[sessionId]
    return JSON.stringify([
      epoch,
      hostId,
      sessionId,
      replica?.epoch,
      replica?.state?.session.acpSessionId,
    ])
  })
  const [history, setHistory] = useState<History | null>(null)
  const current = before && history?.key === key ? history : null
  const start = before && current ? Math.max(current.before, before) : before

  useEffect(() => {
    if (!start) return
    let active = true
    const load = async () => {
      const commands: SessionCommandSummary[] = []
      let cursor = start
      let shown = 0
      while (active && cursor > 0) {
        // Older hosts can still show the loaded calls and background tasks.
        const page = await hostAt(hostId, 'sessions.commandHistory', {
          sessionId,
          before: cursor,
        }).catch(() => null)
        if (!active) return
        if (!page) break
        commands.push(...page.commands)
        if (page.older === null || page.older >= cursor) break
        // Show the first results promptly without rebuilding a long list after every page.
        if (commands.length > shown * 2) {
          shown = commands.length
          setHistory({ key, before: start, commands: commands.slice() })
        }
        cursor = page.older
      }
      if (active && (!shown || commands.length !== shown)) {
        setHistory({ key, before: start, commands })
      }
    }
    void load()
    return () => {
      active = false
    }
  }, [start, hostId, key, sessionId])

  return current?.commands ?? NONE
}
