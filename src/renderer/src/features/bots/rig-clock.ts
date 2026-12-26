// Adapted from https://github.com/KettuAI/Kettu/blob/v0.1.109/src/renderer/src/features/bots/rig-clock.ts
import { subscribePageVisibility, subscribeWindowBlurred } from '@renderer/lib/page-visibility'
import { canPlayAvatar } from './avatar-motion'

type Tick = (seconds: number) => void
const listeners = new Set<Tick>()
let frame: number | undefined
let last: number | undefined
let unsubscribe: (() => void) | undefined

function step(now: number): void {
  frame = undefined
  // Count only time the user could see, even after a suspended tab or a long task.
  const dt = last === undefined ? 1 / 60 : Math.min((now - last) / 1000, 0.05)
  last = now
  for (const tick of listeners) tick(dt)
  schedule()
}

function schedule(): void {
  if (listeners.size > 0 && canPlayAvatar()) {
    frame ??= requestAnimationFrame(step)
  } else {
    if (frame !== undefined) cancelAnimationFrame(frame)
    frame = last = undefined
  }
}

export function subscribeRigClock(tick: Tick): () => void {
  if (!listeners.size) {
    const visibility = subscribePageVisibility(schedule)
    const focus = subscribeWindowBlurred(schedule)
    unsubscribe = () => {
      visibility()
      focus()
    }
  }
  listeners.add(tick)
  schedule()
  return () => {
    listeners.delete(tick)
    if (!listeners.size) {
      unsubscribe?.()
      unsubscribe = undefined
      schedule()
    }
  }
}
