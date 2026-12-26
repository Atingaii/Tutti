import { useEffect, useMemo } from 'react'
import { useShallow } from 'zustand/react/shallow'
import type { SessionSummary } from '@shared/agent-host'
import type { ArtifactEntry, ThreadState } from '@shared/thread'
import { useOutputs } from '@renderer/features/sidebar/use-outputs'
import { artifactHost, hintArtifactHost, sessionHost } from '@renderer/lib/host'
import { artifactListShown, artifactStanding, useArtifactsStore } from '@renderer/stores/artifacts'
import { hostOfSession } from '@renderer/stores/sessions'
import { useThreadsStore } from '@renderer/stores/threads'
import { sessionArtifacts } from './board-model'

// Streaming patches replace entries, but only a change to the order can add a new write.
const writePositions = new WeakMap<string[], number[]>()

function artifactWrites(state: ThreadState, first?: string): ArtifactEntry[] {
  const { order, byId } = state
  let positions = writePositions.get(order)
  if (!positions) {
    positions = []
    for (let i = 0; i < order.length; i++) {
      if (byId[order[i]!]?.kind === 'artifact') positions.push(i)
    }
    writePositions.set(order, positions)
  }
  // A search result can predate a deletion in the gap before the live tail.
  const start = first ? order.indexOf(first) : 0
  const result: ArtifactEntry[] = []
  for (const pos of positions) {
    if (pos < start) continue
    const entry = byId[order[pos]!]
    if (entry?.kind === 'artifact') result.push(entry)
  }
  return result
}

export function useSessionArtifacts(
  sessionId: string | null,
  summary: SessionSummary | undefined,
  includeStatus = false,
) {
  useEffect(() => {
    artifactListShown(true)
    return () => artifactListShown(false)
  }, [])

  const partial = useThreadsStore((s) => {
    const replica = sessionId ? s.replicas[sessionId] : undefined
    return !replica?.state || !!replica.gap || replica.older !== null
  })
  const outputs = useOutputs(includeStatus || partial ? summary : undefined)
  const saved = partial ? outputs?.artifacts : undefined
  const writes = useThreadsStore(
    useShallow((s) => {
      const replica = sessionId ? s.replicas[sessionId] : undefined
      if (!replica?.state) return []
      return artifactWrites(replica.state, saved ? replica.gap?.first : undefined)
    }),
  )
  const written = useMemo(() => sessionArtifacts(writes, saved), [writes, saved])
  const hostId = sessionHost(sessionId ?? '') ?? (summary ? hostOfSession(summary) : null)
  for (const { artifactId } of written) hintArtifactHost(artifactId, hostId)
  const artifacts = useArtifactsStore(
    useShallow((s) =>
      written.filter(
        ({ artifactId }) =>
          artifactHost(artifactId) === hostId && artifactStanding(s, artifactId) === 'live',
      ),
    ),
  )
  return { artifacts, outputs }
}
