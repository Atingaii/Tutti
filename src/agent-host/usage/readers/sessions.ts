import { readdir } from 'node:fs/promises'
import path from 'node:path'
import type { AgentId } from '@shared/thread'
import { configLocations } from '../../agent-details'
import { getEnv } from '../../find-command'
import { eachLine, openLog, resumeOffset, tailHash, unchanged, zstdSource } from '../lines'
import type { LogReader, ScanContext, UsageRow } from '../model'
import type { LineFilter } from '../native'
import {
  firstText,
  parseFields,
  sessionRow,
  type SessionFormat,
  type SessionState,
} from './session-records'
import { createZCodeReader } from './zcode-cli'

function locationsFor(format: SessionFormat): LogReader['locations'] {
  return (env, home, platform = process.platform, extraPaths) => {
    const p = platform === 'win32' ? path.win32 : path.posix
    const variable = (key: string) => getEnv(env, key, platform)?.trim()
    const [folder] = configLocations(
      format,
      (key) =>
        variable(key) || (key === 'MINIMAX_DATA_DIR' ? variable('MAVIS_DATA_DIR') : undefined),
      home,
      platform,
    )
    const root = folder!.candidates[0]!
    switch (format) {
      case 'deepseek':
        return [p.join(root, 'sessions')]
      case 'minimax':
        return [p.join(root, 'v2', 'sessions')]
      case 'codebuddy':
        return [p.join(root, 'projects')]
      case 'qoder':
        return [p.join(root, 'projects'), p.join(root, 'logs', 'sessions')]
      case 'zcode':
        return [
          ...createZCodeReader().locations(env, home, platform, extraPaths),
          p.join(root, 'projects'),
        ]
    }
  }
}

function isSession(format: SessionFormat, file: string, segments: boolean) {
  const name = path.basename(file)
  if (format === 'deepseek') return name === 'session.jsonl' || name === 'session.jsonl.zstd'
  if (!name.endsWith('.jsonl')) return false
  const parent = path.basename(path.dirname(file))
  if (format === 'minimax') return name === 'messages.jsonl' || parent === 'snapshots'
  return !segments || parent === 'segments'
}

async function* files(dir: string, ctx: ScanContext, depth = 5): AsyncGenerator<string> {
  const entries = await readdir(dir, { withFileTypes: true }).catch(
    (error: NodeJS.ErrnoException) => {
      if (error.code !== 'ENOENT' && error.code !== 'ENOTDIR')
        ctx.log('warn', 'Cannot list session logs')
      return []
    },
  )
  for (const entry of entries) {
    ctx.signal.throwIfAborted()
    const file = path.join(dir, entry.name)
    if (entry.isFile()) yield file
    else if (depth > 0 && entry.isDirectory()) yield* files(file, ctx, depth - 1)
  }
}

async function initialState(format: SessionFormat, file: string): Promise<SessionState> {
  const dir = path.dirname(file)
  if (format === 'deepseek') return { session: path.basename(dir) }
  if (format === 'qoder' && path.basename(dir) === 'segments')
    return { session: path.basename(path.dirname(dir)) }
  if (format !== 'minimax') return { session: path.basename(file, '.jsonl') }
  const root = path.basename(dir) === 'snapshots' ? path.dirname(dir) : dir
  const session = path.basename(root)
  try {
    const { source, size } = await openLog(path.join(root, 'manifest.json'))
    if (size <= 65536) {
      const info = parseFields((await source.read(0, size)).toString())
      return { session: firstText(info.sessionId) ?? session, project: firstText(info.cwd) }
    }
  } catch {
    // A snapshot may precede the manifest.
  }
  return { session }
}

// DeepSeek tracks the session and request header even on lines with no usage.
// ZCode can put counters directly on an assistant message or a model_id record.
function sessionFilter(format: SessionFormat): LineFilter {
  if (format === 'deepseek')
    return { kind: 'session', terms: ['"session"', '"request/header"', '"usage"'] }
  if (format === 'zcode') return { kind: 'session', terms: ['"assistant"', '"model_id"'] }
  return { kind: 'contains', terms: ['"usage"', '"rawUsage"', '"model.response.completed"'] }
}

async function readSession(
  format: SessionFormat,
  agentId: AgentId,
  file: string,
  ctx: ScanContext,
) {
  const id = agentId + ':' + file
  const cursor = ctx.cursor(id)
  const log = await openLog(file)
  if (unchanged(cursor, log.size, log.mtimeNs)) return
  ctx.plan(1, log.size)
  try {
    const compressed =
      format === 'deepseek' &&
      log.size >= 4 &&
      (await log.source.read(0, 4)).readUInt32LE(0) === 0xfd2fb528
    const source = compressed ? zstdSource(file) : log.source
    const start = await resumeOffset(source, cursor)
    const state: SessionState =
      start && cursor?.state ? JSON.parse(cursor.state) : await initialState(format, file)
    const basename = path.basename(file)
    let rows: UsageRow[] = []
    const at = Number(log.mtimeNs / 1000000n)
    const offset = await eachLine(
      source,
      start,
      (line, end) => {
        const row = sessionRow(format, agentId, parseFields(line), state, basename + ':' + end, at)
        if (row) rows.push(row)
        if (rows.length >= 1000) {
          // Never advance past an incomplete or damaged zstd frame.
          ctx.commit(
            rows,
            cursor ?? { id, agentId, size: 0, mtimeNs: 0n, offset: 0, tail: null, state: null },
          )
          rows = []
        }
      },
      { signal: ctx.signal, filter: sessionFilter(format) },
    )
    ctx.commit(rows, {
      id,
      agentId,
      size: log.size,
      mtimeNs: log.mtimeNs,
      offset,
      tail: await tailHash(source, offset),
      state: JSON.stringify(state),
    })
  } finally {
    ctx.done(log.size)
  }
}

export function sessionReader(format: SessionFormat, agentId: AgentId = format): LogReader {
  const locations = locationsFor(format)
  return {
    agentId,
    locations,
    forAgent: (id) => sessionReader(format, id),
    async scan(ctx) {
      const roots = locations(ctx.env, ctx.home, ctx.platform)
      let found = false
      let failure: Error | undefined
      if (format === 'zcode') {
        try {
          roots.splice(0, roots.length - 1)
          found = await createZCodeReader(agentId).scan(ctx)
        } catch {
          ctx.signal.throwIfAborted()
          failure = new Error('Could not read the ZCode usage database')
        }
      }
      for (const [index, root] of roots.entries()) {
        for await (const file of files(root, ctx)) {
          if (!isSession(format, file, index === 1)) continue
          found = true
          try {
            await readSession(format, agentId, file, ctx)
          } catch {
            ctx.signal.throwIfAborted()
            failure ??= new Error('Could not read one or more session logs')
          }
        }
      }
      if (failure) throw failure
      return found
    },
  }
}
