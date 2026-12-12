import { useEffect, useRef, useState } from 'react'
import { useTranslation } from 'react-i18next'
import type { BrowserAction } from '@shared/browser-workspace'
import { Skeleton } from '@renderer/components/ui/skeleton'
import { browserCommand, browserProblem, displayBrowserUpdate } from '@renderer/web/browser'

/** Keep image updates out of React and off the session event stream. A slow viewer can
 * only have one outstanding frame request, and a hidden page lets the capture expire. */
export function WorkspacePage({
  sessionId,
  tab,
  locked,
  fit,
}: {
  sessionId: string
  tab: string
  locked: boolean
  fit: boolean
}) {
  const { t } = useTranslation('browser')
  const box = useRef<HTMLDivElement>(null)
  const image = useRef<HTMLImageElement>(null)
  const input = useRef<HTMLTextAreaElement>(null)
  const [ready, setReady] = useState(false)
  const [lost, setLost] = useState(false)
  useEffect(() => {
    const img = image.current!
    let stopped = false,
      after = 0,
      version = 0,
      timer = 0
    const watch = async () => {
      if (stopped) return
      if (document.hidden) {
        timer = window.setTimeout(watch, 1000)
        return
      }
      const before = performance.now()
      try {
        const result = await browserCommand(sessionId, { kind: 'watch', tab, after, version })
        if (stopped) return
        displayBrowserUpdate(sessionId, result)
        if (result.state.selected !== tab) return
        version = result.version
        if (result.frame?.tab === tab) {
          after = result.frame.seq
          img.src = 'data:image/jpeg;base64,' + result.frame.jpeg
        }
        setLost(false)
        timer = window.setTimeout(watch, Math.max(0, 100 - (performance.now() - before)))
      } catch {
        if (stopped) return
        setLost(true)
        timer = window.setTimeout(watch, 2500)
      }
    }
    void watch()
    return () => {
      stopped = true
      clearTimeout(timer)
    }
  }, [sessionId, tab])
  useEffect(() => {
    if (locked || !fit) return
    let timer = 0
    const observer = new ResizeObserver(([entry]) => {
      const { width, height } = entry.contentRect
      if (!width || !height) return
      clearTimeout(timer)
      timer = window.setTimeout(
        () =>
          void browserCommand(sessionId, {
            kind: 'resize',
            tab,
            width: Math.max(240, Math.min(1920, Math.round(width))),
            height: Math.max(120, Math.min(1440, Math.round(height))),
          }).catch(() => {}),
        150,
      )
    })
    observer.observe(box.current!)
    return () => {
      clearTimeout(timer)
      observer.disconnect()
    }
  }, [sessionId, tab, locked, fit])
  useEffect(() => {
    if (locked || !ready || lost) return
    const img = image.current!,
      field = input.current!
    const controller = new AbortController()
    const { signal } = controller
    let pending: BrowserAction[] = []
    let sending = false
    async function drain() {
      if (sending) return
      sending = true
      try {
        while (pending.length && !signal.aborted) await browserCommand(sessionId, pending.shift()!)
      } catch (err) {
        pending = []
        if (!signal.aborted) browserProblem(sessionId, err)
      } finally {
        sending = false
      }
    }
    const send = (event: BrowserAction) => {
      const last = pending.at(-1)
      if (event.kind === 'move' && last?.kind === 'move') pending.pop()
      if (event.kind === 'wheel' && last?.kind === 'wheel') {
        const bound = (n: number) => Math.max(-10000, Math.min(10000, n))
        event.dx = bound(last.dx + event.dx)
        event.dy = bound(last.dy + event.dy)
        pending.pop()
      }
      if (pending.length < 128 || event.kind === 'up') pending.push(event)
      void drain()
    }
    const point = (event: MouseEvent) => {
      const rect = img.getBoundingClientRect()
      const scale = Math.min(rect.width / img.naturalWidth, rect.height / img.naturalHeight)
      const x = (event.clientX - rect.left - rect.width / 2) / (img.naturalWidth * scale) + 0.5
      const y = (event.clientY - rect.top - rect.height / 2) / (img.naturalHeight * scale) + 0.5
      return {
        x: Math.max(0, Math.min(1, x)),
        y: Math.max(0, Math.min(1, y)),
        inside: x >= 0 && x <= 1 && y >= 0 && y <= 1,
      }
    }
    let last = 0,
      clicks = 1,
      lastX = 0,
      lastY = 0
    img.addEventListener(
      'pointerdown',
      (e) => {
        const { x, y, inside } = point(e)
        if (!inside || e.button !== 0) return
        e.preventDefault()
        field.focus({ preventScroll: true })
        img.setPointerCapture(e.pointerId)
        clicks =
          e.timeStamp - last < 450 && Math.hypot(lastX - e.clientX, lastY - e.clientY) < 4
            ? (clicks % 3) + 1
            : 1
        last = e.timeStamp
        lastX = e.clientX
        lastY = e.clientY
        send({ kind: 'down', x, y, buttons: 1, clicks, tab })
      },
      { signal },
    )
    img.addEventListener(
      'pointermove',
      (e) => {
        const { x, y, inside } = point(e)
        if (inside || img.hasPointerCapture(e.pointerId))
          send({ kind: 'move', x, y, buttons: e.buttons & 1, clicks: 0, tab })
      },
      { signal },
    )
    const up = (e: PointerEvent) => {
      if (!img.hasPointerCapture(e.pointerId)) return
      const { x, y } = point(e)
      send({ kind: 'up', x, y, buttons: 0, clicks, tab })
    }
    img.addEventListener('pointerup', up, { signal })
    img.addEventListener('pointercancel', up, { signal })
    img.addEventListener(
      'wheel',
      (e) => {
        const { x, y, inside } = point(e)
        if (!inside) return
        e.preventDefault()
        const scale = e.deltaMode === 1 ? 16 : e.deltaMode === 2 ? img.clientHeight : 1
        const delta = (v: number) => Math.max(-10000, Math.min(10000, v * scale))
        send({ kind: 'wheel', tab, x, y, dx: delta(e.deltaX), dy: delta(e.deltaY) })
      },
      { signal, passive: false },
    )
    field.addEventListener(
      'keydown',
      (e) => {
        e.stopPropagation()
        if (
          e.isComposing ||
          e.keyCode === 229 ||
          e.key === 'Process' ||
          e.key === 'Dead' ||
          ['Control', 'Alt', 'Shift', 'Meta'].includes(e.key)
        )
          return
        if ((e.ctrlKey || e.metaKey) && ['v', 'c', 'x'].includes(e.key.toLowerCase())) return
        if (e.key.length === 1 && !e.ctrlKey && !e.metaKey && !e.altKey) return
        e.preventDefault()
        send({
          kind: 'key',
          tab,
          key: e.key,
          modifiers: (e.altKey ? 1 : 0) | (e.ctrlKey || e.metaKey ? 2 : 0) | (e.shiftKey ? 8 : 0),
        })
      },
      { signal },
    )
    const commit = () => {
      const text = field.value
      field.value = ''
      if (text) send({ kind: 'text', tab, text: text.slice(0, 65536) })
    }
    field.addEventListener(
      'input',
      (e) => {
        if (!(e as InputEvent).isComposing) commit()
      },
      { signal },
    )
    field.addEventListener('compositionend', commit, { signal })
    return () => controller.abort()
  }, [sessionId, tab, ready, locked, lost])
  return (
    <div
      className="absolute inset-0 flex items-center justify-center overflow-hidden bg-muted/30"
      ref={box}
    >
      {!ready && !lost && <Skeleton className="absolute inset-0" />}
      <img
        ref={image}
        className="size-full touch-none object-contain select-none"
        alt={t('workspace.preview')}
        draggable={false}
        hidden={!ready}
        onLoad={() => setReady(true)}
      />
      {!locked && (
        <textarea
          ref={input}
          autoComplete="off"
          autoCapitalize="off"
          spellCheck={false}
          aria-label={t('workspace.input')}
          className="pointer-events-none absolute bottom-0 left-0 size-px opacity-0"
        />
      )}
      {lost && (
        <span
          role="status"
          className="absolute rounded-lg bg-background px-3 py-2 text-ui shadow-card"
        >
          {t('workspace.reconnecting')}
        </span>
      )}
    </div>
  )
}
