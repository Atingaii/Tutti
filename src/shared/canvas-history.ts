// Adapted from https://github.com/KettuAI/Kettu/blob/v0.1.109/src/shared/canvas-history.ts
import { applyCanvasOps, type CanvasDoc, type CanvasObject, type CanvasOp } from './canvas-doc'

/** How many of this client's changes undo can step back through. */
export const CANVAS_UNDO_DEPTH = 200
/** Maximum unreferenced tombstones retained in memory for collaborative order resolution. */
const MAX_UNREFERENCED_TOMBSTONES = 2000

export interface CanvasHistoryStep {
  undo: CanvasOp[]
  redo: CanvasOp[]
}

export interface CanvasHistoryCounts {
  undo: number
  redo: number
}

export function applyLoose(doc: CanvasDoc, ops: readonly CanvasOp[]): CanvasDoc {
  try {
    return applyCanvasOps(doc, ops)
  } catch {
    let next = doc
    for (const op of ops) {
      try {
        next = applyCanvasOps(next, [op])
      } catch {
        // Another client's change made it impossible.
      }
    }
    return next
  }
}

function objectOf(doc: CanvasDoc, id: string): CanvasObject | null {
  const canvas = doc.canvases.find((c) => c.id === id)
  if (canvas) return { type: 'canvas', ...canvas }
  const page = doc.pages.find((p) => p.id === id)
  if (page) return { type: 'page', ...page }
  const note = doc.notes.find((n) => n.id === id)
  return note ? ({ type: 'note', ...note } as CanvasObject) : null
}

/** What undoes `ops` on `doc`, in the order to apply it. */
export function inverseOps(doc: CanvasDoc, ops: readonly CanvasOp[]): CanvasOp[] {
  const out: CanvasOp[] = []
  let at = doc
  for (const op of ops) {
    switch (op.op) {
      case 'add':
        out.unshift({ op: 'remove', id: op.object.id })
        break
      case 'set': {
        const found = objectOf(at, op.id) as Record<string, unknown> | null
        if (found) out.unshift({ op: 'set', id: op.id, key: op.key, value: found[op.key] ?? null })
        break
      }
      case 'remove': {
        const found = objectOf(at, op.id)
        if (!found) break
        const back: CanvasOp[] = [{ op: 'add', object: found }]
        const list = found.type === 'page' ? at.pages : found.type === 'note' ? at.notes : null
        const index = list?.findIndex((o) => o.id === op.id) ?? -1
        if (index >= 0) back.push({ op: 'order', id: op.id, index })
        // A page takes the arrows joined to it along.
        if (found.type === 'page') {
          for (const n of at.notes) {
            if ('from' in n && (n.from === op.id || n.to === op.id)) {
              if (n.from === op.id) back.push({ op: 'set', id: n.id, key: 'from', value: op.id })
              if (n.to === op.id) back.push({ op: 'set', id: n.id, key: 'to', value: op.id })
            }
          }
        }
        out.unshift(...back)
        break
      }
      case 'order': {
        const list = at.pages.some((p) => p.id === op.id) ? at.pages : at.notes
        const index = list.findIndex((o) => o.id === op.id)
        if (index >= 0) out.unshift({ op: 'order', id: op.id, index })
        break
      }
    }
    at = applyLoose(at, [op])
  }
  return out
}

/** Indices into `values` forming a longest strictly increasing subsequence. */
function longestIncreasingSubsequenceIndices(values: readonly number[]): Set<number> {
  const n = values.length
  if (n === 0) return new Set()
  const tails: number[] = []
  const prev = new Array<number>(n).fill(-1)

  for (let i = 0; i < n; i++) {
    const v = values[i]!
    let lo = 0
    let hi = tails.length
    while (lo < hi) {
      const mid = (lo + hi) >>> 1
      if (values[tails[mid]!]! < v) lo = mid + 1
      else hi = mid
    }
    if (lo > 0) prev[i] = tails[lo - 1]!
    tails[lo] = i
  }

  const result = new Set<number>()
  let cursor = tails[tails.length - 1]!
  while (cursor >= 0) {
    result.add(cursor)
    cursor = prev[cursor]!
  }
  return result
}

/**
 * Reconciles an in-memory tombstone-preserving order sequence with the document's live id list.
 * Guarantees that filtering the returned order to `liveIds` reproduces `liveIds` exactly while
 * keeping deleted ids anchored between their surviving neighbors across local and remote edits.
 */
function syncOrder(prevOrder: readonly string[], liveIds: readonly string[]): string[] {
  if (prevOrder.length === 0) return [...liveIds]
  if (liveIds.length === 0) return [...prevOrder]

  const livePos = new Map<string, number>()
  for (let i = 0; i < liveIds.length; i++) livePos.set(liveIds[i]!, i)

  const prevLive: string[] = []
  const prevLivePositions: number[] = []
  for (const id of prevOrder) {
    const pos = livePos.get(id)
    if (pos !== undefined) {
      prevLive.push(id)
      prevLivePositions.push(pos)
    }
  }

  if (prevLive.length === liveIds.length) {
    let increasing = true
    for (let i = 1; i < prevLivePositions.length; i++) {
      if (prevLivePositions[i]! < prevLivePositions[i - 1]!) {
        increasing = false
        break
      }
    }
    if (increasing) return prevOrder as string[]
  }

  const lisIndices = longestIncreasingSubsequenceIndices(prevLivePositions)
  const stationary = new Set<string>()
  for (const i of lisIndices) stationary.add(prevLive[i]!)
  const stationaryList = prevLive.filter((id) => stationary.has(id))
  const k = stationaryList.length

  const tombstones: string[][] = Array.from({ length: k + 1 }, () => [])
  let gap = 0
  for (const id of prevOrder) {
    if (stationary.has(id)) gap += 1
    else if (!livePos.has(id)) tombstones[gap]!.push(id)
  }

  const inserted: string[][] = Array.from({ length: k + 1 }, () => [])
  gap = 0
  for (const id of liveIds) {
    if (stationary.has(id)) gap += 1
    else inserted[gap]!.push(id)
  }

  const next: string[] = []
  for (let g = 0; g <= k; g++) {
    if (g === k && k > 0) {
      // Keep trailing tombstones ahead of newly appended items so undoing a delete restores its slot.
      next.push(...tombstones[g]!, ...inserted[g]!)
    } else {
      // Keep newly prepended or moved items ahead of leading/interior tombstones.
      next.push(...inserted[g]!, ...tombstones[g]!)
    }
    if (g < k) next.push(stationaryList[g]!)
  }
  return next
}

function moveId(ids: string[], id: string, index: number): void {
  const from = ids.indexOf(id)
  if (from < 0) return
  ids.splice(from, 1)
  ids.splice(Math.min(Math.max(0, index), ids.length), 0, id)
}

function resolveRestoreIndex(
  order: readonly string[],
  currentIds: readonly string[],
  id: string,
  fallback: number,
): number {
  const pos = order.indexOf(id)
  if (pos < 0) return Math.min(Math.max(0, fallback), currentIds.length)
  const live = new Set(currentIds)
  live.delete(id)
  let index = 0
  for (let i = 0; i < pos; i++) {
    if (live.has(order[i]!)) index += 1
  }
  return index
}

function resolveRestoreOps(
  ops: readonly CanvasOp[],
  doc: CanvasDoc,
  pageOrder: readonly string[],
  noteOrder: readonly string[],
): CanvasOp[] {
  let changed = false
  const workingPages = doc.pages.map((p) => p.id)
  const workingNotes = doc.notes.map((n) => n.id)
  const canvasIds = new Set(doc.canvases.map((c) => c.id))
  const pageCanvas = new Map(doc.pages.map((p) => [p.id, p.canvas]))
  const noteCanvas = new Map(doc.notes.map((n) => [n.id, n.canvas]))
  const addedPages = new Set<string>()
  const addedNotes = new Set<string>()

  const out: CanvasOp[] = ops.map((op) => {
    switch (op.op) {
      case 'add':
        if (op.object.type === 'page') {
          addedPages.add(op.object.id)
          pageCanvas.set(op.object.id, op.object.canvas)
          if (!workingPages.includes(op.object.id)) workingPages.push(op.object.id)
        } else if (op.object.type === 'note') {
          addedNotes.add(op.object.id)
          noteCanvas.set(op.object.id, op.object.canvas)
          if (!workingNotes.includes(op.object.id)) workingNotes.push(op.object.id)
        } else {
          canvasIds.add(op.object.id)
        }
        return op
      case 'order':
        if (addedPages.has(op.id)) {
          const index = resolveRestoreIndex(pageOrder, workingPages, op.id, op.index)
          moveId(workingPages, op.id, index)
          if (index === op.index) return op
          changed = true
          return { ...op, index }
        }
        if (addedNotes.has(op.id)) {
          const index = resolveRestoreIndex(noteOrder, workingNotes, op.id, op.index)
          moveId(workingNotes, op.id, index)
          if (index === op.index) return op
          changed = true
          return { ...op, index }
        }
        if (workingPages.includes(op.id)) moveId(workingPages, op.id, op.index)
        else if (workingNotes.includes(op.id)) moveId(workingNotes, op.id, op.index)
        return op
      case 'remove':
        if (canvasIds.has(op.id)) {
          canvasIds.delete(op.id)
          for (let i = workingPages.length - 1; i >= 0; i--) {
            if (pageCanvas.get(workingPages[i]!) === op.id) workingPages.splice(i, 1)
          }
          for (let i = workingNotes.length - 1; i >= 0; i--) {
            if (noteCanvas.get(workingNotes[i]!) === op.id) workingNotes.splice(i, 1)
          }
        } else {
          const pi = workingPages.indexOf(op.id)
          if (pi >= 0) workingPages.splice(pi, 1)
          const ni = workingNotes.indexOf(op.id)
          if (ni >= 0) workingNotes.splice(ni, 1)
        }
        return op
      default:
        return op
    }
  })

  return changed ? out : (ops as CanvasOp[])
}

export class CanvasHistory {
  private undoStack: CanvasHistoryStep[] = []
  private redoStack: CanvasHistoryStep[] = []
  private pageOrder: string[] = []
  private noteOrder: string[] = []

  constructor(private readonly maxDepth = CANVAS_UNDO_DEPTH) {}

  counts(): CanvasHistoryCounts {
    return { undo: this.undoStack.length, redo: this.redoStack.length }
  }

  /** Updates the shadow tombstone order from a live document snapshot (local or collaborative). */
  syncDoc(doc: CanvasDoc): void {
    const livePages = doc.pages.map((p) => p.id)
    const liveNotes = doc.notes.map((n) => n.id)
    this.pageOrder = this.pruneOrder(syncOrder(this.pageOrder, livePages), livePages)
    this.noteOrder = this.pruneOrder(syncOrder(this.noteOrder, liveNotes), liveNotes)
  }

  private referencedIds(): Set<string> {
    const ids = new Set<string>()
    for (const stack of [this.undoStack, this.redoStack]) {
      for (const step of stack) {
        for (const list of [step.undo, step.redo]) {
          for (const op of list) {
            if (op.op === 'add') ids.add(op.object.id)
            else ids.add(op.id)
          }
        }
      }
    }
    return ids
  }

  private pruneOrder(order: string[], liveIds: readonly string[]): string[] {
    if (order.length - liveIds.length <= MAX_UNREFERENCED_TOMBSTONES) return order
    const keep = new Set(liveIds)
    for (const id of this.referencedIds()) keep.add(id)
    let unreferenced = 0
    for (const id of order) {
      if (!keep.has(id)) unreferenced += 1
    }
    let drop = unreferenced - MAX_UNREFERENCED_TOMBSTONES
    if (drop <= 0) return order
    return order.filter((id) => {
      if (drop > 0 && !keep.has(id)) {
        drop -= 1
        return false
      }
      return true
    })
  }

  push(undo: CanvasOp[], redo: CanvasOp[], doc?: CanvasDoc): CanvasHistoryStep {
    if (doc) this.syncDoc(doc)
    const step: CanvasHistoryStep = { undo, redo }
    this.undoStack = [...this.undoStack.slice(-this.maxDepth + 1), step]
    this.redoStack = []
    return step
  }

  /** Removes a pushed step when the host refused its operations. */
  revertPush(step: CanvasHistoryStep): void {
    this.undoStack = this.undoStack.filter((entry) => entry !== step)
  }

  undo(doc?: CanvasDoc): CanvasHistoryStep | null {
    const step = this.undoStack.at(-1)
    if (!step) return null
    let resolved = step
    if (doc) {
      this.syncDoc(doc)
      const undo = resolveRestoreOps(step.undo, doc, this.pageOrder, this.noteOrder)
      if (undo !== step.undo) resolved = { ...step, undo }
    }
    this.undoStack = this.undoStack.slice(0, -1)
    this.redoStack = [...this.redoStack, resolved]
    return resolved
  }

  revertUndo(step: CanvasHistoryStep): void {
    if (this.redoStack.at(-1) !== step) return
    this.redoStack = this.redoStack.slice(0, -1)
    this.undoStack = [...this.undoStack, step]
  }

  redo(doc?: CanvasDoc): CanvasHistoryStep | null {
    const step = this.redoStack.at(-1)
    if (!step) return null
    let resolved = step
    if (doc) {
      this.syncDoc(doc)
      const redo = resolveRestoreOps(step.redo, doc, this.pageOrder, this.noteOrder)
      if (redo !== step.redo) resolved = { ...step, redo }
    }
    this.redoStack = this.redoStack.slice(0, -1)
    this.undoStack = [...this.undoStack, resolved]
    return resolved
  }

  revertRedo(step: CanvasHistoryStep): void {
    if (this.undoStack.at(-1) !== step) return
    this.undoStack = this.undoStack.slice(0, -1)
    this.redoStack = [...this.redoStack, step]
  }
}
