// Adapted from https://github.com/KettuAI/Kettu/commit/e41eaf87c
import { create } from 'zustand'

/** Where the window stands: how far from the bottom right corner, and its size. */
export interface SidePlace {
  right: number
  bottom: number
  width: number
  height: number
}

/** Its margins, which it also keeps when it is moved and the area around it gets smaller. */
export const SIDE_EDGE = 14
export const SIDE_MARGIN = 8
export const SIDE_MIN = { width: 320, height: 240 }

export const SIDE_HOME: SidePlace = {
  right: SIDE_EDGE,
  bottom: SIDE_EDGE,
  width: 420,
  height: 440,
}

const PLACE_KEY = 'tutti.side-window.v1'

const isLength = (value: unknown, least: number): value is number =>
  typeof value === 'number' && Number.isFinite(value) && value >= least

export const useSidesStore = create<{ place: SidePlace }>(() => ({ place: readPlace() }))

function readPlace(): SidePlace {
  try {
    const saved = JSON.parse(localStorage.getItem(PLACE_KEY) ?? 'null') as Partial<SidePlace> | null
    if (
      saved &&
      isLength(saved.right, 0) &&
      isLength(saved.bottom, 0) &&
      isLength(saved.width, SIDE_MIN.width) &&
      isLength(saved.height, SIDE_MIN.height)
    ) {
      const { right, bottom, width, height } = saved
      return { right, bottom, width, height }
    }
  } catch {
    // Without storage it stands where it does at first.
  }
  return SIDE_HOME
}

export function setSidePlace(place: SidePlace): void {
  useSidesStore.setState({ place })
  try {
    localStorage.setItem(PLACE_KEY, JSON.stringify(place))
  } catch {
    // It keeps the place until the window reloads.
  }
}

/** The place as it fits an area of this size, whole and off its edges. */
export function placeWithin(place: SidePlace, area: { width: number; height: number }): SidePlace {
  const most = {
    width: Math.max(0, area.width - 2 * SIDE_MARGIN),
    height: Math.max(0, area.height - 2 * SIDE_MARGIN),
  }
  const width = Math.min(place.width, most.width)
  const height = Math.min(place.height, most.height)
  const between = (value: number, end: number): number =>
    Math.max(SIDE_MARGIN, Math.min(value, end - SIDE_MARGIN))
  return {
    width,
    height,
    right: between(place.right, area.width - width),
    bottom: between(place.bottom, area.height - height),
  }
}
