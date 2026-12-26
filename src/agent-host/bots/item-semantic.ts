import { setImmediate } from 'node:timers/promises'
import { effective, tokens, type Candidate } from './items-recall'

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
  text: string
  terms: Set<string>
}

function words(text: string): Set<string> {
  const terms = new Set<string>()
  for (const term of tokens(text.toLowerCase())) {
    if (term.length >= 2 && term.length <= 40 && /\p{L}/u.test(term)) terms.add(term)
    if (terms.size >= MAX_TERMS) break
  }
  return terms
}

// A query's context is the weighted centroid of the items containing its words.
// Compare other items with that context, omitting the query words themselves.
function related(
  rows: Map<string, Row>,
  frequency: Map<string, number>,
  query: Set<string>,
): Map<string, number> {
  // Repeated templates can outweigh a short title. Keep words with at least
  // half a unique term's information, allowing a pair even in a small journal.
  const limit = Math.max(2, Math.sqrt(rows.size))
  const weight = (term: string) => {
    const count = frequency.get(term)!
    return count > limit ? 0 : Math.log(rows.size / count)
  }
  const context = new Map<string, number>()
  const seeds = new Set<string>()
  for (const [id, { terms }] of rows) {
    let relevance = 0
    for (const term of query) if (terms.has(term)) relevance += weight(term)
    if (!relevance) continue
    seeds.add(id)
    for (const term of terms) {
      if (!query.has(term) && frequency.get(term)! > 1)
        context.set(term, (context.get(term) ?? 0) + relevance * weight(term))
    }
  }
  let norm = 0
  for (const value of context.values()) norm += value * value
  const scores = new Map<string, number>()
  if (!norm) return scores
  for (const [id, { terms }] of rows) {
    if (seeds.has(id)) continue
    let shared = 0
    let dot = 0
    for (const term of terms) {
      const value = context.get(term)
      if (value) {
        shared++
        dot += weight(term) * value
      }
    }
    // One incidental word is too weak to connect two otherwise unrelated items.
    if (shared < 2) continue
    let length = 0
    for (const term of terms) length += weight(term) ** 2
    scores.set(id, dot / Math.sqrt(norm * length))
  }
  return scores
}

export function createItemSearch(): ItemSearch {
  let previous = new Map<string, Row>()
  const frequency = new Map<string, number>()
  function update(row: Row, delta: number) {
    for (const term of row.terms) {
      const count = (frequency.get(term) ?? 0) + delta
      if (count) frequency.set(term, count)
      else frequency.delete(term)
    }
  }
  return async (query, documents) => {
    const rows = new Map<string, Row>()
    let updates = 0
    for (const { id, text } of documents) {
      const row = previous.get(id)
      // A decision may expire without changing the item's revision.
      if (row?.text === text) rows.set(id, row)
      else {
        rows.set(id, { text, terms: words(text) })
        if (++updates % 32 === 0) await setImmediate()
      }
    }
    // Other queries may run while tokenizing. Reconcile against the last
    // complete snapshot without yielding between the update and scoring.
    for (const [id, row] of previous) if (rows.get(id) !== row) update(row, -1)
    for (const [id, row] of rows) if (previous.get(id) !== row) update(row, 1)
    previous = rows
    return related(rows, frequency, words(query))
  }
}
