// Adapted from https://github.com/citrolabs/ego-lite/blob/aa6659cf86bb3e0e16625baa1d5785bbad0e38f5/package/ego-browser/src/driver/pointer.ts
// Copyright (c) 2026 CitroLabs. MIT license in ./LICENSE.
type Point = { x: number; y: number }
type MouseEventOptions = {
  button?: string
  buttons?: number
  clickCount?: number
  deltaX?: number
  deltaY?: number
}
export async function dispatchMouse(
  browserCdp: (method: string, params: Record<string, unknown>) => Promise<unknown>,
  point: Point,
  type: string,
  options: MouseEventOptions = {},
) {
  await browserCdp('Input.dispatchMouseEvent', {
    type,
    x: point.x,
    y: point.y,
    ...options,
  })
}
