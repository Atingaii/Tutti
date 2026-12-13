// The Tutti wordmark and how it pairs with the icon, whose drawing is build/icon.png. The
// renderer draws the lockup through components/brand.tsx; tools/brand builds the images from both.

/** Tutti outlines at a font size of 100 with a baseline of zero. */
export const WORDMARK = {
  path: 'M1 -72H58V-62H35V0H24V-62H1Z M59 -54H69V-23Q69 -8 82 -8Q96 -8 96 -25V-54H106V0H97V-7Q91 1 80 1Q59 1 59 -23Z M114 -54H124V-69H134V-54H150V-45H134V-18Q134 -7 144 -9L150 -10V-1Q146 0 141 0Q124 0 124 -17V-45H114Z M155 -54H165V-69H175V-54H191V-45H175V-18Q175 -7 185 -9L191 -10V-1Q187 0 182 0Q165 0 165 -17V-45H155Z M201 -54H211V0H201Z M201 -74H211V-63H201Z',
  advance: 216,
  // The font's typographic ascent and descent, which place the baseline in a line box.
  ascent: 106.6,
  descent: 30,
}

const FONT_SIZE = 100

export type LockupLayout = 'horizontal' | 'vertical'

export interface LockupGeometry {
  width: number
  height: number
  /** The icon's square canvas, transparent margin included, placed in the lockup. */
  icon: { x: number; y: number; size: number }
  /** Where the wordmark's origin, its baseline at the left edge, sits. */
  text: { x: number; y: number }
}

// The wordmark sits in a line box one font size tall, as text with a line height of 1 does.
function baselineInLineBox(top: number): number {
  const content = WORDMARK.ascent + WORDMARK.descent
  return top + (FONT_SIZE - content) / 2 + WORDMARK.ascent
}

/**
 * The fixed lockups at a font size of 100. Horizontal: the icon is 1.6 font sizes square, 0.4 from
 * the wordmark, both centred vertically. Vertical: 3 square, 0.5 above the wordmark.
 */
export function lockupGeometry(layout: LockupLayout): LockupGeometry {
  if (layout === 'horizontal') {
    const size = 1.6 * FONT_SIZE
    const height = Math.max(size, FONT_SIZE)
    const textX = size + 0.4 * FONT_SIZE
    return {
      width: textX + WORDMARK.advance,
      height,
      icon: { x: 0, y: (height - size) / 2, size },
      text: { x: textX, y: baselineInLineBox((height - FONT_SIZE) / 2) },
    }
  }
  const size = 3 * FONT_SIZE
  const width = Math.max(size, WORDMARK.advance)
  const textTop = size + 0.5 * FONT_SIZE
  return {
    width,
    height: textTop + FONT_SIZE,
    icon: { x: (width - size) / 2, y: 0, size },
    text: { x: (width - WORDMARK.advance) / 2, y: baselineInLineBox(textTop) },
  }
}
