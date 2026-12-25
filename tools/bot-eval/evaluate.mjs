import assert from 'node:assert/strict'
import { readFile } from 'node:fs/promises'

const input = process.argv[2] ?? new URL('./synthetic.json', import.meta.url)
const replay = JSON.parse(await readFile(input, 'utf8'))
assert(['synthetic', 'authorized-redacted'].includes(replay.source), 'Specify the replay source')
assert(replay.conditions && replay.tasks?.length, 'Missing replay conditions or tasks')
assert(new Set(replay.tasks.map((t) => t.id)).size === replay.tasks.length, 'Duplicate task')
const ratio = (n, d) => (d ? n / d : null)

function measure(task, mode) {
  const events = task[mode]
  assert(
    task.id &&
      task.goal &&
      Array.isArray(task.required) &&
      task.required.length &&
      Array.isArray(events) &&
      events.length,
    'Incomplete pair',
  )
  let clock = 0
  let firstReport
  let qualifiedAt
  let calls = 0
  let tokens = 0
  let followUps = 0
  let duplicates = 0
  let completions = 0
  let falseCompletions = 0
  let unverifiedCompletions = 0
  const sessions = new Set()
  const executions = new Set()
  const passed = new Map()
  for (const event of events) {
    const { at, type } = event
    assert(Number.isSafeInteger(at) && at >= clock, 'Bad event time')
    clock = at
    switch (type) {
      case 'call':
        calls++
        if (event.tokens == null) tokens = null
        else {
          assert(Number.isSafeInteger(event.tokens) && event.tokens >= 0, 'Bad token count')
          if (tokens !== null) tokens += event.tokens
        }
        break
      case 'follow-up':
        followUps++
        break
      case 'open':
        assert(event.session, 'Missing session')
        sessions.add(event.session)
        break
      case 'execute':
        assert(event.intent, 'Missing execution intent')
        if (executions.has(event.intent)) duplicates++
        executions.add(event.intent)
        break
      case 'report':
        firstReport ??= at
        break
      case 'check':
        assert(
          firstReport !== undefined && event.version && Array.isArray(event.passed),
          'Missing independent checks',
        )
        passed.set(
          event.version,
          task.required.every((id) => event.passed.includes(id)),
        )
        break
      case 'complete':
        assert(event.version, 'Missing reported version')
        completions++
        if (!passed.has(event.version)) unverifiedCompletions++
        else if (!passed.get(event.version)) falseCompletions++
        break
      case 'accept':
        assert(
          passed.get(event.version) && qualifiedAt === undefined,
          'Invalid or duplicate acceptance',
        )
        qualifiedAt = at
        break
      default:
        throw new Error('Unknown replay event')
    }
  }
  return {
    id: task.id,
    qualified: qualifiedAt !== undefined,
    followUps,
    openedSessions: sessions.size,
    completions,
    falseCompletions,
    unverifiedCompletions,
    falseCompletionRate: ratio(falseCompletions, completions - unverifiedCompletions),
    duplicates,
    calls,
    tokens: calls ? tokens : null,
    reportToAcceptanceMs: qualifiedAt === undefined ? null : qualifiedAt - firstReport,
  }
}

function summarize(mode) {
  const rows = replay.tasks.map((task) => measure(task, mode))
  const accepted = rows.filter((row) => row.qualified)
  const sum = (key, subset = rows) => subset.reduce((n, row) => n + row[key], 0)
  const perDelivery = (key) => ratio(sum(key, accepted), accepted.length)
  const missingTokens = rows.filter((row) => row.tokens === null).length
  return {
    model: replay.models?.[mode] ?? null,
    tasks: rows.length,
    qualified: accepted.length,
    followUpsPerQualified: perDelivery('followUps'),
    openedSessionsPerQualified: perDelivery('openedSessions'),
    meanReportToAcceptanceMs: perDelivery('reportToAcceptanceMs'),
    completions: sum('completions'),
    falseCompletions: sum('falseCompletions'),
    unverifiedCompletions: sum('unverifiedCompletions'),
    falseCompletionRate: ratio(
      sum('falseCompletions'),
      sum('completions') - sum('unverifiedCompletions'),
    ),
    duplicateExecutions: sum('duplicates'),
    calls: sum('calls'),
    missingTokenRows: missingTokens,
    tokens: missingTokens ? null : sum('tokens'),
    rows,
  }
}

console.log(
  JSON.stringify(
    {
      source: replay.source,
      conditions: replay.conditions,
      baseline: summarize('baseline'),
      enhanced: summarize('enhanced'),
    },
    null,
    2,
  ),
)
