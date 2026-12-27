// Refuses English texts that are wrong for a count of one, such as "1 files".
// Usage: node tools/l10n/check-counts.mjs
//
// A template with a count goes through KettuStrings.tf and has its form for one in CountForms.kt;
// texts that keep both languages where they are used take CountForms.english. A line that puts
// something else than a count before a plural says so with a comment: `not a count: <what it is>`.
import { readFileSync, readdirSync } from 'node:fs'
import { dirname, join, relative, resolve } from 'node:path'
import { fileURLToPath } from 'node:url'

const root = resolve(dirname(fileURLToPath(import.meta.url)), '../..')
const app = join(root, 'app/src/main/kotlin/sh/kettu/android')
const formsFile = join(app, 'app/CountForms.kt')
const generated = join(app, 'app/KettuStrings.kt')

// Stands for an expression put into a string literal.
const PUT_IN = '\u0000'
const TEMPLATE_COUNT = /(?<!#)%(?:\d+\\?\$)?(?:lld|ld|d)/g
const HAND_PUT = new RegExp(`(?<!#)${PUT_IN}`, 'g')
const CLAUSE_END = new RegExp(`[.,:;·()|{]|%(?:\\d+\\\\?\\$)?(?:lld|ld|d|@)|${PUT_IN}`)
// Up to three words, then a plural, or a verb or pronoun that goes with several.
const SEVERAL =
  /^\+?(?: more)? (?:[A-Za-z’'-]+ ){0,3}?(?!(?:is|this|its|was|has|needs|status|less|across|always|https?)\b)(?:[A-Za-z-]{2,}[^s\W]s|are|were|have|need|people|children|do)\b/

/** The string literals of the Kotlin [source], also those inside `${…}`, with the line each starts on. */
export function literals(source) {
  const found = []
  let at = 0
  let line = 1
  const step = (count = 1) => {
    for (; count > 0; count--) if (source[at++] === '\n') line++
  }
  function string() {
    const start = line
    const quote = source.startsWith('"""', at) ? '"""' : '"'
    let text = ''
    step(quote.length)
    while (at < source.length && !source.startsWith(quote, at)) {
      const name = /^\$[A-Za-z_]\w*/.exec(source.slice(at, at + 80))
      if (quote === '"' && source[at] === '\\') {
        text += source.slice(at, at + 2)
        step(2)
      } else if (source.startsWith('${', at)) {
        step(2)
        code(true)
        text += PUT_IN
      } else if (name) {
        step(name[0].length)
        text += PUT_IN
      } else {
        text += source[at]
        step()
      }
    }
    step(quote.length)
    found.push({ line: start, text })
  }
  function code(nested) {
    let depth = 0
    while (at < source.length) {
      const char = source[at]
      if (source.startsWith('//', at)) {
        while (at < source.length && source[at] !== '\n') step()
      } else if (source.startsWith('/*', at)) {
        while (at < source.length && !source.startsWith('*/', at)) step()
        step(2)
      } else if (char === '"') {
        string()
      } else if (char === "'") {
        step(source[at + 1] === '\\' ? 3 : 2)
        while (at < source.length && source[at] !== "'") step()
        step()
      } else {
        if (char === '{') depth++
        if (char === '}' && depth-- === 0 && nested) return step()
        step()
      }
    }
  }
  code(false)
  return found
}

/** The parts of [text] where [count] is followed by words for several. */
function several(text, count) {
  return [...text.matchAll(count)].flatMap((match) => {
    const clause = text.slice(match.index + match[0].length).split(CLAUSE_END)[0]
    return SEVERAL.test(clause) ? [match[0] + clause] : []
  })
}

/** The keys that have a form for one in the source of CountForms.kt. */
export function formKeys(source) {
  return new Set([...source.matchAll(/^ {4}"((?:[^"\\]|\\.)*)" to "/gm)].map((match) => match[1]))
}

/** What the Kotlin [source] gets wrong for a count of one, by the keys that have a form in [forms]. */
export function findCounts(source, forms) {
  const lines = source.split('\n')
  return literals(source).flatMap(({ line, text }) => {
    if (forms.has(text) || lines[line - 1].includes('// not a count: ')) return []
    return [
      ...several(text, TEMPLATE_COUNT).map((part) => ({
        line,
        why: `"${part}" has no form for one: add it to CountForms.kt`,
      })),
      ...several(text, HAND_PUT).map((part) => ({
        line,
        why: `"${part.replace(PUT_IN, '…')}" is put together by hand: use KettuStrings.tf or CountForms.english`,
      })),
    ]
  })
}

function kotlinFiles(dir) {
  return readdirSync(dir, { withFileTypes: true }).flatMap((entry) => {
    const path = join(dir, entry.name)
    if (entry.isDirectory()) return kotlinFiles(path)
    return entry.name.endsWith('.kt') && path !== generated && path !== formsFile ? [path] : []
  })
}

if (process.argv[1] === fileURLToPath(import.meta.url)) {
  const forms = formKeys(readFileSync(formsFile, 'utf8'))
  const problems = kotlinFiles(app).flatMap((path) =>
    findCounts(readFileSync(path, 'utf8'), forms).map(({ line, why }) => `${relative(root, path)}:${line}: ${why}`),
  )
  for (const problem of problems) console.error(problem)
  if (problems.length > 0) process.exit(1)
  console.log(`Every count has its form for one (${forms.size} forms).`)
}
