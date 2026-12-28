import { isReplyCardKind, type ReplyCard } from './types'

// Reads a card's block. Models say one thing in several ways, so what they usually write is taken
// as well as what they were told: a task list for steps, a table without its outer pipes, a rule
// or a header left out, "(recommended)" on an option.

/** Names a block may give that belong to one of the built-in cards. */
const ALIASES: Readonly<Record<string, readonly [type: string, kind?: string]>> = {
  stat: ['stats'],
  metric: ['stats'],
  metrics: ['stats'],
  bar: ['chart', 'bar'],
  column: ['chart', 'column'],
  line: ['chart', 'line'],
  area: ['chart', 'area'],
  stacked: ['chart', 'stacked'],
  share: ['chart', 'share'],
  pie: ['chart', 'share'],
  donut: ['chart', 'share'],
  scatter: ['chart', 'scatter'],
  link: ['links'],
  file: ['files'],
  fact: ['facts'],
  point: ['points'],
  step: ['steps'],
  check: ['checks'],
  question: ['ask'],
  questions: ['ask'],
  schedule: ['timeline'],
  agenda: ['timeline'],
}

const SETTING = /^([a-z]+):\s*(.*)$/i
/** The settings of the cards that carry text as it is, which ends them at the first other line. */
const RAW_KEYS = 'title file lang language note to cc subject kind submit tone height src'.split(
  ' ',
)
const RAW_SETTING = new RegExp(`^(${RAW_KEYS.join('|')}):\\s*(.*)$`, 'i')
const RULE_ROW = /^\s*\|?\s*:?-+:?\s*(?:\|\s*:?-+:?\s*)*\|?\s*$/

const unquoted = (value: string): string => /^"([^"]*)"$/.exec(value.trim())?.[1] ?? value.trim()

/** The cells of a row, split at the pipes that are not escaped. */
function cellsOf(line: string): string[] {
  const text = line
    .trim()
    .replace(/^[-*]\s+(?=[^|]*\s\|)/, '')
    .replace(/^\|/, '')
  const cells: string[] = []
  let start = 0
  let cell = ''
  for (let at = text.indexOf('|'); at >= 0; at = text.indexOf('|', start)) {
    let from = at
    while (from > start && text[from - 1] === '\\') from--
    const slashes = at - from
    cell += text.slice(start, from) + '\\'.repeat(Math.floor(slashes / 2))
    start = at + 1
    if (slashes % 2 === 1) cell += '|'
    else {
      cells.push(cell.trim())
      cell = ''
    }
  }
  if (start < text.length || cell || !cells.length) cells.push((cell + text.slice(start)).trim())
  return cells
}

const NOTES_HEAD = /^(?:marks?|lines?(?:\s+numbers?)?|标记|标号|行号?|印)$/i
const NOTES_ROW = /^ {0,3}\|/
const NOTES_NUMBER = /^[(（]?\d+[)）]?$/

/** A union or pipeline beginning with a pipe is code unless a notes table actually starts. */
export function codeNotesAt(lines: readonly string[], start = 0): number {
  let end = lines.length - 1
  while (end >= start && !lines[end]!.trim()) end--
  let from = end
  for (; from >= start; from--) {
    const line = lines[from]!
    if (!(NOTES_ROW.test(line) || (line.includes('|') && RULE_ROW.test(line)))) break
  }
  for (let i = from + 1; i < end; i++) {
    const head = cellsOf(lines[i]!)
    if (head.length < 2 || !NOTES_HEAD.test(head[0]!)) continue
    const next = lines[i + 1]!
    const cells = cellsOf(next)
    if (cells.length === head.length && (RULE_ROW.test(next) || NOTES_NUMBER.test(cells[0]!))) {
      return i
    }
  }
  return -1
}

/** Outside the fence, only a Markdown table can complete a settings-only block. */
export function canJoinCardTable(source: string, header: string, rule: string): boolean {
  if (!RULE_ROW.test(rule) || cellsOf(header).length !== cellsOf(rule).length) return false
  const settings = source.split('\n').filter((line) => line.trim() !== '')
  return (
    settings.length > 0 && settings.every((line) => SETTING.test(line) && !/^images:/i.test(line))
  )
}

interface Draft {
  type: string
  set: Record<string, string>
  outs: string[]
  list?: boolean
  head: string[] | null
  rows: string[][]
  raw: string | null
  text: string[] | null
  done: boolean
}

/** The card a fence names after `ui`, as in "ui chart" or "ui author/gantt"; `table` for none. */
export function replyCardName(meta: string | undefined): string {
  return /^\s*@?([\w-]+(?:\/[\w.-]+)?)/.exec(meta ?? '')?.[1]?.toLowerCase() ?? 'table'
}

/**
 * Reads the block of the card `name`. `installed` finds the card from the Marketplace that a name
 * without its author means.
 */
export function parseReplyCard(
  name: string,
  source: string,
  done: boolean,
  installed?: (name: string) => string | null,
): ReplyCard {
  const alias = isReplyCardKind(name) || name.includes('/') ? undefined : ALIASES[name]
  const type = alias?.[0] ?? (isReplyCardKind(name) ? name : (installed?.(name) ?? name))
  const card: Draft = {
    type,
    set: alias?.[1] ? { kind: alias[1] } : {},
    outs: [],
    head: null,
    rows: [],
    raw: null,
    text: null,
    done,
  }
  let lines = source.replace(/\r\n?/g, '\n').replace(/\n$/, '').split('\n')
  if (type === 'code' || type === 'draft' || type === 'app') lines = readRaw(card, lines)
  readLines(card, lines)
  if (done && card.rows.length === 0 && !card.raw?.trim() && card.set.images === undefined) {
    // With no table, "Name: Value" can be the reply itself.
    card.text = lines.filter((line) => line.trim() !== '' && !/^title:/i.test(line))
  }
  settle(card)
  return card
}

/** Takes the settings and the text of a card that carries text; gives back the notes after code. */
function readRaw(card: Draft, all: string[]): string[] {
  let lines = all
  let at = 0
  for (; at < lines.length; at++) {
    const match = RAW_SETTING.exec(lines[at]!)
    if (!match) break
    const [, key, value] = match
    if (card.done || at < lines.length - 1 || key!.toLowerCase() === 'title') {
      card.set[key!.toLowerCase()] = unquoted(value!)
    }
  }
  const code = card.type === 'code'
  const first = lines[at] ?? ''
  if ((at > 0 || !code) && at < lines.length && /^(?:-{3,})?\s*$/.test(first)) at++
  // The line being written may still turn out to be a setting.
  else if (
    !card.done &&
    at >= lines.length - 1 &&
    (!code || RAW_KEYS.some((key) => key.startsWith(first.toLowerCase())))
  ) {
    at = lines.length
  }
  if (!card.done && /^`+$/.test(lines.at(-1) ?? '')) lines = lines.slice(0, -1)
  const notes = code ? codeNotesAt(lines, at) : -1
  const raw = lines.slice(at, notes < 0 ? undefined : notes).join('\n')
  card.raw = code ? raw : raw.replace(/^(?:-{3,}|\s*```\w*)\s*\n/, '').replace(/\n\s*```\s*$/, '')
  return notes < 0 ? [] : lines.slice(notes)
}

function readLines(card: Draft, lines: readonly string[]): void {
  // Whether the header is one the model wrote, rather than one put in for a list.
  let written = false
  lines.forEach((line, i) => {
    const partial = !card.done && i === lines.length - 1
    const match = SETTING.exec(line)
    if (/^\s*\|/.test(line) || (/\s\|\s/.test(line) && (!match || /^https?:\/\//i.test(line)))) {
      if (partial) return
      if (RULE_ROW.test(line)) return
      const cells = cellsOf(line)
      if (card.head) card.rows.push(cells)
      else {
        card.head = cells
        written = true
      }
      return
    }
    const item = /^\s*(?:[-*]|\d+\.)\s+(?:\[([ xX~-])\]\s*)?(.+)$/.exec(line)
    if (item && !written) {
      if (partial) return
      const [, box, text] = item
      card.list = true
      card.head ??= ['', '']
      card.rows.push([
        text!,
        box !== undefined && /x/i.test(box)
          ? 'done'
          : box === ' '
            ? 'waiting'
            : /中$|^正在|ing\b/.test(text!)
              ? 'running'
              : box !== undefined
                ? 'waiting'
                : '',
      ])
      return
    }
    if (!match) return
    const key = match[1]!.toLowerCase()
    if (key === 'out') {
      if (!partial) card.outs.push(match[2]!)
    } else if (!partial || key === 'title') card.set[key] = unquoted(match[2]!)
  })
}

const RECOMMENDED = /\s*[（(]\s*(?:推荐|建议|首选|おすすめ|추천|recommended)\s*[)）]\s*$/i
const SAYS_RECOMMENDED = /^(?:我(?:的)?|最)?(?:推荐|建议)[：:，,]\s*/

/** Brings the usual ways to say one thing to one. */
function settle(card: Draft): void {
  const { rows, set } = card
  if (card.head && !card.list && card.head.every((label) => !label)) {
    const width = rows.reduce((n, row) => Math.max(n, row.length), card.head.length)
    while (card.head.length < width) card.head.push('')
  }
  const numbered = (row: string[], i: number) =>
    new RegExp(`^${i + 1}[.、)]\\s*\\S`).test(row[0] ?? '')
  if (card.type !== 'gallery' && rows.length > 1 && rows.every(numbered)) {
    for (const row of rows) row[0] = row[0]!.replace(/^\d+[.、)]\s*/, '')
  }
  const marked = (names: readonly string[]): number =>
    names.findIndex((name) => RECOMMENDED.test(name))
  if (card.type === 'choice') {
    set.title ??= set.question ?? ''
    if (set.title === '') delete set.title
    if (card.list) {
      for (const row of rows) {
        if (row.slice(1).some((cell) => cell !== '')) continue
        const said = /^(.{1,24}?)[：:]\s*(.+)$/.exec(row[0] ?? '')
        if (said) row.splice(0, 2, said[1]!, said[2]!)
      }
    }
    const own = rows.filter((row) => SAYS_RECOMMENDED.test(row[1] ?? ''))
    if (own.length === 1) {
      set.best ??= own[0]![0]!
      own[0]![1] = own[0]![1]!.replace(SAYS_RECOMMENDED, '')
    }
    const at = marked(rows.map((row) => row[0] ?? ''))
    if (at >= 0) {
      rows[at]![0] = rows[at]![0]!.replace(RECOMMENDED, '')
      set.best ??= rows[at]![0]!
    }
  }
  if (card.type === 'compare' && card.head) {
    const at = marked(card.head)
    if (at >= 0) {
      card.head[at] = card.head[at]!.replace(RECOMMENDED, '')
      set.best ??= card.head[at]!
    }
  }
  // One point of a line with a note in brackets is the point to mark.
  if (card.type === 'chart' && /^(?:line|area)$/.test(set.kind ?? '') && set.mark === undefined) {
    const noted = rows.flatMap((row) => {
      const match = /^(.+?)\s*[（(](.+?)[)）]$/.exec(row[0] ?? '')
      return match ? [{ row, at: match[1]!, note: match[2]! }] : []
    })
    if (noted.length === 1) {
      const { row, at, note } = noted[0]!
      row[0] = at
      set.mark = `${at}\t${note}`
    }
  }
}

/** The point a chart's `mark` names and what happened there. */
export function markOf(set: ReplyCard['set'], names: readonly string[]): [string, string] | null {
  const { mark } = set
  if (mark === undefined) return null
  if (mark.includes('\t')) {
    const [at, note] = mark.split('\t') as [string, string]
    return [at, note]
  }
  // The longest name first, since a name may hold spaces, as "Dec 18" does.
  const at = [...names].sort((a, b) => b.length - a.length).find((name) => mark.startsWith(name))
  return at ? [at, mark.slice(at.length).replace(/^[\s:：,，]+/, '')] : null
}

/** A setting that lists names, split at commas. */
export function listOf(value: string | undefined): string[] {
  return (value ?? '')
    .split(/\s*[,，、]\s*/)
    .map((name) => name.trim())
    .filter((name) => name !== '')
}

/** The names a setting lists that are among `known`, which may hold commas of their own. */
export function namesOf(value: string | undefined, known: readonly string[]): string[] {
  const whole = (value ?? '').trim()
  if (known.includes(whole)) return [whole]
  const listed = listOf(value)
  return known.filter((name) => listed.includes(name))
}
