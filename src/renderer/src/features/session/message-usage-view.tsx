import { lazy, Suspense, useEffect } from 'react'
import { useSelection } from './message-usage'
const Breakdown = lazy(() => import('./message-usage-dialog'))

export function MessageUsage({ sessionId }: { sessionId: string }) {
  const selected = useSelection((s) => (s.current?.sessionId === sessionId ? s.current : null))
  useEffect(
    () => () => {
      if (useSelection.getState().current?.sessionId === sessionId)
        useSelection.setState({ current: null })
    },
    [sessionId],
  )
  return (
    selected && (
      <Suspense fallback={null}>
        <Breakdown
          key={selected.since}
          {...selected}
          close={() => useSelection.setState({ current: null })}
        />
      </Suspense>
    )
  )
}
