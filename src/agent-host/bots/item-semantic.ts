import { setImmediate } from 'node:timers/promises'
import { effective } from '@shared/bot-item-brief'
import { forEachToken, type Candidate } from './items-recall'

interface ItemDocument {
  readonly id: string
  readonly text: string
  readonly revision: number
}

export type ItemSearch = (
  query: string,
  documents: readonly ItemDocument[],
) => Promise<ReadonlyMap<string, number>>

const MAX_ITEMS = 512
const MAX_CHARS = 1024
const MAX_TERMS = 64
const MAX_DECISIONS = 64
const MAX_EXAMPLES = 8
const MAX_SUGGESTIONS = 3
const MIN_SIMILARITY = 0.25
const MIN_RELATIVE_SCORE = 0.8

// Only local journal fields participate. Host metadata, worker reports and proof
// references remain available to exact search without training the index.
export function documentsFor(candidates: Candidate[], now: number): ItemDocument[] {
  return candidates.slice(-MAX_ITEMS).map(({ item }) => {
    const decisions = item.decisions
      .slice(-MAX_DECISIONS)
      .reverse()
      .filter((d) => effective(d, now))
      .map((d) => d.text)
    let text = item.title
    for (const part of [...decisions, ...Object.values(item.manual)]) {
      if (text.length >= MAX_CHARS) break
      text += '\n' + part.slice(0, MAX_CHARS - text.length - 1)
    }
    return { id: item.id, text, revision: item.revision }
  })
}

interface Row {
  original: string
  text: string
  positions: Map<string, number>
  words: number
}

function index(text: string, original = text): Row {
  const positions = new Map<string, number>()
  let words = 0
  let end = 0
  forEachToken(text.toLowerCase(), (term, start) => {
    if (positions.size >= MAX_TERMS || positions.has(term)) return
    if (term.length < 2 || term.length > 40 || !/\p{L}/u.test(term)) return
    positions.set(term, start)
    if (start >= end) {
      end = start + term.length
      words++
    }
  })
  return { original, text, positions, words }
}

function unchanged(documents: readonly ItemDocument[], rows: Map<string, Row>): boolean {
  if (documents.length !== rows.size) return false
  let i = 0
  for (const [id, row] of rows) {
    const document = documents[i++]!
    // A decision may expire without changing the item's revision.
    if (document.id !== id || document.text !== row.original) return false
  }
  return true
}

function noteKey(line: string): string {
  return line.trim().toLowerCase().replace(/\s+/g, ' ')
}

function repeatedNotes(documents: readonly ItemDocument[]): Set<string> {
  const seen = new Set<string>()
  const repeated = new Set<string>()
  for (const { text } of documents) {
    if (!text.includes('\n')) continue
    for (const line of new Set(text.split(/\n+/).slice(1).map(noteKey))) {
      if (seen.has(line)) repeated.add(line)
      else seen.add(line)
    }
  }
  return repeated
}

type Postings = Map<string, Map<string, number>>

interface Overlap {
  hits: number
  end: number
  starts: Set<number>
  weight: number
}

function overlaps(
  source: Row,
  postings: Postings,
  limit: number,
  query?: Row,
): Map<string, Overlap> {
  const matches = new Map<string, Overlap>()
  for (const [term, offset] of source.positions) {
    const positions = postings.get(term)
    if (!positions || positions.size > limit) continue
    if (query && (query.positions.has(term) || positions.size < 2)) continue
    for (const [id, start] of positions) {
      let match = matches.get(id)
      if (!match) {
        match = { hits: 0, end: 0, starts: new Set(), weight: 0 }
        matches.set(id, match)
      }
      match.hits++
      // Adjacent Han bigrams share a character. Require disjoint evidence on both sides.
      if (offset < match.end || match.starts.has(start - 1) || match.starts.has(start + 1)) continue
      match.end = offset + term.length
      match.starts.add(start)
      match.weight += Math.sqrt(2 / positions.size)
    }
  }
  return matches
}

function related(rows: Map<string, Row>, postings: Postings, query: Row): Map<string, number> {
  // Allow a pair even when the journal has fewer than four items.
  const limit = Math.max(2, Math.sqrt(rows.size))
  const direct = overlaps(query, postings, limit)
  const examples = [...direct].filter(
    ([, match]) => match.hits > query.positions.size / 2 && match.starts.size > query.words / 2,
  )
  const scores = new Map<string, number>()
  if (examples.length > MAX_EXAMPLES) return scores

  // A single example must explain at least half of the shorter context.
  for (const [exampleId, evidence] of examples) {
    const example = rows.get(exampleId)!
    const size = Math.max(2, example.words - evidence.starts.size)
    for (const [id, match] of overlaps(example, postings, limit, query)) {
      if (direct.has(id)) continue
      const words = rows.get(id)!.words
      const shared = match.starts.size
      if (shared < 2 || shared * 2 < Math.min(size, words)) continue
      const score = match.weight / Math.sqrt(size * words)
      if (score >= MIN_SIMILARITY) scores.set(id, Math.max(score, scores.get(id) ?? 0))
    }
  }
  const best = Math.max(0, ...scores.values())
  return new Map(
    [...scores]
      .filter(([, score]) => score >= best * MIN_RELATIVE_SCORE)
      .sort((a, b) => b[1] - a[1] || a[0].localeCompare(b[0]))
      .slice(0, MAX_SUGGESTIONS),
  )
}

export function createItemSearch(): ItemSearch {
  let previous = new Map<string, Row>()
  const postings: Postings = new Map()
  return async (query, documents) => {
    if (unchanged(documents, previous)) return related(previous, postings, index(query))
    const rows = new Map<string, Row>()
    const repeated = repeatedNotes(documents)
    let updates = 0
    for (const { id, text } of documents) {
      const content =
        repeated.size && text.includes('\n')
          ? text
              .split(/\n+/)
              .filter((line, i) => i === 0 || !repeated.has(noteKey(line)))
              .join('\n')
          : text
      const row = previous.get(id)
      if (row?.original === text && row.text === content) rows.set(id, row)
      else {
        rows.set(id, index(content, text))
        if (++updates % 32 === 0) await setImmediate()
      }
    }
    // Other queries may run while tokenizing. Reconcile against the last
    // complete snapshot without yielding between the update and scoring.
    for (const [id, row] of previous) {
      if (rows.get(id) === row) continue
      for (const term of row.positions.keys()) {
        const ids = postings.get(term)!
        ids.delete(id)
        if (!ids.size) postings.delete(term)
      }
    }
    for (const [id, row] of rows) {
      if (previous.get(id) === row) continue
      for (const [term, offset] of row.positions) {
        const ids = postings.get(term) ?? new Map<string, number>()
        ids.set(id, offset)
        postings.set(term, ids)
      }
    }
    previous = rows
    return related(rows, postings, index(query))
  }
}
