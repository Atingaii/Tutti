import { useCallback, useEffect, useMemo, useRef, useState } from 'react'
import { useTranslation } from 'react-i18next'
import type { CanvasState } from '@shared/artifact-canvas'
import { CANVAS_LIMITS, type CanvasDoc, type CanvasOp } from '@shared/canvas-doc'
import { applyLoose, CanvasHistory, inverseOps } from '@shared/canvas-history'
import { toast } from '@renderer/components/ui/toast'
import { artifactHost, errorMessage, host } from '@renderer/lib/host'
import { onArtifactEvent } from '@renderer/stores/artifacts'
import { useArtifactHostConnected } from './artifact-host'

interface Sent {
  seq: number
  ops: CanvasOp[]
}

/**
 * The live canvas document of an artifact, while `enabled`: the host's, with this client's
 * changes on top until the host has applied them. Changes show at once; undo and redo step through
 * this client's own.
 */
export function useCanvasDoc(id: string, enabled: boolean) {
  const { t } = useTranslation('artifacts')
  const connected = useArtifactHostConnected(id)
  const client = useMemo(() => `c${crypto.randomUUID().replace(/-/g, '').slice(0, 20)}`, [])
  const [state, setState] = useState<CanvasState | null>(null)
  const confirmed = useRef<CanvasDoc | null>(null)
  const sent = useRef<Sent[]>([])
  const nextSeq = useRef(1)
  const [view, setView] = useState<CanvasDoc | null>(null)
  const [preview, setPreview] = useState<CanvasOp[] | null>(null)
  const current = useRef<CanvasDoc | null>(null)
  const steps = useRef<CanvasHistory>(new CanvasHistory())
  const [history, setHistory] = useState({ undo: 0, redo: 0 })
  const [failed, setFailed] = useState(false)
  // Bumped to read the host's document again, after a version that has none replaced it.
  const [reads, setReads] = useState(0)

  const recompute = useCallback(() => {
    const base = confirmed.current
    const next = base ? sent.current.reduce((doc, s) => applyLoose(doc, s.ops), base) : null
    if (next) steps.current.syncDoc(next)
    current.current = next
    setView(next)
  }, [])

  const artifactHostId = artifactHost(id)
  useEffect(() => {
    steps.current = new CanvasHistory()
    setHistory(steps.current.counts())
    confirmed.current = null
    sent.current = []
    setState(null)
    setPreview(null)
    recompute()
  }, [id, artifactHostId, recompute])
  useEffect(() => {
    if (!enabled || !connected) return
    let live = true
    host('artifacts.canvas', { id }).then(
      (next) => {
        if (!live) return
        confirmed.current = next.doc
        sent.current = []
        setState(next)
        setFailed(false)
        recompute()
      },
      () => {
        if (live) setFailed(true)
      },
    )
    const off = onArtifactEvent((event, hostId) => {
      if (event.type !== 'artifacts.canvas' || event.id !== id) return
      if (hostId !== artifactHost(id)) return
      if (event.doc) {
        confirmed.current = event.doc
        setState((s) => ({
          version: event.version ?? s?.version ?? 0,
          seq: event.seq,
          doc: event.doc!,
          legacy: false,
        }))
      } else if (event.ops && confirmed.current) {
        confirmed.current = applyLoose(confirmed.current, event.ops)
        if (event.client === client) {
          sent.current = sent.current.filter((s) => s.seq !== event.clientSeq)
        }
      }
      recompute()
    })
    return () => {
      live = false
      off()
    }
  }, [id, enabled, connected, client, recompute, reads, artifactHostId])

  const send = useCallback(
    (ops: CanvasOp[], onRefused?: () => void) => {
      if (ops.length === 0) return
      const seq = nextSeq.current++
      sent.current = [...sent.current, { seq, ops }]
      recompute()
      host('artifacts.canvasOps', { id, ops, client, clientSeq: seq }).catch((reason: unknown) => {
        if (!sent.current.some((s) => s.seq === seq)) return
        onRefused?.()
        setHistory(steps.current.counts())
        toast(errorMessage(reason), undefined, { tone: 'warning' })
        sent.current = sent.current.filter((s) => s.seq !== seq)
        recompute()
      })
    },
    [id, client, recompute],
  )

  /** Applies a change of this client's, which undo can take back. */
  const apply = useCallback(
    (ops: CanvasOp[]) => {
      const doc = current.current
      if (!doc || ops.length === 0) return
      const stack = steps.current
      const inverse = inverseOps(doc, ops)
      // Restoring deleted frames may need extra operations to reconnect their arrows.
      if (inverse.length > CANVAS_LIMITS.ops) {
        toast(t('board.tooManyChanges'), undefined, { tone: 'warning' })
        return
      }
      const step = stack.push(inverse, ops, doc)
      setHistory(stack.counts())
      send(ops, () => stack.revertPush(step))
    },
    [send, t],
  )

  const undo = useCallback(() => {
    const stack = steps.current
    const step = current.current && stack.undo(current.current)
    if (!step) return
    setHistory(stack.counts())
    send(step.undo, () => stack.revertUndo(step))
  }, [send])

  const redo = useCallback(() => {
    const stack = steps.current
    const step = current.current && stack.redo(current.current)
    if (!step) return
    setHistory(stack.counts())
    send(step.redo, () => stack.revertRedo(step))
  }, [send])

  const shown = useMemo(() => (view && preview ? applyLoose(view, preview) : view), [view, preview])

  return {
    doc: shown,
    /** The document without a preview under way, which changes start from. */
    base: view,
    legacy: state?.legacy ?? false,
    version: state?.version ?? null,
    failed,
    apply,
    preview: setPreview,
    undo,
    redo,
    canUndo: history.undo > 0,
    canRedo: history.redo > 0,
    /** Splits an old canvas into the canvas format, with a first change. */
    start: send,
    /** Reads the document again, as after an earlier version without one was restored. */
    reload: () => setReads((n) => n + 1),
  }
}

export type CanvasDocState = ReturnType<typeof useCanvasDoc>

/** An earlier version's document, shown as it is: nothing changes it. */
export function staticCanvas(doc: CanvasDoc): CanvasDocState {
  const none = (): void => {}
  return {
    doc,
    base: doc,
    legacy: false,
    version: null,
    failed: false,
    apply: none,
    preview: none,
    undo: none,
    redo: none,
    canUndo: false,
    canRedo: false,
    start: none,
    reload: none,
  }
}
