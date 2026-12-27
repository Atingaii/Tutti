import { randomUUID } from 'node:crypto'
import { constants } from 'node:fs'
import { mkdir, open, rename, rm } from 'node:fs/promises'
import { basename, dirname, extname, join } from 'node:path'
import { describeError, type Logger } from './log'

export type JsonReadResult =
  | { kind: 'missing' }
  | { kind: 'ok'; value: unknown; contents: Buffer }
  | { kind: 'unreadable'; reason: string; invalidJson?: never }
  | { kind: 'unreadable'; reason: string; invalidJson: true; contents: Buffer }

const MAX_JSON_BYTES = 64 * 1024 * 1024
const READ_CHUNK_BYTES = 64 * 1024

async function readJsonContents(path: string): Promise<Buffer> {
  // A FIFO can block at open, before the handle can be checked. Nonblocking has no effect on
  // regular files.
  const handle = await open(path, constants.O_RDONLY | constants.O_NONBLOCK)
  try {
    const info = await handle.stat()
    if (!info.isFile()) throw new Error('Expected a regular JSON file')
    if (info.size > MAX_JSON_BYTES) throw new Error('JSON file exceeds 64 MiB')
    const chunks: Buffer[] = []
    let size = 0
    for (;;) {
      const buffer = Buffer.allocUnsafe(Math.min(READ_CHUNK_BYTES, MAX_JSON_BYTES - size + 1))
      const { bytesRead } = await handle.read(buffer)
      if (bytesRead === 0) return Buffer.concat(chunks, size)
      size += bytesRead
      if (size > MAX_JSON_BYTES) throw new Error('JSON file exceeds 64 MiB')
      chunks.push(buffer.subarray(0, bytesRead))
    }
  } finally {
    await handle.close()
  }
}

/** Reads and parses a JSON file. A missing file is not an error; a malformed one is reported. */
export async function readJsonFile(path: string): Promise<JsonReadResult> {
  let contents: Buffer
  try {
    contents = await readJsonContents(path)
  } catch (error) {
    if ((error as NodeJS.ErrnoException).code === 'ENOENT') return { kind: 'missing' }
    return { kind: 'unreadable', reason: describeError(error) }
  }
  try {
    return { kind: 'ok', value: JSON.parse(contents.toString('utf8')) as unknown, contents }
  } catch (error) {
    return {
      kind: 'unreadable',
      reason: `Invalid JSON: ${(error as Error).message}`,
      invalidJson: true,
      contents,
    }
  }
}

/** Moves a file that failed to parse or validate aside, as `<name>.corrupt-<timestamp>.json`. */
export async function quarantineFile(path: string, now = Date.now()): Promise<string> {
  const extension = extname(path)
  const target = join(dirname(path), `${basename(path, extension)}.corrupt-${now}${extension}`)
  await rename(path, target)
  return target
}

const RENAME_RETRIES = 5

export class JsonFileConflictError extends Error {}

async function assertFileUnchanged(path: string, expected: Buffer | null): Promise<void> {
  let contents: Buffer | null
  try {
    contents = await readJsonContents(path)
  } catch (error) {
    if ((error as NodeJS.ErrnoException).code !== 'ENOENT') throw error
    contents = null
  }
  if (expected === null ? contents !== null : !contents?.equals(expected)) {
    throw new JsonFileConflictError(`${basename(path)} changed outside Tutti`)
  }
}

/**
 * Writes through a temporary file, fsync and rename, so a crash mid-write keeps the previous file.
 * With `mode`, as 0o600 for a file only the user may read, the file has it before any data does.
 */
export async function writeFileAtomic(
  path: string,
  data: string,
  mode?: number,
  expectedContents?: Buffer | null,
): Promise<void> {
  await mkdir(dirname(path), { recursive: true })
  const guarded = expectedContents !== undefined
  const temporary = guarded ? `${path}.${randomUUID()}.tmp` : `${path}.tmp`
  const handle = await open(temporary, guarded ? 'wx' : 'w', mode)
  try {
    try {
      // A temporary file left by a crash keeps its own mode, which open does not change.
      if (mode !== undefined) await handle.chmod(mode)
      await handle.writeFile(data, 'utf8')
      await handle.sync()
    } finally {
      await handle.close()
    }
    for (let attempt = 0; ; attempt++) {
      if (guarded) await assertFileUnchanged(path, expectedContents)
      try {
        await rename(temporary, path)
        return
      } catch (error) {
        // Windows refuses the rename while a scanner or indexer briefly holds the target open.
        const code = (error as NodeJS.ErrnoException).code
        const transient = code === 'EPERM' || code === 'EACCES' || code === 'EBUSY'
        if (!transient || attempt >= RENAME_RETRIES) throw error
        await new Promise((resolve) => setTimeout(resolve, 20 * (attempt + 1)))
      }
    }
  } catch (error) {
    if (guarded) await rm(temporary, { force: true }).catch(() => {})
    throw error
  }
}

const MAX_RETRY_MS = 60_000

/**
 * Debounces writes of one JSON file and serializes them, so only the latest value lands. A write
 * that fails is kept for retry. A conflicting edit requires a new save or explicit flush.
 */
export class JsonFileWriter {
  private pending: { value: unknown } | null = null
  private timer: NodeJS.Timeout | null = null
  private retryTimer: NodeJS.Timeout | null = null
  private failures = 0
  private running: Promise<void> | null = null
  private writeError: Error | null = null

  constructor(
    private readonly path: string,
    private readonly log: Logger,
    private readonly delayMs = 500,
    private readonly retryMs = 5_000,
    private expectedContents?: Buffer | null,
  ) {}

  schedule(value: unknown): void {
    this.pending = { value }
    if (this.timer) clearTimeout(this.timer)
    this.timer = setTimeout(() => {
      this.timer = null
      void this.drain()
    }, this.delayMs)
  }

  /** Writes a pending value at once and resolves when nothing is left to write. */
  async flush(options?: { throwOnError?: boolean }): Promise<void> {
    if (this.timer) {
      clearTimeout(this.timer)
      this.timer = null
    }
    await this.drain()
    if (options?.throwOnError && this.writeError) throw this.writeError
  }

  async assertUnchanged(): Promise<void> {
    if (this.expectedContents === undefined) return
    while (this.running) await this.running
    const check = assertFileUnchanged(this.path, this.expectedContents)
    this.running = check
      .catch(() => {})
      .finally(() => {
        this.running = null
      })
    await check
  }

  private async drain(): Promise<void> {
    while (this.running) await this.running
    const pending = this.pending
    if (!pending) return
    this.pending = null
    if (this.retryTimer) {
      clearTimeout(this.retryTimer)
      this.retryTimer = null
    }
    const data = `${JSON.stringify(pending.value, null, 2)}\n`
    this.running = writeFileAtomic(this.path, data, undefined, this.expectedContents)
      .then(
        () => {
          if (this.expectedContents !== undefined) this.expectedContents = Buffer.from(data)
          this.failures = 0
          this.writeError = null
        },
        (error: unknown) => {
          this.writeError = error instanceof Error ? error : new Error(String(error))
          this.log.error(`Could not write ${this.path}`, error)
          // Kept for the next try, unless a later value has replaced it.
          this.pending ??= pending
          // A stale base cannot converge through retries. Do not keep writing temporary files.
          if (!(error instanceof JsonFileConflictError)) this.retryLater()
        },
      )
      .finally(() => {
        this.running = null
      })
    await this.running
    if (
      this.pending &&
      !this.timer &&
      !this.retryTimer &&
      !(this.writeError instanceof JsonFileConflictError)
    )
      await this.drain()
  }

  private retryLater(): void {
    if (this.timer || this.retryTimer) return
    const delay = Math.min(this.retryMs * 2 ** this.failures, MAX_RETRY_MS)
    this.failures++
    this.retryTimer = setTimeout(() => {
      this.retryTimer = null
      void this.drain()
    }, delay)
    this.retryTimer.unref?.()
  }
}
