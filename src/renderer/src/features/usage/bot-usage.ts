import { useEffect, useRef, useState } from 'react'
import { partsTotal, type TokenParts } from '@shared/usage'
import { readUsageHosts } from '@renderer/lib/usage-reads'
import { hostAt } from '@renderer/lib/host'
import type { UsagePage } from '@renderer/stores/usage'
import {
  addInto,
  matchesAgentFilter,
  metricValue,
  ZERO,
  type AgentFilter,
  type BreakdownRow,
  type Metric,
} from './model'

export interface BotUsage {
  id: string
  name: string
  parts: TokenParts
}

export interface BotReport {
  missing: number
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

function addBot(report: BotReport, id: string, name: string, parts: TokenParts) {
  const bot = report.bots.get(id) ?? { id, name, parts: { ...ZERO } }
  addInto(bot.parts, parts)
  addInto(report.parts, parts)
  report.bots.set(id, bot)
}

async function readBots(
  page: UsagePage,
  agent: AgentFilter,
  signal: AbortSignal,
  workflow: boolean,
): Promise<BotReport | 'update'> {
  const report: BotReport = { missing: 0, bots: new Map(), parts: { ...ZERO } }
  const { bot, scope, model, project } = page.filters
  if (bot && !!bot.workflow !== workflow) return report
  if (bot && (!workflow || bot.workflow?.stepId)) {
    for (const row of page.summary.models) {
      if (matchesAgentFilter(row.agentId, agent))
        addBot(report, bot.workflow?.stepId ?? bot.id, bot.name, row)
    }
    return report
  }
  // Ownership stays on the host. Load rankings only when the corresponding tab is open.
  const hosts = Object.entries(page.used).filter(
    ([, agents]) => agent === 'all' || agents.some((id) => matchesAgentFilter(id, agent)),
  )
  let unsupported = 0
  await readUsageHosts(hosts, signal, async ([id]) => {
    try {
      const result = await hostAt(id || null, 'usage.summary', {
        dayStarts: [],
        ...page.range,
        scope,
        ...(workflow
          ? { byWorkflow: true, ...(bot?.workflow ? { workflowTaskId: bot.workflow.taskId } : {}) }
          : { byBot: true }),
        ...(model !== null ? { model } : {}),
        ...(project !== null ? { project } : {}),
      })
      const bots = workflow
        ? result.workflowTaskId === bot?.workflow?.taskId
          ? result.workflows?.map((row) => ({ ...row, botId: row.id }))
          : undefined
        : result.bots
      if (!bots) {
        unsupported++
        report.missing++
        return
      }
      for (const row of bots) {
        if (matchesAgentFilter(row.agentId, agent) && page.used[id]?.includes(row.agentId))
          addBot(report, row.botId, row.name, row)
      }
    } catch {
      report.missing++
    }
  })
  if (hosts.length && report.missing === hosts.length) {
    if (unsupported === hosts.length) return 'update'
    throw new Error('Bot usage unavailable')
  }
  return report
}

export function useBotUsage(page: UsagePage | null, agent: AgentFilter, workflow = false) {
  const [attempt, setAttempt] = useState(0)
  const [state, setState] = useState<{ key: string; result: BotReport | 'error' | 'update' }>()
  const key = page
    ? JSON.stringify([
        page.key,
        workflow,
        page.used,
        page.range.from,
        page.range.to,
        page.filters.scope,
        page.filters.model,
        page.filters.project,
        page.filters.bot?.id,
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
      const result = await readBots(current, agent, controller.signal, workflow).catch(
        () => 'error' as const,
      )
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
  }, [key, agent, workflow])
  useEffect(() => {
    if (page) enqueue.current?.(page)
  }, [page, key])
  return { report: state?.key === key ? state.result : null, retry: () => setAttempt((n) => n + 1) }
}
