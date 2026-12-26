// Adapted from https://github.com/KettuAI/Kettu/blob/v0.1.109/src/agent-host/sessions/drawings.ts
// The pictures tool calls make, followed from the call to the picture for every agent alike: a call
// that draws holds its place at once, and what its result brings, or that of the later call which
// asks for it by the id the first one gave, is put on the call that asked for the picture.
//
// A file a result names counts only when it is there, is a picture by its first bytes and was
// written since the call began, so what a tool lists or looks up never shows as made. A picture
// given as a web address is downloaded into a folder of its session's own, and goes with it.

import { createHash, randomBytes } from 'node:crypto'
import { constants } from 'node:fs'
import { copyFile, lstat, mkdir, open, readdir, rename, rm, writeFile } from 'node:fs/promises'
import path from 'node:path'
import { fileURLToPath } from 'node:url'
import {
  asksFor,
  drawingCall,
  drawingServer,
  failureOf,
  jobIdsOf,
  MAX_DRAWN,
  mayDraw,
  namedPictures,
  pictureAddress,
  unfenced,
  type DrawingCall,
  type ToolDrawing,
} from '@shared/drawing'
import { CARRIED_MEDIA_BYTES, mediaKindOfName, type MediaImageType } from '@shared/media'
import type { Platform } from '@shared/platform'
import type { Patch, ThreadEntry, ThreadState, ToolContent, ToolEntry } from '@shared/thread'
import { readBytes } from '../files'
import { t } from '../i18n'
import { imageType, isSvg } from '../media'
import { isAbsolutePath, isInside, pathKey } from '../paths'
import { isPublicHost, type BinaryHttpTransport } from '../plugin-runtime/network'
import type { LogFn } from '../storage'

const HEAD_BYTES = 4096
const DOWNLOAD_MS = 60_000
const MAX_REDIRECTS = 3
const REDIRECTS = new Set([301, 302, 303, 307, 308])
/** A file system may keep times to the second or two. */
const TIME_SLACK_MS = 2_000
const SAFE_ID = /^[\w-]{1,128}$/

const SAVED_IMAGE = /^image-[a-f0-9]{16}\.(png|jpg|webp|gif|avif|bmp)$/

// URL has already normalized IPv4 literals and bracketed IPv6 addresses.
const localServer = (hostname: string): boolean =>
  hostname === 'localhost' || hostname === '[::1]' || /^127(?:\.\d+){3}$/.test(hostname)

const EXTENSIONS: Partial<Record<MediaImageType, string>> = {
  'image/png': 'png',
  'image/jpeg': 'jpg',
  'image/gif': 'gif',
  'image/webp': 'webp',
  'image/avif': 'avif',
  'image/bmp': 'bmp',
}

export interface DrawingsNet {
  /** Reaches public addresses only, through the user's proxy where one applies. */
  public: BinaryHttpTransport
  /** Reaches this computer, where an image server of the user's own answers. */
  local: BinaryHttpTransport
}

export interface DrawingsOptions {
  userDataPath: string
  homeDir: string
  net: DrawingsNet
}

export interface DrawingSession {
  id: string
  thread: ThreadState
  replaying: boolean
  turn: { ended?: boolean } | null
}

interface DrawingsHost<Live extends DrawingSession> {
  /** Without a data folder, or a way to reach the network, nothing is downloaded. */
  deps(): { platform: Platform; drawings?: DrawingsOptions }
  now(): number
  /** The session's working folder, which a relative path starts from. */
  folder(live: Live): string
  current(live: Live): boolean
  emit(live: Live, patches: Patch[]): void
  log: LogFn
}

interface ReadResult {
  files: string[]
  failed: boolean
}

interface Following {
  /** Calls that may be asked for their picture, by the ids their results gave. */
  jobs: Map<string | null, Map<string, string>>
  waiting: Set<string>
  startedAt: Map<string, number>
  ended: Set<string>
  /** Calls whose files are being checked or downloaded, by how many results. */
  reading: Map<string, number>
}

type Refs = Extract<ToolContent, { type: 'ref' }>[]

const isOver = (entry: ToolEntry): boolean =>
  entry.status === 'completed' || entry.status === 'failed' || entry.status === 'cancelled'

const textOf = (entry: ToolEntry): string =>
  entry.content
    .flatMap((part) => (part.type === 'markdown' ? [unfenced(part.markdown)] : []))
    .join('\n')

const picturesOf = (entry: ToolEntry): Refs =>
  entry.content.flatMap((part) => (part.type === 'ref' && part.ref.kind === 'image' ? [part] : []))

const refused = (entry: ToolEntry): boolean => {
  const result = entry.permissionResult
  if (result === null || typeof result !== 'object') return result !== null
  return result.kind === 'reject_once' || result.kind === 'reject_always'
}

export class Drawings<Live extends DrawingSession = DrawingSession> {
  private readonly following = new WeakMap<Live, Following>()
  private readonly pending = new Map<string, Map<AbortController, Promise<ReadResult>>>()

  constructor(private readonly host: DrawingsHost<Live>) {}

  private get platform(): Platform {
    return this.host.deps().platform
  }

  /** The folder that holds a folder per session. */
  private get dir(): string | undefined {
    const userDataPath = this.host.deps().drawings?.userDataPath
    return userDataPath && path.join(userDataPath, 'generated-images')
  }

  /** Follows the tool calls that `patches`, already applied, added or changed. */
  follow(live: Live, patches: readonly Patch[]): void {
    for (const patch of patches) {
      const id =
        patch.op === 'entry.add' ? patch.entry.id : patch.op === 'entry.update' ? patch.id : null
      const entry = id === null ? undefined : live.thread.byId[id]
      if (entry?.kind === 'tool' && mayDraw(entry)) this.step(live, entry)
    }
  }

  /** The turn is over: a call still without its picture will not get it by itself. */
  turnEnded(live: Live): void {
    const patches: Patch[] = []
    const state = this.following.get(live)
    if (!state) return
    state.waiting.clear()
    for (const id of live.thread.order) {
      const entry = live.thread.byId[id]
      if (entry?.kind !== 'tool' || entry.drawing?.state !== 'drawing') continue
      if (isOver(entry) && !state.reading.has(id)) {
        state.ended.add(id)
        patches.push(this.changed(entry, { state: 'left' }))
      }
    }
    if (patches.length > 0) this.host.emit(live, patches)
  }

  /** The downloaded pictures of deleted sessions go with them. */
  removed(sessionIds: readonly string[]): void {
    for (const id of sessionIds) {
      const dir = this.folderOf(id)
      if (dir === null) continue
      const reads = this.pending.get(id)
      if (reads) {
        for (const controller of reads.keys()) controller.abort()
      }
      // A write may already be in progress. Delete the folder only after it has closed.
      void Promise.allSettled(reads?.values() ?? [])
        .then(() => rm(dir, { recursive: true, force: true }))
        .catch(() => this.host.log('warn', "Could not remove a session's pictures"))
    }
  }

  /** The entries a new session starts with, with the pictures they name copied to its own folder. */
  async carried(
    sourceId: string,
    sessionId: string,
    entries: ThreadEntry[],
  ): Promise<ThreadEntry[]> {
    const from = this.folderOf(sourceId)
    const to = this.folderOf(sessionId)
    if (!from || !to) return entries
    const copies = new Map<string, string>()
    const out = entries.map((entry): ThreadEntry => {
      if (entry.kind !== 'tool' || !entry.drawing) return entry
      let moved = false
      const locations = entry.locations.map((location) => {
        if (
          path.dirname(location.path) !== from ||
          !SAVED_IMAGE.test(path.basename(location.path))
        ) {
          return location
        }
        const target = path.join(to, path.basename(location.path))
        copies.set(location.path, target)
        moved = true
        return { ...location, path: target }
      })
      return moved ? { ...entry, locations } : entry
    })
    if (copies.size > 0) {
      // A fork can be opened or the source deleted as soon as the session is returned.
      try {
        await mkdir(to, { recursive: true })
        for (const [file, target] of copies) {
          if (!(await isNewPicture(file, null))) continue
          await copyFile(file, target).catch(() => {
            this.host.log('warn', 'Could not copy a generated image')
          })
        }
      } catch {
        this.host.log('warn', 'Could not create the folder for generated images')
      }
    }
    return out
  }

  private step(live: Live, entry: ToolEntry): void {
    const state = this.stateOf(live)
    if (state.ended.has(entry.id)) return
    const call = drawingCall(entry)
    const job = !call?.certain ? this.jobOf(live, state, entry) : null
    if (!call && !job) return
    if (!state.startedAt.has(entry.id) && !live.replaying)
      state.startedAt.set(entry.id, this.host.now())
    if (!call?.certain) {
      if (job && entry.drawingOf === undefined) {
        this.update(live, { op: 'entry.update', id: entry.id, changes: { drawingOf: job } })
        this.reopen(live, job)
      }
    } else if (!isOver(entry) || entry.drawing === undefined) {
      const drawing: ToolDrawing = { state: 'drawing', ...call.facts }
      if (JSON.stringify(drawing) !== JSON.stringify(entry.drawing)) {
        this.update(live, { op: 'entry.update', id: entry.id, changes: { drawing } })
      }
    }
    if (!isOver(entry)) return
    state.ended.add(entry.id)
    this.finish(live, state, entry, call, job)
  }

  private finish(
    live: Live,
    state: Following,
    entry: ToolEntry,
    call: DrawingCall | null,
    job: string | null,
  ): void {
    const target = job ?? entry.id
    const draws = job !== null || call?.certain === true
    if (entry.status !== 'completed') {
      if (!draws) return
      if (entry.status === 'cancelled' || refused(entry)) {
        if (!job) this.settle(live, target, { state: 'left' })
        return
      }
      const reason = failureOf(textOf(entry))
      this.settle(live, target, { state: 'failed', ...(reason ? { reason } : {}) })
      return
    }
    const pictures = picturesOf(entry)
    const files = draws
      ? entry.locations.map(({ path }) => path).filter((path) => mediaKindOfName(path) === 'image')
      : []
    if (pictures.length || files.length) {
      this.done(live, target, job ? null : call, files, job ? pictures : [])
      if (job) {
        // Move results to the request so the viewer indexes each picture only once.
        const content = entry.content.filter(
          (part) => part.type !== 'ref' || part.ref.kind !== 'image',
        )
        const locations = entry.locations.filter(({ path }) => mediaKindOfName(path) !== 'image')
        this.update(live, { op: 'entry.update', id: entry.id, changes: { content, locations } })
      }
      return
    }
    const text = textOf(entry)
    const ids = draws ? jobIdsOf(text) : []
    if (ids.length) this.rememberJobs(state, entry, ids, target)
    const waits = ids.length > 0 && live.turn !== null && !live.turn.ended
    if (waits) state.waiting.add(target)
    const linked = entry.content.flatMap((part) =>
      part.type === 'ref' && part.ref.kind === 'link' ? [part.ref.uri] : [],
    )
    const found = namedPictures([text, ...linked].join('\n'))
    if (live.replaying && !draws) return
    // A call that only might draw is taken by its word for an address that ends like a picture's.
    const urls = draws ? found.urls : found.urls.filter(pictureAddress)
    if (found.files.length === 0 && urls.length === 0) {
      if (draws && !waits) this.settle(live, target, { state: 'left' })
      return
    }
    const since = state.startedAt.get(target) ?? (draws ? null : this.host.now())
    state.reading.set(target, (state.reading.get(target) ?? 0) + 1)
    const controller = new AbortController()
    const reads = this.pending.get(live.id) ?? new Map<AbortController, Promise<ReadResult>>()
    const result = this.read(live, found.files, urls, since, controller.signal)
    reads.set(controller, result)
    this.pending.set(live.id, reads)
    void result
      .finally(() => {
        this.closeReading(state, target)
        reads.delete(controller)
        if (!reads.size) this.pending.delete(live.id)
      })
      .then(({ files, failed }) => {
        if (controller.signal.aborted || !this.host.current(live)) return
        if (files.length > 0) this.done(live, target, job ? null : call, files, [])
        else if (draws && !(waits && state.waiting.has(target)) && !state.reading.has(target)) {
          this.settle(
            live,
            target,
            failed ? { state: 'failed', reason: t('session.drawing.download') } : { state: 'left' },
          )
        }
      })
      .catch(() => {
        if (controller.signal.aborted || !this.host.current(live)) return
        this.settle(live, target, { state: 'left' })
        this.host.log('warn', 'Could not read a generated image')
      })
  }

  private closeReading(state: Following, id: string): void {
    const left = (state.reading.get(id) ?? 1) - 1
    if (left > 0) state.reading.set(id, left)
    else state.reading.delete(id)
  }

  private async read(
    live: Live,
    named: readonly string[],
    urls: readonly string[],
    since: number | null,
    signal: AbortSignal,
  ): Promise<ReadResult> {
    const onlyKept = live.replaying
    const root = this.host.folder(live)
    const seen = new Set<string>()
    const files: string[] = []
    for (const written of named) {
      if (signal.aborted || files.length >= MAX_DRAWN) break
      const file = this.resolved(root, written)
      if (file === null || (this.dir && isInside(file, this.dir, this.platform))) continue
      const key = pathKey(file, this.platform)
      if (seen.has(key)) continue
      seen.add(key)
      if (await isNewPicture(file, since)) files.push(file)
    }
    // A tool that saved its pictures gives their addresses for reference only.
    if (signal.aborted || files.length > 0 || urls.length === 0) return { files, failed: false }
    const net = this.host.deps().drawings?.net
    const dir = this.folderOf(live.id)
    if (!net || dir === null) return { files, failed: true }
    const got = await Promise.all(
      urls.slice(0, MAX_DRAWN).map((url) =>
        this.download(net, dir, url, onlyKept, signal).catch(() => {
          // Transport errors may include signed URLs.
          if (!signal.aborted) this.host.log('info', 'Could not download a generated image')
          return null
        }),
      ),
    )
    const kept = got.filter((file) => file !== null)
    return { files: kept, failed: kept.length === 0 && urls.some(pictureAddress) }
  }

  /** The picture at a web address, in the session's folder; null when it holds none. */
  private async download(
    net: DrawingsNet,
    dir: string,
    url: string,
    onlyKept: boolean,
    signal: AbortSignal,
  ): Promise<string | null> {
    const stem = `image-${createHash('sha256').update(url).digest('hex').slice(0, 16)}`
    const kept = (await readdir(dir).catch(() => [])).find(
      (name) => name.startsWith(`${stem}.`) && SAVED_IMAGE.test(name),
    )
    if (kept && (await isNewPicture(path.join(dir, kept), null))) return path.join(dir, kept)
    if (onlyKept || signal.aborted) return null
    const bytes = await this.fetched(net, url, signal)
    if (signal.aborted) return null
    const type = bytes && imageType(bytes)
    const extension = type ? EXTENSIONS[type] : undefined
    if (!bytes || extension === undefined) return null
    const file = path.join(dir, `${stem}.${extension}`)
    const partial = path.join(dir, `${stem}.${randomBytes(4).toString('hex')}.part`)
    await mkdir(dir, { recursive: true })
    try {
      await writeFile(partial, bytes)
      await rename(partial, file)
    } catch (error) {
      await rm(partial, { force: true }).catch(() => {})
      throw error
    }
    return file
  }

  /**
   * What an address answers with. This computer is reached only where the tool named it itself, as
   * an image server run here does; a public address cannot lead to it, nor either to the network.
   */
  private async fetched(
    net: DrawingsNet,
    address: string,
    removed: AbortSignal,
  ): Promise<Buffer | null> {
    const signal = AbortSignal.any([removed, AbortSignal.timeout(DOWNLOAD_MS)])
    let url = URL.parse(address)
    const local = url !== null && localServer(url.hostname)
    for (let hop = 0; url !== null && hop <= MAX_REDIRECTS; hop++) {
      if (url.protocol !== 'https:' && url.protocol !== 'http:') return null
      if (url.username !== '' || url.password !== '') return null
      if (localServer(url.hostname) !== local || (!local && !isPublicHost(url.hostname)))
        return null
      const answer = await (local ? net.local : net.public)({
        url,
        headers: { 'user-agent': 'Tutti', accept: 'image/*', 'accept-encoding': 'identity' },
        maxBytes: CARRIED_MEDIA_BYTES,
        signal,
      })
      if (REDIRECTS.has(answer.status)) {
        const next = answer.headers.location
        url = next ? URL.parse(next, url.href) : null
        continue
      }
      return answer.status >= 200 &&
        answer.status < 300 &&
        !answer.truncated &&
        answer.body.length <= CARRIED_MEDIA_BYTES
        ? answer.body
        : null
    }
    return null
  }

  private resolved(root: string, written: string): string | null {
    const { platform } = this
    const homeDir = this.host.deps().drawings?.homeDir
    const windows = platform === 'win32'
    const paths = windows ? path.win32 : path.posix
    let file = written
    if (/^file:/i.test(written)) {
      try {
        file = fileURLToPath(written, { windows })
      } catch {
        return null
      }
    }
    if (/^~[\\/]/.test(file)) return homeDir ? paths.join(homeDir, file.slice(2)) : null
    // A share on another computer is not looked at for a tool's word.
    if (windows && /^[\\/]{2}/.test(file)) return null
    if (isAbsolutePath(file, platform)) return paths.normalize(file)
    if (windows && /^(?:[\\/]|[a-z]:)/i.test(file)) return null
    return paths.resolve(root, file)
  }

  private done(
    live: Live,
    id: string,
    call: DrawingCall | null,
    files: readonly string[],
    pictures: Refs,
  ): void {
    const entry = live.thread.byId[id]
    if (entry?.kind !== 'tool') return
    const known = new Set(entry.locations.map((location) => location.path))
    const added = files.filter((file) => !known.has(file)).map((file) => ({ path: file }))
    const startedAt = this.stateOf(live).startedAt.get(id)
    const was = entry.drawing
    const drawing: ToolDrawing = {
      ...was,
      ...call?.facts,
      state: 'done',
      ...(was?.state !== 'done' && startedAt !== undefined
        ? { ms: Math.max(0, this.host.now() - startedAt) }
        : {}),
    }
    delete drawing.reason
    this.update(live, {
      op: 'entry.update',
      id,
      changes: {
        ...(added.length > 0 ? { locations: [...entry.locations, ...added] } : {}),
        ...(pictures.length > 0 ? { content: [...entry.content, ...pictures] } : {}),
        drawing,
      },
    })
  }

  private settle(live: Live, id: string, end: Pick<ToolDrawing, 'state' | 'reason'>): void {
    const entry = live.thread.byId[id]
    if (entry?.kind !== 'tool' || !entry.drawing || entry.drawing.state === 'done') return
    const startedAt = this.stateOf(live).startedAt.get(id)
    const ms = startedAt === undefined ? {} : { ms: Math.max(0, this.host.now() - startedAt) }
    this.update(live, this.changed(entry, { ...end, ...ms }))
  }

  /** A picture asked for again, as in the turn after, is being made again. */
  private reopen(live: Live, id: string): void {
    const entry = live.thread.byId[id]
    if (entry?.kind !== 'tool' || entry.drawing?.state !== 'left' || live.replaying) return
    this.update(live, this.changed(entry, { state: 'drawing' }))
  }

  private changed(entry: ToolEntry, changes: Partial<ToolDrawing>): Patch {
    const drawing = { ...entry.drawing, ...changes } as ToolDrawing
    return { op: 'entry.update', id: entry.id, changes: { drawing } }
  }

  private rememberJobs(state: Following, entry: ToolEntry, ids: string[], target: string): void {
    const server = drawingServer(entry)
    let jobs = state.jobs.get(server)
    if (!jobs) {
      jobs = new Map()
      state.jobs.set(server, jobs)
    }
    for (const id of ids) jobs.set(id, target)
  }

  private jobOf(live: Live, state: Following, entry: ToolEntry): string | null {
    if (!state.jobs.size) return null
    const jobs = state.jobs.get(drawingServer(entry))
    if (!jobs) return null
    const id = asksFor(entry.rawInput, jobs)
    const target = id === null ? undefined : jobs.get(id)
    const original = target ? live.thread.byId[target] : undefined
    return original?.kind === 'tool' && original.drawing && original.id !== entry.id
      ? original.id
      : null
  }

  private stateOf(live: Live): Following {
    let state = this.following.get(live)
    if (state) return state
    state = {
      jobs: new Map(),
      waiting: new Set(),
      startedAt: new Map(),
      ended: new Set(),
      reading: new Map(),
    }
    // The session may have been closed since a call gave its id.
    for (const id of live.thread.order) {
      const entry = live.thread.byId[id]
      if (entry?.kind !== 'tool' || !entry.drawing || !isOver(entry)) continue
      state.ended.add(id)
      if (entry.drawing.state === 'done') continue
      this.rememberJobs(state, entry, jobIdsOf(textOf(entry)), id)
    }
    this.following.set(live, state)
    return state
  }

  private update(live: Live, patch: Patch): void {
    this.host.emit(live, [patch])
  }

  private folderOf(sessionId: string): string | null {
    const { dir } = this
    return dir !== undefined && SAFE_ID.test(sessionId) ? path.join(dir, sessionId) : null
  }
}

/** Whether `file` is a picture written since `since`, or at any time without it; no link counts. */
async function isNewPicture(file: string, since: number | null): Promise<boolean> {
  let handle
  try {
    // Windows has no O_NOFOLLOW.
    if (!(await lstat(file)).isFile()) return false
    handle = await open(
      file,
      constants.O_RDONLY | (constants.O_NOFOLLOW ?? 0) | (constants.O_NONBLOCK ?? 0),
    )
    const info = await handle.stat()
    if (!info.isFile() || info.size === 0) return false
    if (since !== null && Math.max(info.mtimeMs, info.ctimeMs) < since - TIME_SLACK_MS) return false
    const head = await readBytes(handle, Math.min(info.size, HEAD_BYTES))
    return imageType(head) !== null || isSvg(head)
  } catch {
    return false
  } finally {
    await handle?.close().catch(() => {})
  }
}
