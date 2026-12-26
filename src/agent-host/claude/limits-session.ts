// Adapted from https://github.com/KettuAI/Kettu/blob/v0.1.109/src/agent-host/claude/limits-session.ts

import type { PlanLimit } from '@shared/agent-host'
import { withLimitsResponseAt } from '../session-updates'
import { SYNTHETIC_MODEL } from './mapper'
import type { AssistantMessage, Query, ResultMessage, SdkMessage, StreamEvent } from './sdk'

interface LimitsSessionCandidate {
  query: Query | null
  stale: boolean
  quiet: boolean
  options: { providerLaunch?: unknown }
}

function isApiResponseMessage(message: SdkMessage): boolean {
  if (message.type === 'rate_limit_event') return true
  if (message.type === 'assistant') {
    return (message as AssistantMessage).message.model !== SYNTHETIC_MODEL
  }
  if (message.type === 'stream_event') {
    const event = (message as StreamEvent).event
    return event.type === 'message_start' && event.message?.model !== SYNTHETIC_MODEL
  }
  if (message.type === 'result') {
    const result = message as ResultMessage
    return !result.is_error || Boolean(result.usage || result.modelUsage)
  }
  return false
}

// Each CLI process caches its own headers. Poll the eligible session that last got a response.
export class LimitsSessionTracker {
  private seq = 0
  private readonly lastResponse = new WeakMap<LimitsSessionCandidate, { seq: number; at: number }>()

  note(session: LimitsSessionCandidate, message: SdkMessage, at = Date.now()): void {
    if (isApiResponseMessage(message)) this.lastResponse.set(session, { seq: ++this.seq, at })
  }

  pick<T extends LimitsSessionCandidate>(sessions: Iterable<T>): T | undefined {
    let best: T | undefined
    let bestSeq = -1
    for (const session of sessions) {
      if (!session.query || session.stale || session.quiet || session.options.providerLaunch) {
        continue
      }
      const seq = this.lastResponse.get(session)?.seq ?? 0
      if (!best || seq > bestSeq) {
        best = session
        bestSeq = seq
      }
    }
    return best
  }

  // A temporary process has no cached headers from older turns.
  tagLimits(
    open: LimitsSessionCandidate | undefined,
    limits: PlanLimit[],
    now = Date.now(),
  ): PlanLimit[] {
    const at = open ? (this.lastResponse.get(open)?.at ?? null) : now
    return withLimitsResponseAt(limits, at)
  }
}
