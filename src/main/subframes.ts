import type { WebContents, WebFrameMain } from 'electron'
import { createLogger } from './log'

const log = createLogger('window')

/** How long a new frame may take to commit its first document. */
export const COMMIT_TIMEOUT_MS = 5_000
/** How often main looks for pending frames the page removed before they committed. */
const REMOVED_POLL_MS = 100

export interface SubframeOptions {
  /** Whether `origin` is an artifact origin the page opened with `artifact:open`. */
  isOpenedArtifact(origin: string): boolean
  /**
   * Whether `url` is an opaque-origin isolated frame (e.g. Tier-2 GenUI) opened by main for this
   * page. Any direct child must itself commit as an opaque local srcdoc.
   */
  isOpenedIsolatedFrame?(url: string): boolean
  /** Runs once each time the page loses its access. */
  onRevoked(): void
  /** Runs once each time a revoked page restores access after reloading cleanly. */
  onRestored?(): void
  commitTimeoutMs?: number
}

interface Guard {
  revoked: boolean
  generation: number
  /** Direct frames and isolated children awaiting a first commit, by frame tree node. */
  pending: Map<number, NodeJS.Timeout>
  /** Frames of the main frame whose document is on an artifact origin the page opened. */
  artifacts: Set<number>
  /** Frames of the main frame holding a sandboxed isolated frame (e.g. GenUI) opened by main. */
  isolated: Set<number>
  waiters: (() => void)[]
  poll: NodeJS.Timeout | null
}

const guards = new WeakMap<WebContents, Guard>()

function originOf(frame: WebFrameMain): string | undefined {
  try {
    return frame.origin
  } catch {
    // Its document is gone already.
    return undefined
  }
}

/** The frame of `frame`'s branch that the main frame holds: itself, or the ancestor that is. */
function branchOf(frame: WebFrameMain): WebFrameMain {
  let branch = frame
  while (branch.parent && branch.parent.parent !== null) branch = branch.parent
  return branch
}

/**
 * The app's page creates no frame of its own, so main trusts a page with a frame only while every
 * branch holds an artifact or isolated card the page opened. A new frame waits until its first
 * commit, and `isRevoked` turns true for a document on any other origin, for a frame that does not
 * commit within 5 s, and for one main cannot see. Frames inside an artifact's frame are the
 * artifact's own. The page is trusted again once its main frame loads a new document with no frames.
 */
export function watchSubframes(contents: WebContents, options: SubframeOptions): void {
  const guard: Guard = {
    revoked: false,
    generation: 0,
    pending: new Map(),
    artifacts: new Set(),
    isolated: new Set(),
    waiters: [],
    poll: null,
  }
  guards.set(contents, guard)
  const timeoutMs = options.commitTimeoutMs ?? COMMIT_TIMEOUT_MS

  const drainWaiters = (): void => {
    const waiters = guard.waiters
    guard.waiters = []
    for (const resolve of waiters) resolve()
  }
  const settle = (): void => {
    if (guard.pending.size > 0) return
    if (guard.poll) clearInterval(guard.poll)
    guard.poll = null
    drainWaiters()
  }
  const invalidateDocument = (): void => {
    guard.generation++
    drainWaiters()
  }
  const release = (id: number): void => {
    clearTimeout(guard.pending.get(id))
    guard.pending.delete(id)
    settle()
  }
  const forget = (): void => {
    for (const timer of guard.pending.values()) clearTimeout(timer)
    guard.pending.clear()
    guard.artifacts.clear()
    guard.isolated.clear()
    settle()
  }
  const revoke = (cause: string): void => {
    if (!guard.revoked) {
      guard.revoked = true
      log.warn(`Refusing IPC and permissions from window ${contents.id} until it reloads: ${cause}`)
      options.onRevoked()
    }
    forget()
  }
  const isInPage = (id: number): boolean =>
    !contents.isDestroyed() &&
    contents.mainFrame.framesInSubtree.some((f) => f.frameTreeNodeId === id)
  const isCardChild = (frame: WebFrameMain, branch: WebFrameMain): boolean =>
    frame.parent === branch &&
    branch.parent === contents.mainFrame &&
    guard.isolated.has(branch.frameTreeNodeId) &&
    originOf(branch) === 'null' &&
    options.isOpenedIsolatedFrame?.(branch.url) === true
  const hold = (id: number): void => {
    if (guard.pending.has(id)) return
    guard.pending.set(
      id,
      setTimeout(() => {
        if (isInPage(id)) revoke(`a frame did not load within ${timeoutMs} ms`)
        else release(id)
      }, timeoutMs),
    )
    guard.poll ??= setInterval(() => {
      for (const pending of [...guard.pending.keys()]) if (!isInPage(pending)) release(pending)
    }, REMOVED_POLL_MS)
  }

  contents.on('frame-created', (_, { frame }) => {
    // A frame that is already gone cannot be told apart from a subframe.
    if (frame?.parent === null) return
    if (!frame) return revoke('it created a frame (about:blank)')
    if (guard.revoked) return
    const branch = branchOf(frame)
    if (branch === frame) return hold(frame.frameTreeNodeId)
    if (guard.artifacts.has(branch.frameTreeNodeId)) return
    if (isCardChild(frame, branch)) return hold(frame.frameTreeNodeId)
    revoke('it created a frame in a frame')
  })
  contents.on('did-frame-navigate', (_, url, _code, _status, isMainFrame, processId, routingId) => {
    if (isMainFrame || guard.revoked) return
    const frame = contents.mainFrame.framesInSubtree.find(
      (f) => f.processId === processId && f.routingId === routingId,
    )
    if (!frame) return revoke(`it created a frame (${url || 'about:blank'})`)
    const branch = branchOf(frame)
    const id = branch.frameTreeNodeId
    if (branch !== frame) {
      if (guard.artifacts.has(id)) return
      // Recheck ownership on every commit. The card can close while the child is pending.
      if (
        url === 'about:srcdoc' &&
        originOf(frame) === 'null' &&
        frame.url === url &&
        isCardChild(frame, branch)
      ) {
        return release(frame.frameTreeNodeId)
      }
      return revoke(`it created a frame (${url || 'about:blank'})`)
    }
    // By origin, not URL: a page that empties itself with about:blank stays on its own origin.
    const origin = originOf(frame)
    if (origin !== undefined && options.isOpenedArtifact(origin)) {
      guard.isolated.delete(id)
      guard.artifacts.add(id)
      release(id)
      return
    }
    // Sandboxed isolated frames (e.g. GenUI) commit with an opaque ("null") origin on an exact
    // main-issued URL bound to this window. If an already-opened
    // isolated frame clears itself to about:blank while keeping its opaque origin, keep trusting
    // the window without allowing newly created about:blank frames.
    if (origin === 'null' && frame.url === url) {
      if (options.isOpenedIsolatedFrame?.(url) ?? false) {
        guard.artifacts.delete(id)
        guard.isolated.add(id)
        release(id)
        return
      }
      if (url === 'about:blank' && guard.isolated.has(id)) {
        release(id)
        return
      }
    }
    return revoke(`it created a frame (${url || 'about:blank'})`)
  })
  // Never let a revoked page's beforeunload handler (including a hung or untrusted subframe) block
  // reloading back into a trusted document.
  contents.on('will-prevent-unload', (event) => {
    if (guard.revoked) event.preventDefault()
  })
  // A new document replaces the frames of the old one; one that still has frames stays refused.
  contents.on('did-navigate', () => {
    invalidateDocument()
    if (contents.mainFrame.frames.length > 0) return
    const wasRevoked = guard.revoked
    guard.revoked = false
    forget()
    if (wasRevoked) {
      log.info(`Restored IPC and permissions for window ${contents.id} after reload`)
      options.onRestored?.()
    }
  })
  const pageGone = (): void => {
    invalidateDocument()
    forget()
  }
  contents.on('render-process-gone', pageGone)
  contents.once('destroyed', pageGone)
}

/** Whether the page in `contents` lost its access through a frame since its main frame loaded. */
export function isRevoked(contents: WebContents): boolean {
  return guards.get(contents)?.revoked ?? false
}

/** Whether a frame of the page has not committed its first document yet. */
export function hasPendingFrame(contents: WebContents): boolean {
  return (guards.get(contents)?.pending.size ?? 0) > 0
}

/** Waits for pending frames or for the caller's document to go away. */
export function afterFramesSettle<T>(
  contents: WebContents,
  run: (currentDocument: boolean) => T,
): Promise<T> | null {
  const guard = guards.get(contents)
  if (!guard || guard.pending.size === 0) return null
  const generation = guard.generation
  return new Promise<void>((resolve) => guard.waiters.push(resolve)).then(() =>
    run(guard.generation === generation),
  )
}
