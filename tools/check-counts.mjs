// Refuses English texts that are wrong for a count of one, such as "1 servers", and localized
// format strings that mix positional (%1$@, %#@n@, substitution %arg) and unpositioned (%@)
// specifiers (which breaks stringsdict plural lookup at runtime).
// Usage: node tools/check-counts.mjs
//
// A text with a count before a plural needs its form for one: a plural variation of the English in
// its string catalog, or `^[…](inflect: true)` in the text itself when no verb goes with the count.
import { execFileSync } from 'node:child_process'
import { readFileSync } from 'node:fs'
import { dirname, resolve } from 'node:path'
import { fileURLToPath } from 'node:url'

const root = resolve(dirname(fileURLToPath(import.meta.url)), '..')

// A number after "#" names something, and one before "%%" is a share.
const COUNT = /(?<!#)%(?:\d+\$)?(?:lld|ld|d)(?!%%)/g
const CLAUSE_END = /[.,:;·()|]|%(?:\d+\$)?(?:lld|ld|d|@)/
// Up to three words, then a plural, or a verb or pronoun that goes with several.
const SEVERAL =
  /^(?: more)? (?:[A-Za-z’'-]+ ){0,3}?(?!(?:is|this|its|was|has|needs|status|less|across|always|https?)\b)(?:[A-Za-z-]{2,}[^s\W]s|are|were|have|need|people|children|do)\b/
// `inflect` bends the words in its brackets and leaves the verb after them.
const VERB =
  /\(inflect: true\)(?: \(%@\))?(?: [A-Za-z]+){0,2} (?:is|are|was|were|has|have|needs?|stays?|waits?|finish(?:es)?|conflicts?|goes?|keeps?)\b/
// Format tokens in xcstrings values: escaped literal %%, substitution %arg / %#@name@, and printf specifiers.
const FORMAT_TOKEN =
  /%%|%arg|%#@[^@]+@|%(?:\d+\$)?[-+# 0']*(?:\d+|\*)?(?:\.(?:\d+|\*))?(?:hh|h|ll|l|q|L|z|t|j)?[@dDiuUxXoOfeEgGcCsSpaAF]/g
// Read the same for one.
const SAME = new Set([
  'Import %lld from your agents',
  'It takes one of the %lld slots for runs that work at once.',
  'Restarts after ^[%lld session](inflect: true) and ^[%lld terminal](inflect: true) finish.',
])

/** Whether [value] mixes positional and unpositioned format specifiers. */
function hasMixedPlaceholders(value, inSubstitution) {
  if (typeof value !== 'string') return false
  const tokens = [...value.matchAll(FORMAT_TOKEN)].map((m) => m[0]).filter((t) => t !== '%%')
  if (tokens.length <= 1) return false
  let hasPositional = false
  let hasUnpositioned = false
  for (const token of tokens) {
    if (token === '%arg') {
      if (inSubstitution) hasPositional = true
      else hasUnpositioned = true
    } else if (token.startsWith('%#@') || /^%\d+\$/.test(token)) {
      hasPositional = true
    } else {
      hasUnpositioned = true
    }
  }
  return hasPositional && hasUnpositioned
}

function collectLocalizationValues(node, inSubstitution, place, out) {
  if (!node || typeof node !== 'object') return
  if (typeof node.stringUnit?.value === 'string') {
    out.push({ place, value: node.stringUnit.value, inSubstitution })
  }
  if (node.variations && typeof node.variations === 'object') {
    for (const [axis, branches] of Object.entries(node.variations)) {
      if (!branches || typeof branches !== 'object') continue
      for (const [branch, child] of Object.entries(branches)) {
        collectLocalizationValues(child, inSubstitution, `${place}.${axis}.${branch}`, out)
      }
    }
  }
  if (node.substitutions && typeof node.substitutions === 'object') {
    for (const [name, sub] of Object.entries(node.substitutions)) {
      collectLocalizationValues(sub, true, `${place}.substitutions.${name}`, out)
    }
  }
}

/** Entries in [catalog] that mix positional and unpositioned format specifiers. */
export function mixedPlaceholders(catalog) {
  const problems = []
  for (const [key, entry] of Object.entries(catalog.strings ?? {})) {
    if (hasMixedPlaceholders(key, false)) {
      problems.push({ key, locale: 'key', value: key })
    }
    for (const [locale, loc] of Object.entries(entry.localizations ?? {})) {
      const values = []
      collectLocalizationValues(loc, false, locale, values)
      for (const item of values) {
        if (hasMixedPlaceholders(item.value, item.inSubstitution)) {
          problems.push({ key, locale: item.place, value: item.value })
        }
      }
    }
  }
  return problems
}

/** The keys of [catalog] that say several for a count of one. */
export function missing(catalog) {
  return Object.entries(catalog.strings)
    .filter(([key, entry]) => {
      const english = JSON.stringify(entry.localizations?.en ?? {})
      if (SAME.has(key) || /"(?:plural|substitutions)":/.test(english)) return false
      if (key.includes('inflect: true')) return VERB.test(key)
      return [...key.matchAll(COUNT)].some((match) =>
        SEVERAL.test(key.slice(match.index + match[0].length).split(CLAUSE_END)[0]),
      )
    })
    .map(([key]) => key)
}

if (process.argv[1] === fileURLToPath(import.meta.url)) {
  const catalogs = execFileSync('git', ['ls-files', '*.xcstrings'], { cwd: root, encoding: 'utf8' }).trim().split('\n')
  const problems = catalogs.flatMap((path) => {
    const catalog = JSON.parse(readFileSync(resolve(root, path), 'utf8'))
    return [
      ...missing(catalog).map((key) => `${path}: "${key}" has no form for one`),
      ...mixedPlaceholders(catalog).map(
        ({ key, locale, value }) =>
          `${path}: "${key}" (${locale}) mixes positional and unpositioned format specifiers: "${value}"`,
      ),
    ]
  })
  for (const problem of problems) console.error(problem)
  if (problems.length > 0) process.exit(1)
  console.log('Every count has its form for one and no format string mixes positional specifiers.')
}
