import { fenceBareMathIncremental, type BareMathState } from '@shared/markdown-bare-tex'
import { joinCodeNotes, mayHoldReplyCards } from '@shared/reply-cards'
import { fenceInlineSvgIncremental, type InlineSvgState } from './inline-svg'
import { fenceBracketMathIncremental, type BracketMathState } from './maths'

/**
 * Combined incremental preprocessing state for `fenceInlineSvg`, `fenceBracketMath`, and
 * `fenceBareMath`.
 */
export interface PreprocessedMarkdown {
  markdown: string
  live: boolean
  output: string
  joinedNotes: boolean
  svg: InlineSvgState
  math: BracketMathState
  bareMath: BareMathState
}

/**
 * Runs inline SVG fencing, bracket math fencing, and conservative bare-TeX block fencing
 * incrementally while `markdown` grows during streaming, reusing settled prefixes from `previous`
 * so each frame scans only the unsettled tail.
 */
export function preprocessMarkdown(
  markdown: string,
  live: boolean,
  previous?: PreprocessedMarkdown,
  trustedAppend = false,
  validateBareTex?: (tex: string) => boolean,
): PreprocessedMarkdown {
  if (
    previous &&
    previous.markdown === markdown &&
    previous.live === live &&
    previous.bareMath.validate === validateBareTex
  ) {
    return previous
  }
  // Moving a code card's trailing notes inside its fence can change an earlier line.
  const joined = mayHoldReplyCards(markdown) ? joinCodeNotes(markdown, live) : markdown
  const joinedNotes = joined !== markdown
  const appended = trustedAppend && !joinedNotes && !previous?.joinedNotes
  const svg = fenceInlineSvgIncremental(joined, live, previous?.svg, appended)
  const svgAppended = appended && !svg.active && !previous?.svg.active
  const math = fenceBracketMathIncremental(svg.output, live, previous?.math, svgAppended)
  const mathAppended = svgAppended && !math.active && !previous?.math.active
  const bareMath = fenceBareMathIncremental(
    math.output,
    live,
    previous?.bareMath,
    mathAppended,
    validateBareTex,
  )
  return { markdown, live, output: bareMath.output, joinedNotes, svg, math, bareMath }
}
