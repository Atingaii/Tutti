// Agent-owned display terminal state for ACP v2.
//
// In v2, terminals are display-only streams owned by the agent: `terminal_update` delivers patch
// metadata, authoritative output snapshots and exit status, while `terminal_output_chunk` appends
// independently base64-encoded bytes. Chunk boundaries may split UTF-8 code points, so each
// terminal keeps a streaming `TextDecoder`.

import type * as acp from '@agentclientprotocol/sdk/experimental/v2/unstable'
import type { TaskLogResult } from '@shared/agent-host'
import { sliceTextAsTaskLog, type TaskLogReadOptions } from '../agy-task-log'

/** Maximum UTF-16 code units retained per terminal. */
const TERMINAL_TEXT_LIMIT = 256 * 1024
const TERMINAL_BUFFER_BYTES = TERMINAL_TEXT_LIMIT * 2
const MAX_EXITED_TERMINALS = 32
/** Tail limit for `AgentConnection.taskOutput` (8 KiB). */
export const TASK_OUTPUT_BYTES = 8 * 1024

class TerminalText {
  private buffer = Buffer.alloc(0)
  private end = 0
  private length = 0
  truncated = false

  append(text: string): void {
    if (text === '') return
    this.truncated ||= this.length + text.length * 2 > TERMINAL_BUFFER_BYTES
    if (text.length > TERMINAL_TEXT_LIMIT) text = text.slice(-TERMINAL_TEXT_LIMIT)
    const bytes = text.length * 2
    const length = Math.min(this.length + bytes, TERMINAL_BUFFER_BYTES)
    if (length > this.buffer.length) {
      const capacity = Math.min(TERMINAL_BUFFER_BYTES, Math.max(length, this.buffer.length * 2))
      const next = Buffer.allocUnsafe(capacity)
      // The buffer only wraps after it reaches its final capacity.
      this.buffer.copy(next, 0, 0, this.length)
      this.buffer = next
      this.end = this.length
    }

    const first = Math.min(bytes, this.buffer.length - this.end)
    this.buffer.write(text, this.end, first, 'utf16le')
    if (first < bytes) this.buffer.write(text.slice(first / 2), 0, 'utf16le')
    this.end = (this.end + bytes) % this.buffer.length
    this.length = length
  }

  replace(text: string | null): void {
    this.buffer = Buffer.alloc(0)
    this.end = 0
    this.length = 0
    if (text === null) this.truncated = false
    else this.append(text)
  }

  toString(): string {
    const start = this.end - this.length
    if (start >= 0) return this.buffer.toString('utf16le', start, this.end)
    return (
      this.buffer.toString('utf16le', this.buffer.length + start) +
      this.buffer.toString('utf16le', 0, this.end)
    )
  }
}

export class V2TerminalState {
  command: string | null = null
  cwd: string | null = null
  size: { cols: number; rows: number } | null = null
  exitStatus: { exitCode: number | null; signal: string | null } | null = null
  canCancel = false
  endedAt: number | null = null
  /** Tool call IDs referencing this terminal through a `terminal` ToolCallContent item. */
  readonly toolCallIds = new Set<string>()
  meta: Record<string, unknown> | null = null
  decoder = new TextDecoder('utf-8', { fatal: false })
  private readonly output = new TerminalText()

  constructor(
    readonly terminalId: string,
    readonly startedAt: number,
  ) {}

  get text(): string {
    return this.output.toString()
  }

  get truncated(): boolean {
    return this.output.truncated
  }

  appendOutput(text: string): void {
    this.output.append(text)
  }

  replaceOutput(text: string | null): void {
    this.output.replace(text)
  }
}

/**
 * Applies ACP v2 key-level `_meta` patch semantics: omitted leaves stored metadata unchanged,
 * `null` clears it, `null` keys remove entries, and other values replace keys whole.
 */
export function patchMeta(
  current: Record<string, unknown> | null,
  patch: Record<string, unknown> | null | undefined,
): Record<string, unknown> | null {
  if (patch === undefined) return current
  if (patch === null) return null
  const next: Record<string, unknown> = current ? { ...current } : {}
  for (const [key, value] of Object.entries(patch)) {
    if (value === null) delete next[key]
    else next[key] = value
  }
  return Object.keys(next).length > 0 ? next : null
}

const ESC = String.fromCharCode(0x1b)
const BEL = String.fromCharCode(0x07)
const ANSI_OSC = new RegExp(`${ESC}\\][^${BEL}${ESC}]*(?:${BEL}|${ESC}\\\\)`, 'g')
const ANSI_CSI = new RegExp(`${ESC}\\[[0-?]*[ -/]*[@-~]`, 'g')
const ANSI_SINGLE = new RegExp(`${ESC}[@-Z\\\\-_]`, 'g')

/** Strips ANSI CSI/OSC escape sequences and normalizes CRLF for sanitized transcript display. */
export function sanitizeTerminalText(raw: string): string {
  // Strip OSC (e.g. window title) and CSI (color/cursor) sequences, then normalize line endings.
  return raw
    .replace(ANSI_OSC, '')
    .replace(ANSI_CSI, '')
    .replace(ANSI_SINGLE, '')
    .replace(/\r\n?/g, '\n')
}

function decodeBase64(data: string): Uint8Array {
  return Uint8Array.from(Buffer.from(data, 'base64'))
}

export interface TerminalUpdateResult {
  state: V2TerminalState
  /** True when the authoritative output snapshot replaced existing text. */
  outputReplaced: boolean
}

export interface TerminalChunkResult {
  state: V2TerminalState
  /** Newly decoded, sanitized text appended by this chunk. */
  appended: string
}

interface SessionTerminals {
  active: Map<string, V2TerminalState>
  exited: Map<string, V2TerminalState>
}

/** Tracks ACP v2 agent-owned display terminals per session. */
export class V2TerminalTracker {
  private readonly sessions = new Map<string, SessionTerminals>()

  private sessionTerminals(sessionId: string): SessionTerminals {
    let session = this.sessions.get(sessionId)
    if (!session) {
      session = { active: new Map(), exited: new Map() }
      this.sessions.set(sessionId, session)
    }
    return session
  }

  private ensure(sessionId: string, terminalId: string, now: number): V2TerminalState {
    const existing = this.get(sessionId, terminalId)
    if (existing) return existing
    const state = new V2TerminalState(terminalId, now)
    this.sessionTerminals(sessionId).active.set(terminalId, state)
    return state
  }

  get(sessionId: string, terminalId: string): V2TerminalState | undefined {
    const session = this.sessions.get(sessionId)
    if (!session) return undefined
    const active = session.active.get(terminalId)
    if (active) return active
    const exited = session.exited.get(terminalId)
    if (exited) {
      session.exited.delete(terminalId)
      session.exited.set(terminalId, exited)
    }
    return exited
  }

  /** Associates a tool call with a terminal so output updates can mirror to its entry. */
  linkToolCall(
    sessionId: string,
    terminalId: string,
    toolCallId: string,
    now: number,
  ): V2TerminalState {
    const state = this.ensure(sessionId, terminalId, now)
    state.toolCallIds.add(toolCallId)
    return state
  }

  /** Applies a `terminal_update` upsert with three-state patch semantics. */
  applyUpdate(sessionId: string, update: acp.TerminalUpdate, now: number): TerminalUpdateResult {
    const state = this.ensure(sessionId, update.terminalId, now)
    if (update.command !== undefined) state.command = update.command
    if (update.cwd !== undefined) state.cwd = update.cwd
    if (update.size !== undefined) {
      state.size = update.size ? { cols: update.size.cols, rows: update.size.rows } : null
    }
    if (update.exitStatus !== undefined) {
      const session = this.sessionTerminals(sessionId)
      if (update.exitStatus === null) {
        state.exitStatus = null
        state.endedAt = null
        if (session.exited.delete(state.terminalId)) session.active.set(state.terminalId, state)
      } else {
        state.exitStatus = {
          exitCode: update.exitStatus.exitCode ?? null,
          signal: update.exitStatus.signal ?? null,
        }
        state.endedAt ??= now
        if (session.active.delete(state.terminalId)) {
          session.exited.set(state.terminalId, state)
          if (session.exited.size > MAX_EXITED_TERMINALS) {
            const oldest = session.exited.keys().next()
            if (!oldest.done) session.exited.delete(oldest.value)
          }
        }
      }
    }
    if (update.capabilities !== undefined) {
      state.canCancel = update.capabilities?.cancel != null
    }
    state.meta = patchMeta(state.meta, update._meta)

    let outputReplaced = false
    if (update.output !== undefined) {
      outputReplaced = true
      state.decoder = new TextDecoder('utf-8', { fatal: false })
      if (update.output === null) {
        state.replaceOutput(null)
      } else {
        const bytes = decodeBase64(update.output.data)
        const decoded = sanitizeTerminalText(state.decoder.decode(bytes, { stream: true }))
        state.replaceOutput(decoded)
      }
    }
    return { state, outputReplaced }
  }

  /** Decodes and appends an independent base64 `terminal_output_chunk`. */
  applyChunk(sessionId: string, chunk: acp.TerminalOutputChunk, now: number): TerminalChunkResult {
    const state = this.ensure(sessionId, chunk.terminalId, now)
    const bytes = decodeBase64(chunk.data)
    const appended = sanitizeTerminalText(state.decoder.decode(bytes, { stream: true }))
    state.appendOutput(appended)
    return { state, appended }
  }

  /** Reads the trailing output (at most `TASK_OUTPUT_BYTES`) for a background terminal task. */
  readTail(sessionId: string, terminalId: string): { output: string; truncated: boolean } | null {
    const state = this.get(sessionId, terminalId)
    if (!state) return null
    const text = state.text
    const buf = Buffer.from(text, 'utf8')
    if (buf.length <= TASK_OUTPUT_BYTES) {
      return { output: text, truncated: state.truncated }
    }
    const tail = buf.subarray(buf.length - TASK_OUTPUT_BYTES).toString('utf8')
    return { output: tail, truncated: true }
  }

  /** 按字节偏移分段读取 ACP v2 终端缓冲区的完整运行日志。 */
  readLogSlice(
    sessionId: string,
    terminalId: string,
    options?: TaskLogReadOptions,
  ): TaskLogResult | null {
    const state = this.get(sessionId, terminalId)
    if (!state) return null
    return sliceTextAsTaskLog(state.text, options, { truncatedPrefix: state.truncated })
  }

  /** Renders the current terminal state as a markdown fenced code block for tool cards. */
  formatMarkdown(state: V2TerminalState): string {
    const body = state.text.replace(/\n$/, '')
    if (body === '') return ''
    return `\`\`\`\n${body}\n\`\`\``
  }

  clearSession(sessionId: string): void {
    this.sessions.delete(sessionId)
  }

  clearAll(): void {
    this.sessions.clear()
  }
}
