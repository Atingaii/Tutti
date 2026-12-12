import { stat } from 'node:fs/promises'
import { DatabaseSync } from 'node:sqlite'
import { setImmediate } from 'node:timers/promises'
import type { AgentId } from '@shared/thread'
import { unchanged } from '../lines'
import type { ScanContext, UsageRow } from '../model'
import { sessionRow } from './session-records'

// Only individual model calls count. The turn ledger and rollouts repeat these calls.
const columns = [
  'id',
  'session_id',
  'model_id',
  'started_at',
  'completed_at',
  'input_tokens',
  'output_tokens',
  'cache_read_input_tokens',
  'cache_creation_input_tokens',
  'reasoning_tokens',
  'computed_total_tokens',
]

export async function scanZcodeDb(
  ctx: ScanContext,
  agentId: AgentId,
  file: string,
): Promise<boolean> {
  const db = await stat(file, { bigint: true }).catch((e: NodeJS.ErrnoException) => {
    if (e.code === 'ENOENT' || e.code === 'ENOTDIR') return null
    throw e
  })
  if (!db?.isFile()) return false
  const wal = await stat(file + '-wal', { bigint: true }).catch(() => null)
  const size = Number(db.size + (wal?.size ?? 0n))
  const mtimeNs = wal && wal.mtimeNs > db.mtimeNs ? wal.mtimeNs : db.mtimeNs
  const id = agentId + ':' + file
  const previous = ctx.cursor(id)
  if (unchanged(previous, size, mtimeNs)) return true
  const source = new DatabaseSync(file, { readOnly: true })
  ctx.plan(1, size)
  try {
    source.exec('PRAGMA trusted_schema=OFF; PRAGMA busy_timeout=1000')
    const present = new Set(
      source
        .prepare('PRAGMA table_info(model_usage)')
        .all()
        .map((row) => row.name),
    )
    if (!present.has('id') || !present.has('model_id')) return false
    const names = columns.filter((c) => present.has(c)).map((c) => 'm.' + c)
    const sessions = source
      .prepare('PRAGMA table_info(session)')
      .all()
      .map((row) => row.name)
    const join =
      present.has('session_id') && sessions.includes('id') && sessions.includes('directory')
    if (join) names.push('s.directory')
    const query =
      'SELECT ' +
      names.join(',') +
      ' FROM model_usage m' +
      (join ? ' LEFT JOIN session s ON s.id=m.session_id' : '')
    const cursor = { id, agentId, size, mtimeNs, offset: 0, tail: null, state: null }
    let rows: UsageRow[] = []
    // A call may settle long after insertion. Recheck changed databases in bounded batches,
    // marking the scan complete only after the last batch.
    for (const record of source.prepare(query).iterate()) {
      ctx.signal.throwIfAborted()
      const row = sessionRow(
        'zcode',
        agentId,
        record,
        { session: 'unknown' },
        String(record.id),
        Number(mtimeNs / 1000000n),
      )
      if (row) rows.push(row)
      if (rows.length >= 1000) {
        ctx.commit(rows, previous ?? { ...cursor, size: 0, mtimeNs: 0n })
        rows = []
        await setImmediate()
      }
    }
    ctx.commit(rows, cursor)
    return true
  } finally {
    source.close()
    ctx.done(size)
  }
}
