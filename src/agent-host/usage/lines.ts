// Reading the complete lines a log gained since its cursor, from a plain file or a zstd one.

import { createHash } from 'node:crypto'
import { createReadStream } from 'node:fs'
import { open, stat } from 'node:fs/promises'
import { pipeline } from 'node:stream'
import { setImmediate } from 'node:timers/promises'
import { createZstdDecompress } from 'node:zlib'
import type { FileCursor } from './model'
import { MIN_SINGLE_LITERAL_BYTES, selectLines, type LineFilter } from './native'

/** The bytes before a cursor's offset that must still match for the file to count as appended. */
export const TAIL_BYTES = 4096
const NEWLINE = 0x0a
const MAX_LINE_BYTES = 64 << 20
/** How far a zstd log may inflate; a larger one is left unread, as a damaged one is. */
export const MAX_INFLATED = 2 ** 30
/** The inflated chunk size: the line loop yields to the worker's requests between chunks. */
const ZSTD_CHUNK = 1 << 18

/** A log's bytes: a plain file read in place, or a compressed one inflated as it is read. */
export interface ByteSource {
  readonly file?: string
  /** The byte count; null for a zstd log until it has been inflated to its end. */
  readonly length: number | null
  /** Up to `length` bytes from `position`, fewer past the end. */
  read(position: number, length: number): Promise<Buffer>
  chunks(start: number, signal?: AbortSignal): AsyncIterable<Buffer>
}

export function fileSource(path: string, length: number): ByteSource {
  return {
    file: path,
    length,
    async read(position, size) {
      const handle = await open(path, 'r')
      try {
        const buffer = Buffer.alloc(size)
        const { bytesRead } = await handle.read(buffer, 0, size, position)
        return buffer.subarray(0, bytesRead)
      } finally {
        await handle.close()
      }
    },
    chunks(start, signal) {
      if (start >= length) return emptyChunks()
      // `end` is inclusive; bytes appended after `stat` are left for the next scan.
      return createReadStream(path, { start, end: length - 1, highWaterMark: 1 << 20, signal })
    },
  }
}

export function bufferSource(buffer: Buffer): ByteSource {
  return {
    length: buffer.length,
    read: (position, size) => Promise.resolve(buffer.subarray(position, position + size)),
    async *chunks(start) {
      if (start < buffer.length) yield buffer.subarray(start)
    },
  }
}

async function* emptyChunks(): AsyncIterable<Buffer> {}

/**
 * A zstd log, inflated from its start at each pass and never held whole. The last two chunks of
 * the latest pass are kept, so the tail hash and a last line after a read need no other pass.
 */
export function zstdSource(path: string, limit = MAX_INFLATED): ByteSource {
  let length: number | null = null
  let kept: { at: number; chunk: Buffer }[] = []

  async function* inflate(signal?: AbortSignal): AsyncGenerator<{ at: number; chunk: Buffer }> {
    const input = createReadStream(path, signal ? { signal } : {})
    // Errors reach the loop below through the output stream.
    const output = pipeline(input, createZstdDecompress({ chunkSize: ZSTD_CHUNK }), () => {})
    let at = 0
    kept = []
    try {
      for await (const chunk of output as AsyncIterable<Buffer>) {
        if (at + chunk.length > limit) throw new Error(`it inflates to more than ${limit} bytes`)
        kept = [...kept.slice(-1), { at, chunk }]
        yield { at, chunk }
        at += chunk.length
      }
      length = at
    } finally {
      output.destroy()
    }
  }

  const fromKept = (position: number, end: number): Buffer | null => {
    const first = kept[0]
    const last = kept.at(-1)
    if (!first || !last) return null
    const keptEnd = last.at + last.chunk.length
    const stop = length === keptEnd ? Math.min(end, keptEnd) : end
    if (position < first.at || stop > keptEnd) return null
    return Buffer.concat(
      kept.map(({ at, chunk }) =>
        chunk.subarray(Math.max(position - at, 0), Math.max(Math.min(stop - at, chunk.length), 0)),
      ),
    )
  }

  return {
    get length() {
      return length
    },
    async read(position, size) {
      const end = position + size
      const ready = fromKept(position, end)
      if (ready) return ready
      const parts: Buffer[] = []
      for await (const { at, chunk } of inflate()) {
        const from = Math.max(position - at, 0)
        const to = Math.min(end - at, chunk.length)
        if (to > from) parts.push(chunk.subarray(from, to))
        if (at + chunk.length >= end) break
      }
      return Buffer.concat(parts)
    },
    async *chunks(start, signal) {
      for await (const { at, chunk } of inflate(signal)) {
        if (at + chunk.length <= start) continue
        yield at >= start ? chunk : chunk.subarray(start - at)
      }
    },
  }
}

export interface OpenedLog {
  source: ByteSource
  size: number
  mtimeNs: bigint
}

/** Opens a log for reading; a `.zst` file is inflated as it is read, and its size is the compressed one. */
export async function openLog(path: string): Promise<OpenedLog> {
  const info = await stat(path, { bigint: true })
  const size = Number(info.size)
  const source = path.endsWith('.zst') ? zstdSource(path) : fileSource(path, size)
  return { source, size, mtimeNs: info.mtimeNs }
}

/** Whether the file is exactly as its cursor saw it; time alone misses an append in one tick. */
export function unchanged(cursor: FileCursor | null, size: number, mtimeNs: bigint): boolean {
  return cursor !== null && cursor.size === size && cursor.mtimeNs === mtimeNs
}

/** 32 bits of a hash of the `TAIL_BYTES` before `offset`; null at the start of the file. */
export async function tailHash(source: ByteSource, offset: number): Promise<number | null> {
  return (await tailBytes(source, offset))?.hash ?? null
}

async function tailBytes(
  source: ByteSource,
  offset: number,
): Promise<{ hash: number; whole: boolean } | null> {
  if (offset <= 0) return null
  const start = Math.max(0, offset - TAIL_BYTES)
  const bytes = await source.read(start, offset - start)
  const hash = createHash('sha1').update(bytes).digest().readUInt32BE(0)
  // A worker from before the line limit must restart if it sees a cursor inside a line.
  return {
    hash: bytes.at(-1) === NEWLINE ? hash : -1 - hash,
    whole: bytes.length === offset - start,
  }
}

/**
 * Where reading resumes: the cursor's offset while the bytes before it are unchanged, else 0,
 * since a shorter file or a different tail means it was rewritten.
 */
export async function resumeOffset(
  source: ByteSource,
  cursor: Pick<FileCursor, 'offset' | 'tail'> | null,
): Promise<number> {
  if (!cursor || cursor.offset <= 0) return 0
  if (source.length !== null && cursor.offset > source.length) return 0
  const tail = await tailBytes(source, cursor.offset)
  return tail?.whole && tail.hash === cursor.tail ? cursor.offset : 0
}

export interface EachLineOptions {
  /** A literal byte search before decoding a line. */
  contains?: string
  /** Pi needs usage metadata only. The helper can omit large message text values. */
  filter?: LineFilter
  signal?: AbortSignal
}

function includesAcross(parts: readonly Buffer[], needle: Buffer): boolean {
  const overlap = needle.length - 1
  let tail: Buffer = Buffer.alloc(0)
  for (const part of parts) {
    if (part.includes(needle)) return true
    if (overlap <= 0) continue
    const boundary = tail.length ? Buffer.concat([tail, part.subarray(0, overlap)]) : part
    if (tail.length && boundary.includes(needle)) return true
    tail = (part.length >= overlap ? part : boundary).subarray(-overlap)
  }
  return false
}

/**
 * Calls `line` with complete lines and their end offsets. Lines over 64 MiB are discarded.
 * An offset inside a line means that line was discarded and scanning resumes in its remainder.
 */
export async function eachLine(
  source: ByteSource,
  start: number,
  line: (text: string, end: number) => void,
  options: EachLineOptions = {},
): Promise<number> {
  const { contains, filter, signal } = options
  if (source.file && source.length !== null) {
    const nativeFilter: LineFilter | undefined =
      filter ??
      (contains?.endsWith('"') && source.length - start >= MIN_SINGLE_LITERAL_BYTES
        ? { kind: 'contains', terms: [contains] }
        : undefined)
    const selected = nativeFilter
      ? await selectLines(source.file, start, source.length, nativeFilter, signal)
      : null
    if (selected) {
      if (filter?.kind === 'timeline' && selected.latest) filter.reach(selected.latest)
      for (const [index, record] of selected.records.entries()) {
        if (index && index % 1024 === 0) await setImmediate(undefined, { signal })
        line(record.text, record.end)
      }
      return selected.offset
    }
  }
  const needle = contains === undefined ? null : Buffer.from(contains)
  // Session records can have escaped keys. The fallback must decode every line.
  const needles =
    filter?.kind === 'contains' || filter?.kind === 'pi'
      ? filter.terms.map((term) => Buffer.from(term))
      : undefined
  const parts: Buffer[] = []
  let bytes = 0
  let skipping = start > 0 && (await source.read(start - 1, 1))[0] !== NEWLINE
  let base = start
  let offset = start
  for await (const chunk of source.chunks(start, signal)) {
    signal?.throwIfAborted()
    let from = 0
    while (from < chunk.length) {
      const newline = chunk.indexOf(NEWLINE, from)
      const to = newline < 0 ? chunk.length : newline
      bytes += to - from
      skipping ||= bytes > MAX_LINE_BYTES
      if (newline < 0) {
        if (skipping) parts.length = 0
        else parts.push(chunk.subarray(from))
        break
      }
      offset = base + newline + 1
      if (!skipping && bytes > 0) {
        const piece = chunk.subarray(from, to)
        if (parts.length === 0) {
          if (
            (!needle || piece.includes(needle)) &&
            (!needles || needles.some((term) => piece.includes(term)))
          ) {
            line(piece.toString('utf8').replace(/\r$/, ''), offset)
          }
        } else {
          parts.push(piece)
          if (
            (!needle || includesAcross(parts, needle)) &&
            (!needles || needles.some((term) => includesAcross(parts, term)))
          ) {
            line(Buffer.concat(parts, bytes).toString('utf8').replace(/\r$/, ''), offset)
          }
        }
      }
      parts.length = 0
      bytes = 0
      skipping = false
      from = newline + 1
    }
    base += chunk.length
    if (skipping) offset = base
  }
  return offset
}
