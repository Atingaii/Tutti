// Adapted from https://github.com/KettuAI/Kettu/blob/v0.1.109/src/renderer/src/features/bots/rest-turns.ts
import { useEffect, useEffectEvent, type RefObject } from 'react'
import { isPageHidden, isWindowBlurred } from '@renderer/lib/page-visibility'
import { prefersReducedMotion } from '@renderer/stores/settings'

export function canPlayAvatar(): boolean {
  return !isPageHidden() && !isWindowBlurred() && !prefersReducedMotion()
}

// A window repaints even for one moving icon. Share one turn among visible idle avatars.
const resting = new Map<Element, () => void>()
let timer: number | undefined
let last: Element | undefined

function scheduleTurn(): void {
  if (!resting.size) {
    clearTimeout(timer)
    timer = undefined
    return
  }
  if (timer !== undefined) return
  timer = window.setTimeout(
    () => {
      timer = undefined
      if (canPlayAvatar()) {
        const visible = [...resting.keys()].filter((el) => {
          const { top, bottom, left, right, width } = el.getBoundingClientRect()
          return width > 0 && bottom > 0 && right > 0 && top < innerHeight && left < innerWidth
        })
        const waiting = visible.length > 1 ? visible.filter((el) => el !== last) : visible
        last = waiting[Math.floor(Math.random() * waiting.length)]
        if (last) resting.get(last)?.()
      }
      scheduleTurn()
    },
    30_000 + Math.random() * 30_000,
  )
}

export function useRestTurns(ref: RefObject<Element | null>, active: boolean, play: () => void) {
  const turn = useEffectEvent(play)
  useEffect(() => {
    const el = ref.current
    if (!el || !active) return
    resting.set(el, () => turn())
    scheduleTurn()
    return () => {
      resting.delete(el)
      if (last === el) last = undefined
      scheduleTurn()
    }
  }, [ref, active])
}

export function useBeat(ref: RefObject<Element | null>, state?: 'idle' | 'needs') {
  // Drop the one-shot animations for one rendered frame to replay them.
  const replay = () => {
    const el = ref.current
    if (!el) return
    el.setAttribute('data-rest', '')
    requestAnimationFrame(() => requestAnimationFrame(() => el.removeAttribute('data-rest')))
  }
  useRestTurns(ref, state === 'idle', replay)
  const signal = useEffectEvent(replay)
  useEffect(() => {
    if (state !== 'needs') return
    let timer: number
    const schedule = () => {
      timer = window.setTimeout(
        () => {
          if (canPlayAvatar()) signal()
          schedule()
        },
        4000 + Math.random() * 2000,
      )
    }
    schedule()
    return () => clearTimeout(timer)
  }, [state])
}
