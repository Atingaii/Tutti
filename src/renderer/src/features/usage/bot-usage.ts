import { useEffect, useRef, useState } from 'react'
import type { SessionSummary } from '@shared/agent-host'
import type { AgentId } from '@shared/thread'
import { partsTotal, type SessionUsageFigures, type TokenParts } from '@shared/usage'
import { hostAt, sessionHost } from '@renderer/lib/host'
import { sessionTitle, useSessionsStore } from '@renderer/stores/sessions'
import { usageModelsOn, type UsagePage } from '@renderer/stores/usage'
import {
  addInto,
  metricValue,
  ZERO,
  type AgentFilter,
  type BreakdownRow,
  type Metric,
} from './model'

export interface BotSessionUsage {
  id: string
  hostId: string | null
  title: string
  role: 'main' | 'work'
  row: SessionUsageFigures
  parts: TokenParts
}

export interface BotUsage {
  id: string
  name: string
  parts: TokenParts
  sessions: Map<string, BotSessionUsage>
}

export interface BotReport {
  bots: Map<string, BotUsage>
  parts: TokenParts
}

export function botRows(
  report: BotReport,
  metric: Metric,
  scope: UsagePage['filters']['scope'],
): BreakdownRow[] {
  return Array.from(report.bots.values(), (bot) => ({
    key: bot.id,
    name: bot.name,
    path: null,
    agents: [],
    total: partsTotal(bot.parts),
    value: metricValue(bot.parts, metric, scope),
  })).sort((a, b) => (b.value ?? -1) - (a.value ?? -1) || b.total - a.total)
}

function sessionKey(agent: AgentId, id: string) {
  return JSON.stringify([agent, id])
}

// ACP ids are local to an agent and a computer. Never guess from the project or the title.
function sessionIndex(page: UsagePage, agent: AgentFilter) {
  const hosts = new Map<string, Map<string, SessionSummary | null>>()
  for (const session of Object.values(useSessionsStore.getState().byId)) {
    if (!session.acpSessionId || (agent !== 'all' && session.agentId !== agent)) continue
    const host = sessionHost(session.id) ?? ''
    if (!page.used[host]?.includes(session.agentId)) continue
    const index = hosts.get(host) ?? new Map<string, SessionSummary | null>()
    const key = sessionKey(session.agentId, session.acpSessionId)
    const owned =
      session.bot?.botId && (session.origin === 'bot_main' || session.origin === 'bot_work')
    index.set(key, owned && !index.has(key) ? session : null)
    hosts.set(host, index)
  }
  return hosts
}

function addSession(
  report: BotReport,
  session: SessionSummary,
  hostId: string | null,
  row: SessionUsageFigures,
  cost: number | null,
) {
  const ref = session.bot!
  const name = ref.botName || ref.botHandle || ref.botId
  const bot = report.bots.get(ref.botId) ?? {
    id: ref.botId,
    name,
    parts: { ...ZERO },
    sessions: new Map<string, BotSessionUsage>(),
  }
  if (ref.role === 'main') bot.name = name
  const sessionId = JSON.stringify([hostId, session.id])
  const item = bot.sessions.get(sessionId) ?? {
    id: session.id,
    hostId,
    title: sessionTitle(session),
    role: ref.role,
    row: { ...row },
    parts: { ...ZERO },
  }
  const parts = {
    ...ZERO,
    input: row.input,
    output: row.output,
    reasoning: row.reasoning ?? 0,
    cacheRead: row.cacheRead,
    cacheWrite: row.cacheWrite,
    turns: row.turns,
    requests: row.requests,
    cost,
  }
  if (cost === null) parts.unpricedTokens = partsTotal(parts)
  addInto(item.parts, parts)
  addInto(bot.parts, parts)
  addInto(report.parts, parts)
  item.row = {
    ...item.row,
    ...item.parts,
    last: Math.max(item.row.last, row.last),
    reasoning: item.row.reasoning === null && row.reasoning === null ? null : item.parts.reasoning,
  }
  bot.sessions.set(sessionId, item)
  report.bots.set(bot.id, bot)
}

// Existing hosts return per-session counters but no per-session prices. Read one model at
// a time so switching models mid-chat never prices the whole chat at the last model's rate.
async function readBots(
  page: UsagePage,
  agent: AgentFilter,
  signal: AbortSignal,
): Promise<BotReport> {
  const report: BotReport = { bots: new Map(), parts: { ...ZERO } }
  const { from, to } = page.range
  const { scope, project } = page.filters
  for (const [host, index] of sessionIndex(page, agent)) {
    const agents = new Set<AgentId>()
    for (const session of index.values()) if (session) agents.add(session.agentId)
    if (!agents.size) continue
    const hostId = host || null
    const models = new Set(
      usageModelsOn(page, hostId)
        .filter((row) => agents.has(row.agentId))
        .map((row) => row.model),
    )
    const single = agents.size === 1 ? [...agents][0] : undefined
    for (const model of models) {
      const seen = new Set<string>()
      let offset = 0
      for (;;) {
        signal.throwIfAborted()
        const { sessions, projects } = await hostAt(hostId, 'usage.summary', {
          from,
          to,
          scope,
          dayStarts: [],
          model,
          ...(project !== null ? { project } : {}),
          sessions: { offset, ...(single ? { agentId: single } : {}) },
        })
        signal.throwIfAborted()
        if (!sessions || (!sessions.rows.length && sessions.more))
          throw new Error('Missing session usage')
        const prices = new Map(projects.map((p) => [JSON.stringify([p.agentId, p.project]), p]))
        for (const row of sessions.rows) {
          if (!row.acpSessionId) continue
          const session = index.get(sessionKey(row.agentId, row.acpSessionId))
          if (!session) continue
          const key = JSON.stringify([session.id, row.project, row.last])
          if (seen.has(key)) continue
          seen.add(key)
          const total =
            row.input + row.output + (row.reasoning ?? 0) + row.cacheRead + row.cacheWrite
          if (!total) continue
          // An exclusive project/model bucket also includes any price reported by the host.
          const bucket = prices.get(JSON.stringify([row.agentId, row.project]))
          let cost = bucket?.cost ?? null
          if (!bucket || partsTotal(bucket) !== total) {
            const { estimateRowCost } = await import('@shared/usage-pricing')
            cost = estimateRowCost({ ...row, model, cacheWrite1h: 0 }).costUsd
          }
          addSession(report, session, hostId, row, cost)
        }
        if (!sessions.more) break
        offset += sessions.rows.length
      }
    }
  }
  return report
}

export function useBotUsage(page: UsagePage | null, agent: AgentFilter) {
  const [attempt, setAttempt] = useState(0)
  const [state, setState] = useState<{ key: string; result: BotReport | 'error' }>()
  const key = page
    ? JSON.stringify([
        page.key,
        Object.keys(page.used),
        page.range.from,
        page.range.to,
        page.filters.scope,
        page.filters.model,
        page.filters.project,
        agent,
        attempt,
      ])
    : null
  const enqueue = useRef<((page: UsagePage) => void) | null>(null)
  // A busy host can refresh the figures faster than multiple pages can be read. Finish
  // the current pass and coalesce subsequent updates instead of restarting at page one.
  useEffect(() => {
    if (!key) return
    const controller = new AbortController()
    let pending: UsagePage | null = null
    let running = false
    let timer: ReturnType<typeof setTimeout> | undefined
    const run = async () => {
      const current = pending
      if (!current) return
      pending = null
      running = true
      const result = await readBots(current, agent, controller.signal).catch(() => 'error' as const)
      if (controller.signal.aborted) return
      setState({ key, result })
      timer = setTimeout(() => {
        running = false
        if (pending) void run()
      }, 5000)
    }
    enqueue.current = (next) => {
      pending = next
      if (!running) void run()
    }
    return () => {
      controller.abort()
      clearTimeout(timer)
      enqueue.current = null
    }
  }, [key, agent])
  useEffect(() => {
    if (page) enqueue.current?.(page)
  }, [page, key])
  return { report: state?.key === key ? state.result : null, retry: () => setAttempt((n) => n + 1) }
}
