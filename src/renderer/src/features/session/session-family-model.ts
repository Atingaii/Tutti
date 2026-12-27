import { isActivelyRunning } from '@shared/agent-host'
import type { TFunction } from 'i18next'
import type { SessionSummary, SessionUsageItem } from '@shared/agent-host'
import {
  FINISHED_FILTER_THRESHOLD,
  FINISHED_PAGE_SIZE,
  archivableFinishedCount,
  currentAndAncestorIds,
  familyMemberStatus,
  filterFinishedSubagents,
  isActiveFamilyMemberStatus,
  isFinishedFamilyMember,
  isFinishedSubagent,
  paginateFinishedSubagents,
  partitionFamilyMembers,
  type FamilyMemberStatus,
} from '@shared/session-family-finished'
import { subagentRunning } from '@shared/session-groups'
import type { SessionUsage, SessionUsageCost } from '@shared/thread'
import {
  hasValidSessionCost,
  rollupSessionCosts,
  type CurrencyAmount,
  type SessionCostRollup,
} from '@shared/turn-usage'
import { hostAt } from '@renderer/lib/host'
import { childSummaries, hostOfSession } from '@renderer/stores/sessions'

export type { CurrencyAmount }

export type { FamilyMemberStatus }
export {
  FINISHED_FILTER_THRESHOLD,
  FINISHED_PAGE_SIZE,
  archivableFinishedCount,
  currentAndAncestorIds,
  familyMemberStatus,
  filterFinishedSubagents,
  isActiveFamilyMemberStatus,
  isFinishedFamilyMember,
  isFinishedSubagent,
  paginateFinishedSubagents,
  partitionFamilyMembers,
}
export interface SessionFamilyMember {
  summary: SessionSummary
  /** Nesting depth under the family root (0 for root, 1 for direct children, etc.). */
  depth: number
  isRoot: boolean
  isCurrent: boolean
  isDirectParent: boolean
  status: FamilyMemberStatus
}

export interface FamilyActivity {
  waitingCount: number
  errorCount: number
  runningCount: number
  backgroundCount: number
  startingCount: number
  hasActive: boolean
}

export interface SessionFamily {
  root: SessionSummary
  current: SessionSummary
  /** Direct parent of `current` when present in the store; null for root sessions. */
  parent: SessionSummary | null
  members: SessionFamilyMember[]
  /** Number of descendants under the family root (`members.length - 1`). */
  childCount: number
  activity: FamilyActivity
}

export type UsageLoadState = 'ready' | 'loading' | 'pending' | 'error'

export interface MemberUsageState {
  loadState: UsageLoadState
  usage: SessionUsage | null
}

export interface FamilyUsageRollup {
  memberCount: number
  loadingCount: number
  errorCount: number
  tokens: {
    /** Sum of known `tokens.total`, or null when no member has known token data. */
    total: number | null
    /** Sum of known total input (`input + cacheRead + cacheWrite`), or null when none. */
    input: number | null
    /** Sum of known `tokens.output`, or null when none. */
    output: number | null
    /** Sum of known `tokens.cacheRead`, or null when no member reported cache reads. */
    cacheRead: number | null
    /** Sum of known `tokens.cacheWrite`, or null when no member reported cache writes. */
    cacheWrite: number | null
    knownCount: number
    missingCount: number
    partial: boolean
  }
  cost: SessionCostRollup
  /** Settled members missing both token totals and cost data. */
  missingBothCount: number
  /** True when the exact same settled subset is missing both tokens and cost. */
  sameMissingSet: boolean
}

/** Aggregates active/waiting/error counts across family members. */
export function summarizeFamilyActivity(
  members: readonly Pick<SessionFamilyMember, 'status'>[],
): FamilyActivity {
  let waitingCount = 0
  let errorCount = 0
  let runningCount = 0
  let backgroundCount = 0
  let startingCount = 0
  for (const member of members) {
    switch (member.status) {
      case 'waiting':
        waitingCount++
        break
      case 'error':
        errorCount++
        break
      case 'running':
        runningCount++
        break
      case 'background':
        backgroundCount++
        break
      case 'starting':
        startingCount++
        break
      default:
        break
    }
  }
  return {
    waitingCount,
    errorCount,
    runningCount,
    backgroundCount,
    startingCount,
    hasActive: waitingCount > 0 || runningCount > 0 || backgroundCount > 0 || startingCount > 0,
  }
}

function compareSiblingOrder(a: SessionSummary, b: SessionSummary): number {
  if (a.createdAt !== b.createdAt) return a.createdAt - b.createdAt
  return a.id.localeCompare(b.id)
}

const EMPTY_FAMILY_MEMBERS: readonly SessionSummary[] = Object.freeze([])

/**
 * Selects only the summaries belonging to `currentId`'s family (or a shared empty array for
 * standalone sessions). Used with `useShallow` so unrelated session updates do not re-render
 * `SessionHeader`.
 */
export function selectSessionFamilyMembers(
  byId: Readonly<Record<string, SessionSummary>>,
  currentId: string,
): readonly SessionSummary[] {
  const current = byId[currentId]
  if (!current) return EMPTY_FAMILY_MEMBERS

  const hasParent = Boolean(current.parentId && byId[current.parentId])
  if (!hasParent && childSummaries(byId, current.id).length === 0) return EMPTY_FAMILY_MEMBERS

  const ancestors = new Set<string>([current.id])
  let root = current
  while (root.parentId && byId[root.parentId] && !ancestors.has(root.parentId)) {
    root = byId[root.parentId]!
    ancestors.add(root.id)
  }

  const rootArchived = root.archivedAt !== null
  const includeMember = (candidate: SessionSummary): boolean => {
    if (candidate.prepared && candidate.id !== current.id) return false
    if (!rootArchived && candidate.archivedAt !== null && !ancestors.has(candidate.id)) {
      return false
    }
    return true
  }

  const out: SessionSummary[] = []
  const visited = new Set<string>()
  const visit = (node: SessionSummary): void => {
    if (visited.has(node.id)) return
    visited.add(node.id)
    out.push(node)
    const rawKids = childSummaries(byId, node.id)
    if (rawKids.length === 0) return
    const kids = rawKids.length > 1 ? [...rawKids].sort(compareSiblingOrder) : rawKids
    for (const child of kids) {
      if (includeMember(child)) visit(child)
    }
  }
  visit(root)

  return out.length <= 1 ? EMPTY_FAMILY_MEMBERS : out
}

/** Builds a `SessionFamily` from the pre-selected family member summaries. */
export function buildSessionFamily(
  summaries: readonly SessionSummary[],
  currentId: string,
): SessionFamily | null {
  if (summaries.length <= 1) return null
  const byId: Record<string, SessionSummary> = {}
  for (const item of summaries) byId[item.id] = item
  const current = byId[currentId]
  if (!current) return null

  const root = summaries[0]!
  const childrenByParent = new Map<string, SessionSummary[]>()
  for (const candidate of summaries) {
    if (!candidate.parentId || !(candidate.parentId in byId)) continue
    let list = childrenByParent.get(candidate.parentId)
    if (!list) {
      list = []
      childrenByParent.set(candidate.parentId, list)
    }
    list.push(candidate)
  }
  for (const list of childrenByParent.values()) {
    if (list.length > 1) list.sort(compareSiblingOrder)
  }

  const members: SessionFamilyMember[] = []
  const visited = new Set<string>()
  const visit = (node: SessionSummary, depth: number): void => {
    if (visited.has(node.id)) return
    visited.add(node.id)
    const isCurrent = node.id === current.id
    members.push({
      summary: node,
      depth,
      isRoot: node.id === root.id,
      isCurrent,
      isDirectParent: current.parentId === node.id,
      status: familyMemberStatus(node, isCurrent),
    })
    const kids = childrenByParent.get(node.id)
    if (!kids) return
    for (const child of kids) {
      visit(child, depth + 1)
    }
  }
  visit(root, 0)

  if (members.length <= 1) return null

  const parent = current.parentId ? (byId[current.parentId] ?? null) : null
  return {
    root,
    current,
    parent,
    members,
    childCount: members.length - 1,
    activity: summarizeFamilyActivity(members),
  }
}

/**
 * Resolves the session family containing `currentId`: walks up `parentId` to the root, then lists
 * the root and its descendants in creation order (DFS). Returns null for standalone sessions.
 */
export function resolveSessionFamily(
  byId: Readonly<Record<string, SessionSummary>>,
  currentId: string,
): SessionFamily | null {
  const members = selectSessionFamilyMembers(byId, currentId)
  return buildSessionFamily(members, currentId)
}

/** Window occupancy is independent of cumulative tokens and billable usage. */
export function contextShare(usage: SessionUsage | null | undefined): number | null {
  if (!usage || usage.pending || !Number.isFinite(usage.used) || !Number.isFinite(usage.size))
    return null
  return usage.used > 0 && usage.size > 0 ? usage.used / usage.size : null
}

/** Whether `usage` carries valid numeric token totals (explicit `0` counts as known). */
export function hasKnownTokens(usage: SessionUsage | null | undefined): boolean {
  const tok = usage?.tokens
  return (
    tok !== null &&
    tok !== undefined &&
    Number.isFinite(tok.total) &&
    Number.isFinite(tok.input) &&
    Number.isFinite(tok.output)
  )
}

/** Whether `usage` carries a valid cost figure (explicit `0` counts as known). */
export function hasKnownCost(usage: SessionUsage | null | undefined): boolean {
  return hasValidSessionCost(usage?.cost)
}

/** 判断会话费用是否来自内置价目表估算兜底（未携带 `source` 的旧数据兼容视为实报）。 */
export function isEstimatedCost(usage: SessionUsage | null | undefined): boolean {
  return hasKnownCost(usage) && usage?.cost?.source === 'estimated'
}

/** 判断会话估算费用是否仅覆盖部分轮次/模型（存在无定价轮次或模型）。 */
export function isPartialEstimatedCost(usage: SessionUsage | null | undefined): boolean {
  return isEstimatedCost(usage) && usage?.cost?.partial === true
}

/** 格式化单会话费用：估算兜底标 `≈ ` 前缀，协议层实报直接展示金额。 */
export function formatMemberCost(
  cost: SessionUsageCost,
  formatMoney: (amount: number, currency: string) => string,
): string {
  const formatted = formatMoney(cost.amount, cost.currency)
  return cost.source === 'estimated' ? `\u2248 ${formatted}` : formatted
}

/** 格式化同组各币种总费用：仅对包含估算兜底的币种加 `≈ ` 前缀，纯实报币种不加前缀。 */
export function formatFamilyCostTotals(
  totals: readonly CurrencyAmount[],
  formatMoney: (amount: number, currency: string) => string,
): string {
  return totals
    .map((item) => {
      const formatted = formatMoney(item.amount, item.currency)
      return item.estimated ? `\u2248 ${formatted}` : formatted
    })
    .join(' + ')
}

/** 生成同组费用卡片副标题，清晰区分「实报 + 估算混合」与「全部按价目表估算」口径；纯实报返回 null。 */
export function familyCostRollupSubtitle(
  t: TFunction<'session'>,
  cost: FamilyUsageRollup['cost'],
): string | null {
  if (cost.estimatedCount <= 0) return null
  if (cost.reportedCount > 0) {
    return t('sessionFamily.usage.costSourceMixed', {
      reported: cost.reportedCount,
      estimated: cost.estimatedCount,
    })
  }
  return t('sessionFamily.usage.costSourceEstimatedOnly')
}

/** 生成面板底部的估算口径提示语，以及部分轮次/模型无定价时的补充说明。 */
export function familyEstimatedCostNotes(
  t: TFunction<'session'>,
  cost: FamilyUsageRollup['cost'],
): { estimated: string | null; partialEstimated: string | null } {
  return {
    estimated: cost.estimatedCount > 0 ? t('sessionFamily.usage.estimatedNote') : null,
    partialEstimated:
      cost.partialEstimatedCount > 0
        ? t('sessionFamily.usage.partialEstimatedNote', { count: cost.partialEstimatedCount })
        : null,
  }
}

/** 生成同组用量顶部缺失或加载状态说明文案。 */
export function familyRollupNotice(
  t: TFunction<'session'>,
  rollup: FamilyUsageRollup,
): string | null {
  if (rollup.loadingCount > 0) {
    return t('sessionFamily.usage.loading', { count: rollup.loadingCount })
  }
  const tokensMissing = rollup.tokens.missingCount
  const costMissing = rollup.cost.missingCount
  if (tokensMissing === 0 && costMissing === 0) return null

  const noTokensAtAll = rollup.tokens.knownCount === 0
  const noCostAtAll = rollup.cost.knownCount === 0
  if (noTokensAtAll && noCostAtAll) {
    if (rollup.errorCount === rollup.memberCount) {
      return t('sessionFamily.usage.loadFailed')
    }
    return t('sessionFamily.usage.allUnavailable')
  }

  if (rollup.sameMissingSet && tokensMissing > 0) {
    return t('sessionFamily.usage.missingBoth', { count: tokensMissing })
  }
  if (tokensMissing > 0 && costMissing === 0) {
    return t('sessionFamily.usage.missingTokens', { count: tokensMissing })
  }
  if (costMissing > 0 && tokensMissing === 0) {
    return t('sessionFamily.usage.missingCost', { count: costMissing })
  }
  return t('sessionFamily.usage.missingMixed', {
    tokensCount: tokensMissing,
    costCount: costMissing,
  })
}

/** 生成单行会话用量悬浮提示文本，清晰标明实报金额与内置价目表估算口径。 */
export function formatMemberUsageTooltip(
  t: TFunction<'session'>,
  usageState: MemberUsageState,
  formatters: {
    exactCount: (n: number) => string
    money: (amount: number, currency: string) => string
  },
): string | undefined {
  if (usageState.loadState === 'pending') return t('sessionFamily.usage.awaitingUsage')
  if (usageState.loadState === 'loading') return t('sessionFamily.usage.loadingRow')
  if (usageState.loadState === 'error') return t('sessionFamily.usage.rowLoadFailed')
  const usage = usageState.usage
  const tokOk = hasKnownTokens(usage)
  const costOk = hasKnownCost(usage)
  if (!tokOk && !costOk) {
    if (!usage || contextShare(usage) === null) return t('sessionFamily.usage.rowUnavailable')
    return t('sessionFamily.usage.rowContext', {
      used: formatters.exactCount(usage.used),
      size: formatters.exactCount(usage.size),
    })
  }

  const parts: string[] = []
  if (tokOk && usage?.tokens) {
    const input = sessionTotalInput(usage) ?? usage.tokens.input
    parts.push(
      t('sessionFamily.usage.rowTokensDetail', {
        total: formatters.exactCount(usage.tokens.total),
        input: formatters.exactCount(input),
        output: formatters.exactCount(usage.tokens.output),
      }),
    )
  } else {
    parts.push(t('sessionFamily.usage.tokensUnavailable'))
  }
  if (costOk && usage?.cost) {
    const formattedCost = formatMemberCost(usage.cost, formatters.money)
    if (isPartialEstimatedCost(usage)) {
      parts.push(t('sessionFamily.usage.rowCostEstimatedPartial', { cost: formattedCost }))
    } else if (isEstimatedCost(usage)) {
      parts.push(t('sessionFamily.usage.rowCostEstimated', { cost: formattedCost }))
    } else {
      parts.push(formattedCost)
    }
  } else {
    parts.push(t('sessionFamily.usage.costUnavailable'))
  }
  if (usage?.reportedCost) {
    const { amount, currency } = usage.reportedCost
    parts.push(
      t('sessionFamily.usage.rowReportedCost', { cost: formatters.money(amount, currency) }),
    )
  }
  return parts.join(' \u00b7 ')
}

/** Total input tokens of a session (`input + cacheRead + cacheWrite`), matching per-session UI. */
export function sessionTotalInput(usage: SessionUsage): number | null {
  if (!hasKnownTokens(usage) || !usage.tokens) return null
  return usage.tokens.input + (usage.tokens.cacheRead ?? 0) + (usage.tokens.cacheWrite ?? 0)
}

/**
 * Rolls up verifiable tokens and cost across all members of a session family.
 * Missing or failed member data is tracked explicitly and NEVER treated as zero.
 */
export function rollupFamilyUsage(
  members: readonly Pick<SessionFamilyMember, 'summary'>[],
  usageById: Readonly<Record<string, MemberUsageState>>,
): FamilyUsageRollup {
  let loadingCount = 0
  let errorCount = 0

  let tokensKnown = 0
  let tokensMissing = 0
  let totalTokens = 0
  let totalInput = 0
  let totalOutput = 0
  let cacheReadKnown = 0
  let totalCacheRead = 0
  let cacheWriteKnown = 0
  let totalCacheWrite = 0

  const settledCosts: (SessionUsageCost | null | undefined)[] = []
  let missingBoth = 0

  for (const member of members) {
    const entry = usageById[member.summary.id] ?? { loadState: 'ready', usage: null }
    if (entry.loadState === 'loading') {
      loadingCount++
      continue
    }
    if (entry.loadState === 'error') {
      errorCount++
      tokensMissing++
      settledCosts.push(null)
      missingBoth++
      continue
    }

    const usage = entry.usage
    const tokOk = hasKnownTokens(usage)
    const costOk = hasKnownCost(usage)

    if (tokOk && usage?.tokens) {
      const tok = usage.tokens
      tokensKnown++
      totalTokens += tok.total
      totalInput += tok.input + (tok.cacheRead ?? 0) + (tok.cacheWrite ?? 0)
      totalOutput += tok.output
      if (tok.cacheRead !== null && Number.isFinite(tok.cacheRead)) {
        cacheReadKnown++
        totalCacheRead += tok.cacheRead
      }
      if (tok.cacheWrite !== null && Number.isFinite(tok.cacheWrite)) {
        cacheWriteKnown++
        totalCacheWrite += tok.cacheWrite
      }
    } else {
      tokensMissing++
    }

    settledCosts.push(costOk ? usage?.cost : null)

    if (!tokOk && !costOk) {
      missingBoth++
    }
  }

  const cost = rollupSessionCosts(settledCosts)

  return {
    memberCount: members.length,
    loadingCount,
    errorCount,
    tokens: {
      total: tokensKnown > 0 ? totalTokens : null,
      input: tokensKnown > 0 ? totalInput : null,
      output: tokensKnown > 0 ? totalOutput : null,
      cacheRead: cacheReadKnown > 0 ? totalCacheRead : null,
      cacheWrite: cacheWriteKnown > 0 ? totalCacheWrite : null,
      knownCount: tokensKnown,
      missingCount: tokensMissing,
      partial: tokensKnown > 0 && tokensMissing > 0,
    },
    cost,
    missingBothCount: missingBoth,
    sameMissingSet: tokensMissing === cost.missingCount && tokensMissing === missingBoth,
  }
}

export type FamilyUsageFetcher = (
  hostId: string | null,
  sessionIds: string[],
) => Promise<{ sessions: SessionUsageItem[] }>

const defaultFetcher: FamilyUsageFetcher = (hostId, sessionIds) =>
  hostAt(hostId, 'sessions.usages', { sessionIds })

/**
 * Fetches live or stored usages for every member in the family, grouped by host so both local and
 * remote hosts work. Any host failure marks only that host's members as `error` rather than zero.
 */
export async function fetchFamilyUsages(
  members: readonly Pick<SessionFamilyMember, 'summary'>[],
  fetcher: FamilyUsageFetcher = defaultFetcher,
): Promise<Record<string, MemberUsageState>> {
  const byHost = new Map<string | null, string[]>()
  for (const member of members) {
    const hostId = hostOfSession(member.summary)
    let list = byHost.get(hostId)
    if (!list) {
      list = []
      byHost.set(hostId, list)
    }
    list.push(member.summary.id)
  }

  const out: Record<string, MemberUsageState> = {}
  await Promise.all(
    [...byHost].map(async ([hostId, sessionIds]) => {
      try {
        const { sessions } = await fetcher(hostId, sessionIds)
        const returned = new Map<string, SessionUsage | null>()
        for (const item of sessions) {
          returned.set(item.sessionId, item.usage)
        }
        for (const id of sessionIds) {
          out[id] = { loadState: 'ready', usage: returned.get(id) ?? null }
        }
      } catch {
        for (const id of sessionIds) {
          out[id] = { loadState: 'error', usage: null }
        }
      }
    }),
  )
  return out
}

export function selectFamilyMember(
  member: SessionFamilyMember,
  actions: {
    onClose: () => void
    open: (session: SessionSummary, back: boolean) => void
  },
): void {
  actions.onClose()
  if (!member.isCurrent) actions.open(member.summary, member.isDirectParent)
}

export interface FamilyMemberPartition {
  /** Root, active children (running/waiting/starting/background), current session, and their ancestors. */
  primary: SessionFamilyMember[]
  /** Folded finished/inactive non-root members ordered newest-finished-first (`updatedAt` descending). */
  finished: SessionFamilyMember[]
  /** Number of non-root members currently waiting, running, starting, or working in background. */
  activeChildCount: number
}

export type FamilyTriggerTone =
  'waiting' | 'running' | 'background' | 'error' | 'subagents' | 'default'

export interface FamilyTriggerSummary {
  tone: FamilyTriggerTone
  primaryCount: number
  running: number
  runningSubagents: number
}

// A sub-session has its own sub-agent tree. Only the root's tree drives its counter.
// https://github.com/KettuAI/Kettu/blob/v0.1.110/src/renderer/src/features/session/session-family-model.ts
export function summarizeFamilyTrigger(family: SessionFamily): FamilyTriggerSummary {
  const children = family.members.filter((member) => !member.isRoot)
  const activity = summarizeFamilyActivity(children)
  const tree = new Set([family.root.id])
  let runningSubagents = 0
  let runningChildren = 0
  for (const { summary } of children) {
    const active = subagentRunning(summary)
    if (active) runningChildren++
    if (summary.origin === 'subagent' && summary.parentId && tree.has(summary.parentId)) {
      tree.add(summary.id)
      if (active) runningSubagents++
    }
  }
  const running = runningSubagents || runningChildren
  const summary = (tone: FamilyTriggerTone, primaryCount: number): FamilyTriggerSummary => ({
    running,
    runningSubagents,
    primaryCount,
    tone,
  })
  if (activity.waitingCount) return summary('waiting', activity.waitingCount)
  const active = activity.runningCount + activity.startingCount
  if (active) return summary('running', running || active)
  if (activity.backgroundCount) return summary('background', activity.backgroundCount)
  if (activity.errorCount) return summary('error', activity.errorCount)
  return summary(tree.size === family.members.length ? 'subagents' : 'default', family.childCount)
}

export function runningText(t: TFunction<'session'>, summary: FamilyTriggerSummary): string {
  return summary.runningSubagents
    ? t('sessionFamily.activity.subagentsRunning', { count: summary.runningSubagents })
    : t('sessionFamily.activity.running', { count: summary.running })
}

export function parentChipText(t: TFunction<'session'>, summary: FamilyTriggerSummary): string {
  switch (summary.tone) {
    case 'waiting':
      return t('sessionFamily.activity.waiting', { count: summary.primaryCount })
    case 'running':
      return runningText(t, summary)
    case 'background':
      return t('sessionFamily.activity.active', { count: summary.primaryCount })
    case 'error':
      return t('sessionFamily.activity.error', { count: summary.primaryCount })
    case 'subagents':
      return t('sessionFamily.subagentCount', { count: summary.primaryCount })
    case 'default':
      return t('sessionFamily.subSessionCount', { count: summary.primaryCount })
  }
}

// A ledger snapshot pairs cost with its exact token set. Older hosts only supply turn
// estimates, so keep live measurements unless an explicit zero would mask an estimate.
export function mergeFamilyUsageSources(
  members: readonly Pick<SessionFamilyMember, 'summary'>[],
  liveById: Readonly<Record<string, SessionUsage | null>>,
  fetchedById: Readonly<Record<string, MemberUsageState>>,
  loading: boolean,
): Record<string, MemberUsageState> {
  const merged: Record<string, MemberUsageState> = {}
  for (const member of members) {
    const id = member.summary.id
    if (Object.hasOwn(liveById, id)) {
      const liveUsage = liveById[id] ?? null
      const hasFetched = Object.hasOwn(fetchedById, id)
      const fetched = hasFetched ? fetchedById[id] : undefined
      const fetchedUsage = fetched?.loadState === 'ready' ? fetched.usage : null
      // The usage worker chose one source for both tokens and cost. A live session can
      // carry an explicit zero charge even when its API usage has a nonzero value.
      if (
        fetchedUsage?.accountedBy ||
        (isEstimatedCost(fetchedUsage) && liveUsage?.cost?.amount === 0)
      ) {
        merged[id] = { loadState: 'ready', usage: fetchedUsage }
      } else if (hasKnownCost(liveUsage)) {
        merged[id] = {
          loadState: 'ready',
          usage:
            liveUsage && !hasKnownTokens(liveUsage) && fetchedUsage?.tokens
              ? { ...liveUsage, tokens: fetchedUsage.tokens }
              : liveUsage,
        }
      } else if (fetchedUsage && hasKnownCost(fetchedUsage)) {
        merged[id] = {
          loadState: 'ready',
          usage: liveUsage
            ? {
                ...liveUsage,
                cost: fetchedUsage.cost,
                tokens: hasKnownTokens(liveUsage) ? liveUsage.tokens : fetchedUsage.tokens,
              }
            : fetchedUsage,
        }
      } else if (!liveUsage && !hasFetched && loading) {
        merged[id] = { loadState: 'loading', usage: null }
      } else if (
        fetchedUsage &&
        !hasKnownTokens(liveUsage) &&
        (hasKnownTokens(fetchedUsage) || (!liveUsage?.pending && contextShare(liveUsage) === null))
      ) {
        merged[id] = { loadState: 'ready', usage: fetchedUsage }
      } else {
        merged[id] = { loadState: 'ready', usage: liveUsage }
      }
    } else if (Object.hasOwn(fetchedById, id)) {
      merged[id] = fetchedById[id]!
    } else if (loading) {
      merged[id] = { loadState: 'loading', usage: null }
    } else {
      merged[id] = { loadState: 'ready', usage: null }
    }
    const selected = merged[id]
    if (
      selected?.loadState === 'ready' &&
      !selected.usage?.accountedBy &&
      !hasKnownTokens(selected.usage) &&
      (!selected.usage?.cost || selected.usage.cost.amount === 0) &&
      contextShare(selected.usage) === null &&
      isActivelyRunning(member.summary)
    ) {
      // An initial zero before the first measurement is not a settled free request.
      merged[id] = { loadState: 'pending', usage: null }
    }
  }
  return merged
}
