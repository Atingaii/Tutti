import type { KeyboardEvent } from 'react'
/** Keyboard helper for clickable card shells (`Enter` or `Space` opens the item page). */
export function cardKeyDown(onOpen: () => void) {
  return (event: KeyboardEvent<HTMLElement>) => {
    if (event.target !== event.currentTarget) return
    if (event.key === 'Enter' || event.key === ' ') {
      event.preventDefault()
      onOpen()
    }
  }
}
