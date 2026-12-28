import type { BotItemDecision } from './bot-items'
import { BOT_TERMINAL_STATUSES, botTaskIdOf, type BotRequest } from './bots'

export function effective(decision: BotItemDecision, now: number): boolean {
  return (
    (decision.state === 'confirmed' || decision.state === 'constraint') &&
    (decision.expiresAt === undefined || decision.expiresAt > now)
  )
}

export function taskKey(request: BotRequest): string {
  return JSON.stringify([request.source.sessionId, botTaskIdOf(request)])
}

export function currentAttempts(requests: readonly BotRequest[]): Map<string, string> {
  const latest = new Map(requests.filter((r) => !r.supersededBy).map((r) => [taskKey(r), r.id]))
  return new Map(requests.map((r) => [r.id, latest.get(taskKey(r)) ?? r.id]))
}

/** The agent and the owner read the same facts, with different labels. */
export function itemBriefFacts(
  decisions: readonly BotItemDecision[],
  requests: readonly BotRequest[],
  now: number,
) {
  const active = decisions.filter((d) => effective(d, now))
  const current = requests.filter((r) => !r.supersededBy).sort((a, b) => b.updatedAt - a.updatedAt)
  const work = current.filter((r) => !BOT_TERMINAL_STATUSES.has(r.status))
  const pending = current.filter(
    (r) => r.status === 'delivered' && r.acceptance && r.acceptance.state !== 'passed',
  )
  const attempts = currentAttempts(requests)
  const describe = (d: BotItemDecision) => ({
    requestId: d.requestId ? attempts.get(d.requestId) : undefined,
    text: d.text,
  })
  return {
    current,
    latest: current[0],
    advice: pending.length ? ('evidence' as const) : work.length ? ('ongoing' as const) : undefined,
    agreements: [
      ...active.filter((d) => d.state === 'constraint').map(describe),
      ...current.flatMap(
        (r) => r.acceptance?.constraints.map((text) => ({ requestId: r.id, text })) ?? [],
      ),
    ],
    decisions: active.filter((d) => d.state === 'confirmed').map(describe),
    questions: [
      ...decisions
        .filter((d) => d.state === 'pending' && (d.expiresAt ?? Infinity) > now)
        .map(describe),
      ...work
        .filter((r) => r.status === 'waiting_user' || r.status === 'approval_timeout')
        .map((r) => ({ requestId: undefined, text: r.waitingTitle || r.title })),
    ],
    next: [...work, ...pending],
  }
}
