import { isSearchState, type SessionSearchFilters } from '@shared/session-search'

export interface SessionQuery {
  text: string
  area?: 'title' | 'messages'
  filters?: SessionSearchFilters
}

function localDay(value: string): number | undefined {
  if (!/^\d{4}-\d{2}-\d{2}$/.test(value)) return
  const start = new Date(value + 'T00:00:00')
  if (
    start.getFullYear() === Number(value.slice(0, 4)) &&
    start.getMonth() + 1 === Number(value.slice(5, 7)) &&
    start.getDate() === Number(value.slice(8)) &&
    start.getTime() >= 0
  )
    return start.getTime()
}

/** Unrecognized operators and invalid calendar dates remain searchable text. */
export function parseSessionQuery(raw: string): SessionQuery {
  if (!raw.includes(':')) return { text: raw }
  const words: string[] = []
  let area: SessionQuery['area']
  const filters: SessionSearchFilters = {}
  for (const token of raw.trim().split(/\s+/)) {
    const match = /^(in|agent|model|after|before|is):(.+)$/i.exec(token)
    if (!match) {
      words.push(token.replace(/^\\(?=(?:in|agent|model|after|before|is):)/i, ''))
      continue
    }
    const key = match[1]!.toLowerCase()
    const value = match[2]!
    const lower = value.toLowerCase()
    if (key === 'in' && (lower === 'title' || lower === 'messages')) area = lower
    else if (key === 'is' && isSearchState(lower)) filters.state = lower
    else if ((key === 'model' || key === 'agent') && value.length <= 200 && !value.includes('\0'))
      filters[key] = value
    else if (key === 'before' || key === 'after') {
      const time = localDay(value)
      if (time === undefined) words.push(token)
      else filters[key] = time
    } else words.push(token)
  }
  return { text: words.join(' '), area, filters: Object.keys(filters).length ? filters : undefined }
}
