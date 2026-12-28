import { useEffectEvent, useLayoutEffect, useRef, useState, type RefObject } from 'react'
import { useTranslation } from 'react-i18next'
import {
  MIN_TAB_PX,
  computeTabRowFit,
  createTabRowFitController as createSharedTabRowFitController,
  measureTabRowMetrics as measureSharedTabRowMetrics,
  type TabElementLike,
  type TabHeadChildLike,
  type TabHeadElementLike,
  type TabRowElementLike,
  type TabRowFitController,
  type TabRowFitControllerOptions,
  type TabRowFitResult,
  type TabRowMetrics,
} from '@shared/tab-row-fit'
import { useSettingsStore } from '@renderer/stores/settings'
import { useTerminalsStore } from '@renderer/stores/terminals'
import { createShellResizeDeferrer } from './shell-resize'

export {
  MIN_TAB_PX,
  computeTabRowFit,
  type TabElementLike,
  type TabHeadChildLike,
  type TabHeadElementLike,
  type TabRowElementLike,
  type TabRowFitController,
  type TabRowFitControllerOptions,
  type TabRowFitResult,
  type TabRowMetrics,
}

function revealTab(strip: HTMLElement | null, index: number): void {
  if (!strip || index < 0 || strip.scrollWidth <= strip.clientWidth) return
  const tab = strip.querySelectorAll<HTMLElement>(':scope > [data-kettu-slot="tab"]')[index]
  if (!tab) return
  // scrollIntoView can also move the application behind an open popover.
  const bounds = strip.getBoundingClientRect()
  const rect = tab.getBoundingClientRect()
  if (rect.left < bounds.left) strip.scrollLeft += Math.floor(rect.left - bounds.left)
  else if (rect.right > bounds.right) strip.scrollLeft += Math.ceil(rect.right - bounds.right)
}

function defaultReadColumnGap(el: unknown): number {
  if (typeof getComputedStyle !== 'function') return 0
  return Number.parseFloat(getComputedStyle(el as Element).columnGap) || 0
}

function defaultReadHorizontalPadding(el: unknown): number {
  if (typeof getComputedStyle !== 'function') return 0
  const style = getComputedStyle(el as Element)
  return (Number.parseFloat(style.paddingLeft) || 0) + (Number.parseFloat(style.paddingRight) || 0)
}

/**
 * Measures each tab's natural width and the strip's static sibling overhead once.
 * Returns `null` when tabs exist but layout has not painted yet (all zero widths), so the caller
 * retries on the first non-zero resize instead of caching zeros.
 */
export function measureTabRowMetrics(
  row: TabRowElementLike,
  head: TabHeadElementLike,
  readColumnGap: (el: unknown) => number = defaultReadColumnGap,
  readHorizontalPadding: (el: unknown) => number = defaultReadHorizontalPadding,
): TabRowMetrics | null {
  return measureSharedTabRowMetrics(row, head, readColumnGap, readHorizontalPadding)
}

/**
 * Caches tab natural widths by signature so `ResizeObserver` callbacks only read
 * `head.clientWidth` without toggling `data-measuring` or forcing synchronous reflows.
 */
export function createTabRowFitController(
  row: TabRowElementLike,
  head: TabHeadElementLike,
  onTightChange: (tight: boolean) => void,
  options?: TabRowFitControllerOptions,
): TabRowFitController {
  return createSharedTabRowFitController(row, head, onTightChange, {
    ...options,
    readColumnGap: options?.readColumnGap ?? defaultReadColumnGap,
    readHorizontalPadding: options?.readHorizontalPadding ?? defaultReadHorizontalPadding,
  })
}

/**
 * Shared tab-row fit hook used by both the side panel tab bar and the bottom terminal dock.
 * Re-measures natural widths only when the tab signature, typography, zoom, or locale changes.
 */
export function useTabRowFit(
  signature: string,
  panel: string,
  items: readonly { id: string; selected: boolean }[],
): {
  stripRef: RefObject<HTMLDivElement | null>
  tight: boolean
} {
  const stripRef = useRef<HTMLDivElement>(null)
  const controllerRef = useRef<TabRowFitController | null>(null)
  const [tight, setTight] = useState(false)
  // Split terminals have two selected tabs. Reveal only the one taking input.
  const right = useTerminalsStore((s) => s.split[panel])
  const focusRight = useTerminalsStore((s) => !!s.split[panel] && s.focusedSide[panel] === 'right')
  const focused = items.findIndex(
    (item) => item.selected && (focusRight ? item.id === right : item.id !== right),
  )
  const selected = focused >= 0 ? focused : items.findIndex((item) => item.selected)
  const reveal = useEffectEvent(() => revealTab(stripRef.current, selected))
  const { i18n } = useTranslation()
  const textSize = useSettingsStore((s) => s.settings.appearance.textSize)
  const uiFont = useSettingsStore((s) => s.settings.appearance.fonts.ui)
  const uiCjkFont = useSettingsStore((s) => s.settings.appearance.fonts.uiCjk)
  const zoom = useSettingsStore((s) => s.settings.appearance.zoom)
  const fullSignature = `${signature}\0${textSize}|${uiFont ?? ''}|${uiCjkFont ?? ''}|${zoom}|${i18n.language}`

  useLayoutEffect(() => {
    const row = stripRef.current
    const head = row?.parentElement
    if (!row || !head) return
    const controller = createTabRowFitController(row, head, setTight)
    controllerRef.current = controller
    const resize = () => {
      controller.resize()
      reveal()
    }
    const resizeDefer = createShellResizeDeferrer(head, resize)
    const observer = new ResizeObserver(() => {
      if (resizeDefer.defer()) return
      resize()
    })
    observer.observe(head)
    // A wider intermediate layout can clamp scrollLeft to zero. The strip can
    // shrink again with the same selected tab, head width and icon layout.
    observer.observe(row)
    let cancelled = false
    const fonts = typeof document !== 'undefined' ? document.fonts : undefined
    if (fonts && fonts.status !== 'loaded') {
      void fonts.ready.then(() => {
        if (!cancelled) controller.invalidate()
      })
    }
    return () => {
      cancelled = true
      resizeDefer.dispose()
      observer.disconnect()
      if (controllerRef.current === controller) controllerRef.current = null
    }
  }, [])

  useLayoutEffect(() => {
    controllerRef.current?.updateSignature(fullSignature)
  }, [fullSignature])

  useLayoutEffect(() => {
    revealTab(stripRef.current, selected)
  }, [selected, tight])

  return { stripRef, tight }
}
