import { isNumeric, stateOf, type CardState, type ReplyCard } from '@shared/reply-cards'
import { isStateColumn, type ColumnKind } from './series'

// What the cards read out of the tables agents write, whose columns seldom are quite as asked for.

const MANY_HINT =
  '可?多选|複数|multiple|pick (?:many|any)(?: that apply)?|select all(?: that apply)?'
const MANY_SUFFIX = new RegExp(
  `(?:\\s*[（(]\\s*(?:${MANY_HINT})\\s*[)）]|(?<=[?？])\\s+(?:${MANY_HINT})[.!。]?)\\s*$`,
  'i',
)
const MANY_DETAIL = new RegExp(`^\\s*(?:${MANY_HINT})[.!。]?\\s*$`, 'i')
const RECOMMENDED = /\s*[（(](?:推荐|建议|おすすめ|recommended)[)）]/i

export const isManyChoice = (card: ReplyCard): boolean =>
  /^(?:many|multi|multiple|多选|yes|true)$/i.test(card.set.pick ?? '')

/** The options of a question, split at the strongest separator the cell uses. */
export function optionsOf(cell: string): string[] {
  const by = /,/.test(cell)
    ? /\s*,\s*/
    : /[;；]/.test(cell)
      ? /\s*[;；]\s*/
      : /\s\/\s/.test(cell)
        ? /\s+\/\s+/
        : /、/.test(cell)
          ? /\s*、\s*/
          : /\s*，\s*/
  return cell
    .split(by)
    .map((option) => option.trim())
    .filter((option) => option !== '')
}

interface Question {
  text: string
  many: boolean
  options: string[]
  suggested: string[]
  detail: string
}

export function readQuestions(card: ReplyCard): Question[] {
  return card.rows.map(([asked = '', offered = '', suggested = '', detail = '']) => {
    const text = asked.replace(MANY_SUFFIX, '')
    const note = detail.replace(MANY_SUFFIX, '').replace(MANY_DETAIL, '')
    const many = text !== asked || note !== detail
    const options = optionsOf(offered)
    const plain = options.map((option) => option.replace(RECOMMENDED, ''))
    const said = [
      suggested.trim(),
      ...optionsOf(suggested),
      ...suggested.split(/\s*[+＋]\s*/),
      ...options
        .filter((option) => RECOMMENDED.test(option))
        .map((o) => o.replace(RECOMMENDED, '')),
    ]
    return {
      text,
      many,
      options: plain,
      suggested: plain.filter((option) => said.includes(option)).slice(0, many ? undefined : 1),
      detail: note,
    }
  })
}

type FileChange = 'added' | 'deleted' | 'modified'

export interface ChangedFile {
  path: string
  change: FileChange
  added: number
  removed: number
  note: string
}

const COUNTS = /[+−–-]\s*\d/
const CHANGE_COLUMN = /^(?:change|status|action|kind|type|状态|变更(?:类型)?|操作|类型)$/i
const NOTE_COLUMN = /^(?:notes?|description|details?|备注|注释|说明|描述|详情)$/i
const count = (text: string, sign: RegExp): number =>
  Number((sign.exec(text)?.[1] ?? '0').replaceAll(',', ''))

function fileChange(text: string): FileChange | null {
  if (/^(?:新增|新建|added|new)$/i.test(text)) return 'added'
  if (/^(?:删除|删掉|移除|deleted|removed)$/i.test(text)) return 'deleted'
  if (/^(?:修改|改动|重命名|modified|changed|updated|renamed)$/i.test(text)) return 'modified'
  return null
}

export function readFiles(card: ReplyCard): ChangedFile[] {
  const headers = card.head ?? []
  const status = headers.findIndex((name, i) => i > 0 && CHANGE_COLUMN.test(name))
  const counted = headers.findIndex(
    (name, i) =>
      i > 0 && !NOTE_COLUMN.test(name) && card.rows.some((row) => COUNTS.test(row[i] ?? '')),
  )
  const column = counted >= 0 ? counted : NOTE_COLUMN.test(headers[1] ?? '') ? -1 : 1
  return card.rows.map((row) => {
    const counts = row[column] ?? ''
    const added = count(counts, /\+\s*([\d,]+)/)
    const removed = count(counts, /[−–-]\s*([\d,]+)/)
    const beside = counts.replace(/[+−–-]\s*[\d,]+|[,/，]/g, '').trim()
    const change = fileChange(row[status] ?? '') ?? fileChange(beside) ?? 'modified'
    const notes = row.filter(
      (cell, i) => i > 0 && i !== column && cell !== '' && (i !== status || !fileChange(cell)),
    )
    return {
      path: (row[0] ?? '').replace(/^\[([^\]]+)\]\([^)]*\)$/, '$1').replaceAll('`', ''),
      change: change === 'deleted' && added > 0 ? 'modified' : change,
      added,
      removed,
      note: notes.join(' · ') || (fileChange(beside) ? '' : beside),
    }
  })
}

/** Whether a chart can be drawn from the table: some cell after the first column is a number. */
export function hasNumbers(card: ReplyCard): boolean {
  return card.rows.some((row) => row.slice(1).some((cell) => /\d/.test(cell)))
}

/** What each column holds, which decides how it is set and sorted. */
export function columnKinds(card: ReplyCard, bars: readonly string[] = []): ColumnKind[] {
  return (card.head ?? []).map((name, i) => {
    const cells = card.rows.map((row) => row[i] ?? '')
    const filled = cells.filter((cell) => cell !== '')
    if (i > 0 && (card.set.status === name || isStateColumn(cells))) return 'state'
    if (i > 0 && filled.length >= 2 && filled.every(isNumeric)) {
      return bars.includes(name) ? 'bar' : 'number'
    }
    return 'text'
  })
}

/** How far each step of a `steps` card is. */
export const stepStates = (card: ReplyCard): CardState[] =>
  card.rows.map((row) => stateOf(row[1]) ?? 'wait')

/** The text of a draft as the agent wrote it. */
export const draftBody = (card: ReplyCard): string => (card.raw ?? '').replace(/^\n+|\s+$/g, '')

/** A cell that says a thing is done already. */
export const DONE = /^(?:完成|已完成|做完|x|✅|✓|done|yes)$/i
const PROGRAM =
  /^(?:pnpm|npm|npx|yarn|bun|bunx|git|gh|docker|kubectl|curl|cd|sudo|brew|apt|python3?|pip3?|uv|go|cargo|make|ssh|psql|open|wrangler|node|\.\/)(?:\s|$)/

/** How to do it: a command, a value to copy, or words. */
export type How =
  | { kind: 'command'; command: string; note: string }
  | { kind: 'value'; value: string }
  | { kind: 'text'; text: string }

export function readHow(cell: string): How {
  const bare = /^\$\s*(.+)$/.exec(cell)
  if (bare) return { kind: 'command', command: bare[1]!.replace(/`$/, ''), note: '' }
  const quoted = /^`(\$?)\s*([^`]+)`(?:\s*(?:[（(，,：:—–-]\s*)?(.+?)[)）]?)?$/.exec(cell)
  if (!quoted) return { kind: 'text', text: cell }
  const [, dollar, code, note = ''] = quoted
  if (dollar || PROGRAM.test(code!)) return { kind: 'command', command: code!.trim(), note }
  return note === '' ? { kind: 'value', value: code! } : { kind: 'text', text: cell }
}
