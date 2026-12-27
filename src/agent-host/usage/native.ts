import { spawn } from 'node:child_process'
import { once } from 'node:events'
import { open, type FileHandle } from 'node:fs/promises'
import path from 'node:path'
import { isMainThread } from 'node:worker_threads'

export type LineFilter =
  | { kind: 'codex' | 'session' | 'contains' | 'pi'; terms: readonly string[] }
  | { kind: 'timeline'; reach(timestamp: string): void }

interface Selection {
  offset: number
  records: { end: number; text: string }[]
  latest?: string
}

function executable(): string | null {
  if (isMainThread || process.platform !== 'linux' || process.versions.electron) return null
  const arch = process.arch === 'x64' ? 'amd64' : process.arch
  if (arch !== 'arm64' && arch !== 'amd64') return null
  // Bundled readers can live under chunks/. Only trust the daemon's worker entry.
  const entry = typeof require === 'function' && require.main?.filename
  if (!entry || !path.isAbsolute(entry) || path.basename(entry) !== 'usage-worker.cjs') return null
  return path.join(path.dirname(entry), `tutti-usage-${arch}`)
}

const helper = executable()
const MIN_BYTES = 8 << 20
const MIN_SESSION_BYTES = 16 << 20
export const MIN_SINGLE_LITERAL_BYTES = 128 << 20
const MAX_REPLY = 16 << 20

// Avoid launching a helper just to reject a dense log. The sample can
// only choose the reader. Both readers start at the original cursor.
async function denseSample(
  file: FileHandle,
  start: number,
  terms: readonly string[],
  ratio: number,
): Promise<boolean> {
  const sample = Buffer.alloc(64 << 10)
  const { bytesRead } = await file.read(sample, 0, sample.length, start)
  const bytes = sample.subarray(0, bytesRead)
  const needles = terms.map((term) => Buffer.from(term))
  let selected = 0
  for (let from = 0; from < bytes.length;) {
    const end = bytes.indexOf('\n', from)
    if (end < 0) break
    const line = bytes.subarray(from, end)
    if (needles.some((needle) => line.includes(needle))) selected += line.length
    if (selected * ratio > bytesRead) return true
    from = end + 1
  }
  return false
}

function parseSelection(
  data: Buffer,
  start: number,
  end: number,
  filter: LineFilter,
): Selection | null {
  const value = JSON.parse(data.toString('utf8')) as Selection
  if (!Number.isSafeInteger(value.offset) || value.offset < start || value.offset > end) return null
  if (
    value.latest !== undefined &&
    (filter.kind !== 'timeline' || typeof value.latest !== 'string')
  )
    return null
  if (!Array.isArray(value.records)) return null
  let previous = start
  for (const record of value.records) {
    if (
      !Number.isSafeInteger(record.end) ||
      record.end <= previous ||
      record.end > value.offset ||
      typeof record.text !== 'string'
    )
      return null
    previous = record.end
  }
  return value
}

// Do not invoke the reader until the entire selection succeeds. A failed subprocess can
// then retry in TypeScript without advancing a counter or committing the same batch twice.
export async function selectLines(
  file: string,
  start: number,
  end: number,
  filter: LineFilter,
  signal?: AbortSignal,
): Promise<Selection | null> {
  const minimum = filter.kind === 'session' ? MIN_SESSION_BYTES : MIN_BYTES
  if (!helper || end - start < minimum) return null
  signal?.throwIfAborted()
  try {
    const handle = await open(file, 'r')
    try {
      if (filter.kind === 'session' && (await denseSample(handle, start, filter.terms, 32)))
        return null
      if (
        filter.kind === 'contains' &&
        filter.terms.length === 1 &&
        (await denseSample(handle, start, filter.terms, 8))
      )
        return null
      // Older workers and helpers must fall back if they disagree about mid-line offsets.
      const args = [String(start), String(end), '--bounded', filter.kind]
      if (filter.kind !== 'timeline') args.push(...filter.terms)
      const child = spawn(helper, args, {
        stdio: ['pipe', 'pipe', 'ignore', handle.fd],
        env: { GOMAXPROCS: '1' },
        signal,
        timeout: 60_000,
        killSignal: 'SIGKILL',
      })
      const chunks: Buffer[] = []
      let bytes = 0
      child.stdout?.on('error', () => child.kill('SIGKILL'))
      child.stdout?.on('data', (chunk: Buffer) => {
        bytes += chunk.length
        if (bytes > MAX_REPLY) child.kill('SIGKILL')
        else chunks.push(chunk)
      })
      const [code] = await once(child, 'close')
      signal?.throwIfAborted()
      if (code !== 0 || bytes > MAX_REPLY) return null
      return parseSelection(Buffer.concat(chunks, bytes), start, end, filter)
    } finally {
      await handle.close()
    }
  } catch {
    signal?.throwIfAborted()
    return null
  }
}
