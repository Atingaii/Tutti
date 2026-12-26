import {
  cellName,
  CHART_HEIGHT,
  CHART_WIDTH,
  isSheetChart,
  parseCell,
  parseRange,
  rangeName,
  SHEET_LIMITS,
  type SheetChart,
} from '@shared/artifact-sheet'
import { commitNumberInput } from '@shared/numeric-input'

/** The viewer and the host accept the same chart shape, including older workbooks with defaults. */
export function editChart(chart: SheetChart, form: FormData): SheetChart | null {
  const read = (key: string) => String(form.get(key) ?? '').trim()
  const data = parseRange(read('data'))
  const at = parseCell(read('at'))
  if (!data || !at) return null
  const title = read('title')
  const legend = read('legend')
  const size = (field: 'width' | 'height', fallback: number) => {
    const result = commitNumberInput(read(field), chart[field] ?? fallback, {
      min: SHEET_LIMITS.chartMinSize,
      max: SHEET_LIMITS.chartSize,
    })
    return result.value === fallback && chart[field] === undefined ? {} : { [field]: result.value }
  }
  const next = {
    type: read('type'),
    data: rangeName(data),
    at: cellName(at),
    ...(title && { title }),
    ...(read('by') === 'rows' && { by: 'rows' }),
    ...(legend !== 'auto' && { legend: legend === 'on' }),
    ...size('width', CHART_WIDTH),
    ...size('height', CHART_HEIGHT),
  }
  return isSheetChart(next) ? next : null
}
