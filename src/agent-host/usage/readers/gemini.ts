// Adapted from https://github.com/KettuAI/Kettu/blob/v0.1.109/src/agent-host/usage/readers/gemini.ts

import type { Dirent } from 'node:fs'
import { readdir, realpath, stat } from 'node:fs/promises'
import path from 'node:path'
import type { Platform } from '@shared/platform'
import type { AgentId } from '@shared/thread'
import { configLocations } from '../../agent-details'
import { getEnv } from '../../find-command'
import { pathKey } from '../../paths'
import { fileSource, unchanged } from '../lines'
import { normalizeModel, type LogReader, type ScanContext, type UsageRow } from '../model'
import { firstText, parseFields } from './session-records'

const MAX_FILE_BYTES = 64 * 1024 * 1024
type Fields = Record<string, unknown>

interface Transcript {
  file: string
  project: string | null
  parentSession?: string
}

function object(value: unknown): value is Fields {
  return value !== null && typeof value === 'object' && !Array.isArray(value)
}

function count(value: unknown): number {
  return typeof value === 'number' && Number.isSafeInteger(value) && value > 0 ? value : 0
}

export function geminiTmpFolder(
  env: ScanContext['env'],
  home: string,
  platform: Platform = process.platform,
): string {
  const folder = configLocations(
    'gemini',
    (name) => getEnv(env, name, platform)?.trim(),
    home,
    platform,
  ).find((item) => item.id === 'folder')?.candidates[0]
  const p = platform === 'win32' ? path.win32 : path.posix
  return p.join(folder ?? p.join(home, '.gemini'), 'tmp')
}

const locations: LogReader['locations'] = (env, home, platform = process.platform, extraPaths) => {
  const p = platform === 'win32' ? path.win32 : path.posix
  const roots = new Set([geminiTmpFolder(env, home, platform)])
  for (const extra of extraPaths ?? []) {
    if (extra.trim()) roots.add(p.resolve(home, extra.trim()))
  }
  return [...roots]
}

function missing(error: unknown): boolean {
  const code = (error as NodeJS.ErrnoException).code
  return code === 'ENOENT' || code === 'ENOTDIR'
}

async function entries(folder: string, ctx: ScanContext): Promise<Dirent[] | null> {
  ctx.signal.throwIfAborted()
  try {
    return await readdir(folder, { withFileTypes: true })
  } catch (error) {
    if (!missing(error)) ctx.log('warn', 'Could not list Gemini sessions')
    return null
  }
}

async function projectRoot(chats: string): Promise<string | null> {
  const file = path.join(path.dirname(chats), '.project_root')
  try {
    const info = await stat(file)
    if (!info.isFile() || info.size > 65536) return null
    const text = await fileSource(file, info.size).read(0, info.size)
    return text.toString('utf8').trim() || null
  } catch {
    return null
  }
}

async function listChats(chats: string, ctx: ScanContext): Promise<Transcript[] | null> {
  const files = await entries(chats, ctx)
  if (!files) return null
  const project = await projectRoot(chats)
  const names = new Set(files.map((entry) => entry.name))
  const out: Transcript[] = []
  for (const entry of files) {
    const file = path.join(chats, entry.name)
    if (!entry.isDirectory() && /^session-.*\.jsonl?$/.test(entry.name)) {
      // The legacy transcript can remain alongside its JSONL replacement after migration.
      if (entry.name.endsWith('.json') && names.has(entry.name + 'l')) continue
      out.push({ file, project })
    } else if (entry.isDirectory() || entry.isSymbolicLink()) {
      // Only the files directly under chats/<parent session id>/ belong to its subagents.
      for (const child of (await entries(file, ctx)) ?? []) {
        if (!child.isDirectory() && child.name.endsWith('.jsonl')) {
          out.push({ file: path.join(file, child.name), project, parentSession: entry.name })
        }
      }
    }
  }
  return out
}

async function listSessions(root: string, ctx: ScanContext): Promise<Transcript[] | null> {
  if (path.basename(root) === 'chats') return listChats(root, ctx)
  // Extra locations can point at the CLI home, .gemini, or the tmp directory itself.
  let projects = await entries(root, ctx)
  if (!projects) return null
  if (path.basename(root) !== 'tmp') {
    for (const relative of ['tmp', '.gemini/tmp']) {
      const folder = path.join(root, relative)
      const nested = await entries(folder, ctx)
      if (nested) {
        root = folder
        projects = nested
        break
      }
    }
  }
  const out: Transcript[] = []
  for (const project of projects) {
    if (!project.isDirectory() && !project.isSymbolicLink()) continue
    const files = await listChats(path.join(root, project.name, 'chats'), ctx)
    for (const file of files ?? []) out.push(file)
  }
  return out
}

/** Replay Gemini's edits before accounting for the final version of each message. */
export function parseGeminiSessionDocument(
  raw: string,
): { sessionId: string | null; messages: Fields[] } | null {
  const whole = parseFields(raw)
  if (Array.isArray(whole.messages)) {
    return {
      sessionId: firstText(whole.sessionId) ?? null,
      messages: whole.messages.filter(object),
    }
  }

  let sessionId: string | null = null
  const messages = new Map<string, Fields>()
  for (const line of raw.split('\n')) {
    const record = parseFields(line)
    const rewind = firstText(record.$rewindTo)
    if (rewind) {
      // The target itself is removed. An unknown target rewinds the entire session.
      let remove = !messages.has(rewind)
      for (const id of messages.keys()) {
        if (id === rewind) remove = true
        if (remove) messages.delete(id)
      }
      continue
    }
    const id = firstText(record.id)
    if (id) {
      messages.set(id, record)
      continue
    }
    const set = object(record.$set) ? record.$set : null
    const header = set ?? record
    sessionId = firstText(header.sessionId) ?? sessionId
    if (!Array.isArray(header.messages)) continue
    if (set) messages.clear()
    for (const item of header.messages) {
      if (!object(item)) continue
      const key = firstText(item.id)
      if (key) messages.set(key, item)
    }
  }
  return sessionId || messages.size ? { sessionId, messages: [...messages.values()] } : null
}

function sessionRows(
  raw: string,
  transcript: Transcript,
  agentId: AgentId,
  fallbackAt: number,
): UsageRow[] {
  const doc = parseGeminiSessionDocument(raw)
  if (!doc) return []
  const { file, project, parentSession } = transcript
  // Attribute the cost to the parent but keep the child's id in the request key.
  const session = doc.sessionId ?? path.basename(file, path.extname(file))
  const rows: UsageRow[] = []
  for (const [index, msg] of doc.messages.entries()) {
    if (msg.type !== 'gemini' || !object(msg.tokens)) continue
    const input = count(msg.tokens.input)
    const output = count(msg.tokens.output)
    const cached = count(msg.tokens.cached)
    const thoughts = count(msg.tokens.thoughts)
    if (!input && !output && !cached && !thoughts) continue

    // Gemini's input includes cache hits, while thoughts are separate from output.
    const cacheRead = Math.min(cached, input || cached)
    const at = typeof msg.timestamp === 'string' ? Date.parse(msg.timestamp) : NaN
    rows.push({
      key: `gemini:${session}:${firstText(msg.id) ?? `idx-${index}`}`,
      source: 'log',
      agentId,
      sessionId: parentSession ?? session,
      project,
      model: normalizeModel(firstText(msg.model)),
      at: Number.isFinite(at) ? at : fallbackAt,
      input: Math.max(0, input - cacheRead),
      output,
      reasoning: thoughts || null,
      cacheRead,
      cacheWrite: 0,
      cacheWrite1h: 0,
      turn: 0,
    })
  }
  return rows
}

async function readTranscript(
  ctx: ScanContext,
  transcript: Transcript,
  id: string,
  agentId: AgentId,
): Promise<void> {
  const info = await stat(transcript.file, { bigint: true })
  if (!info.isFile()) return
  const size = Number(info.size)
  if (size > MAX_FILE_BYTES) {
    ctx.log('warn', 'Skipping oversized Gemini session file')
    return
  }
  const cursor = ctx.cursor(id)
  if (cursor?.agentId === agentId && unchanged(cursor, size, info.mtimeNs)) return

  // A rewind or upsert can change earlier messages, so replay the changed file in full.
  ctx.plan(1, size)
  try {
    const bytes = await fileSource(transcript.file, size).read(0, size)
    ctx.signal.throwIfAborted()
    if (bytes.length !== size) return
    const rows = sessionRows(bytes.toString('utf8'), transcript, agentId, Number(info.mtimeMs))
    ctx.commit(rows, {
      id,
      agentId,
      size,
      mtimeNs: info.mtimeNs,
      offset: size,
      tail: null,
      state: null,
    })
  } finally {
    ctx.done(size)
  }
}

export function createGeminiReader(agentId: AgentId = 'gemini'): LogReader {
  return {
    agentId,
    locations,
    forAgent: createGeminiReader,
    async scan(ctx) {
      let found = false
      const seen = new Set<string>()
      for (const root of locations(ctx.env, ctx.home, ctx.platform, ctx.extraPaths)) {
        const files = await listSessions(root, ctx)
        if (!files) continue
        found = true
        for (const transcript of files) {
          ctx.signal.throwIfAborted()
          try {
            const id = pathKey(await realpath(transcript.file), ctx.platform)
            if (seen.has(id)) continue
            seen.add(id)
            await readTranscript(ctx, transcript, id, agentId)
          } catch (error) {
            ctx.signal.throwIfAborted()
            if (!missing(error)) ctx.log('warn', 'Could not read Gemini session file')
          }
        }
      }
      return found
    },
  }
}

export const geminiReader = createGeminiReader()
