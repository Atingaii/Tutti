import type { HostParams, HostResult } from '@shared/agent-host'
import {
  botChats,
  botTaskIdOf,
  isCoordinatedBotWork,
  type BotRequest,
  type BotView,
} from '@shared/bots'
import { portErrorCode } from '@shared/port-rpc'
import { partsTotal } from '@shared/usage'
import { readUsageHosts } from '@renderer/lib/usage-reads'
import { isOwnerTask } from './bot-tasks'

type UnavailableUsage = 'missing' | 'unattributed' | 'offline' | 'hidden' | 'unavailable'
type SessionReading = { tokens: number } | UnavailableUsage

interface SessionTarget {
  host: string | null
  id: string
}

export interface TaskUsagePlan {
  root: string
  sessions: SessionTarget[]
  omitted: UnavailableUsage[]
  incompleteHistory: boolean
}

function sessionKey(host: string | null, id: string): string {
  return JSON.stringify([host, id])
}

export function taskUsagePlan(
  bot: BotView,
  request: BotRequest,
  requests: readonly BotRequest[],
  home: string | null,
): TaskUsagePlan | null {
  // The Bot host blanks the prompt when it redacts a coordinated request.
  if (
    !request.prompt ||
    !isCoordinatedBotWork(request) ||
    request.source.hostId != null ||
    !isOwnerTask(bot, request) ||
    request.checkFor ||
    request.reviewOf
  )
    return null

  const root = botTaskIdOf(request)
  const byId = new Map(requests.filter((r) => r.botId === bot.id).map((r) => [r.id, r]))
  byId.set(request.id, request)
  const sameChat = (r: BotRequest) =>
    r.source.kind === 'main' &&
    r.source.hostId == null &&
    r.source.sessionId === request.source.sessionId &&
    !r.handedOff &&
    !r.parentRequestId
  const links = new Map<string, Set<string>>()
  let incompleteHistory = false

  const link = (workId: string, checkId: string) => {
    const work = byId.get(workId)
    const check = byId.get(checkId)
    const owner = work ? botTaskIdOf(work) : workId
    if (!check || !sameChat(check) || (work && !sameChat(work))) {
      if (owner === root) incompleteHistory = true
      return
    }
    const checkTask = botTaskIdOf(check)
    if (owner === checkTask) return
    const owners = links.get(checkTask) ?? new Set<string>()
    owners.add(owner)
    links.set(checkTask, owners)
  }

  for (const r of byId.values()) {
    if (!sameChat(r) || !r.prompt) continue
    const parent = r.reviewOf?.requestId ?? r.checkFor
    if (parent) link(parent, r.id)
    const review = r.acceptance
    if (review?.reviewerId) link(r.id, review.reviewerId)
    for (const round of review ? [review, ...(review.history ?? [])] : []) {
      if (!round.verification) continue
      const { requestId, hostId } = round.verification
      const check = byId.get(requestId)
      if (check && check.targetHostId !== (hostId ?? home)) {
        if (botTaskIdOf(r) === root) incompleteHistory = true
        continue
      }
      link(r.id, requestId)
    }
  }
  if (links.has(root)) return null

  const attemptCounts = new Map<string, { seen: Set<number>; last: number }>()
  const group = new Map<string, SessionTarget | UnavailableUsage>()
  const coordinatorIds = new Set(botChats(bot).map((chat) => chat.sessionId))
  const others = new Set<string>()

  const belongs = (r: BotRequest) =>
    sameChat(r) && (botTaskIdOf(r) === root || links.get(botTaskIdOf(r))?.has(root))
  for (const r of byId.values()) {
    if (r.sessionId && !belongs(r)) others.add(sessionKey(r.targetHostId, r.sessionId))
  }
  for (const r of byId.values()) {
    if (!belongs(r)) continue
    const task = botTaskIdOf(r)
    const attempts = attemptCounts.get(task) ?? { seen: new Set<number>(), last: 0 }
    const attempt = r.attempt ?? 1
    attempts.seen.add(attempt)
    attempts.last = Math.max(attempts.last, attempt)
    attemptCounts.set(task, attempts)

    const { sessionId: id, targetHostId: host } = r
    if (!id) {
      if (r.startedAt != null || r.launch) group.set(r.id, 'missing')
      continue
    }
    const key = sessionKey(host, id)
    if (!r.prompt) {
      group.set(key, 'hidden')
    } else if (group.get(key) === 'hidden') {
      continue
    } else if (
      (links.get(task)?.size ?? 0) > 1 ||
      others.has(key) ||
      (host === home && coordinatorIds.has(id)) ||
      r.taskControl === 'taken_over' ||
      r.taskControl === 'takeover_unconfirmed' ||
      // A paired Bot's row uses null when this client cannot resolve its target host.
      (home !== null && host === null)
    ) {
      group.set(key, 'unattributed')
    } else if (!group.has(key)) {
      group.set(key, { host, id })
    }
  }
  const sessions: SessionTarget[] = []
  const omitted: UnavailableUsage[] = []
  for (const item of group.values()) {
    if (typeof item === 'string') omitted.push(item)
    else sessions.push(item)
  }
  incompleteHistory ||= [...attemptCounts.values()].some(({ seen, last }) => seen.size < last)
  return { root, sessions, omitted, incompleteHistory }
}

type ReadSessions = (
  host: string | null,
  params: HostParams<'sessions.usages'>,
) => Promise<HostResult<'sessions.usages'>>

export async function readTaskUsage(plan: TaskUsagePlan, read: ReadSessions, signal: AbortSignal) {
  const hosts = new Map<string | null, string[]>()
  for (const { host, id } of plan.sessions) {
    const ids = hosts.get(host) ?? []
    ids.push(id)
    hosts.set(host, ids)
  }
  const readings: SessionReading[] = [...plan.omitted]
  await readUsageHosts([...hosts], signal, async ([host, sessionIds]) => {
    // An echoed window selects ledger rows and rules out an older host's lifetime fallback.
    // Keep each host's work sessions together so its ledger can deduplicate shared native logs.
    const since = 0
    try {
      const response = await read(host, { sessionIds, since })
      if (response.since !== since || !Array.isArray(response.sessions)) {
        readings.push(...sessionIds.map(() => 'unavailable' as const))
        return
      }
      const rows = new Map(response.sessions.map((item) => [item.sessionId, item]))
      for (const id of sessionIds) {
        const row = rows.get(id)
        if (!row || row.segments?.length === 0) {
          readings.push('missing')
          continue
        }
        if (!Array.isArray(row.segments)) {
          readings.push('unavailable')
          continue
        }
        // The ledger already normalizes reasoning and cached tokens. "estimated" is about price.
        const tokens = row.segments.reduce((sum, part) => sum + partsTotal(part), 0)
        readings.push(Number.isSafeInteger(tokens) && tokens >= 0 ? { tokens } : 'unavailable')
      }
    } catch (error) {
      const code = portErrorCode(error)
      const reason: UnavailableUsage =
        code === 'forbidden' ||
        code === 'restricted' ||
        code === 'auth_required' ||
        code === 'window_revoked'
          ? 'hidden'
          : code === 'host_offline'
            ? 'offline'
            : 'unavailable'
      readings.push(...sessionIds.map(() => reason))
    }
  })
  const coverage = {
    included: 0,
    missing: 0,
    unattributed: 0,
    offline: 0,
    hidden: 0,
    unavailable: 0,
  }
  let total = 0
  for (const reading of readings) {
    if (typeof reading === 'string') coverage[reading]++
    else {
      coverage.included++
      total += reading.tokens
    }
  }
  return {
    tokens: coverage.included && Number.isSafeInteger(total) ? total : null,
    coverage,
    incompleteHistory: plan.incompleteHistory,
  }
}
