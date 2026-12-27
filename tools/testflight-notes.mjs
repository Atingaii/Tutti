// A build's What to Test: the Markdown of the notes as the plain text TestFlight shows, and the check
// that text has to pass, for the TestFlight workflow's first step and for
// tools/testflight.mjs. App Store Connect refuses such notes only once the build is uploaded and
// processed. On Node.js 24.2 or later:
//
//   node tools/testflight-notes.mjs en-US=notes.en.txt zh-Hans=notes.zh.txt

import { readFileSync } from 'node:fs'

export const MAX_LENGTH = 4000

/// The characters App Store Connect is known to refuse, besides control characters. Add one here
/// when its answer names another ("Text for whatsNew contains invalid characters").
export const REFUSED = ['<', '>', '⟨', '⟩']

const isControl = (char) => char !== '\n' && /\p{Cc}/u.test(char)

function nameOf(char) {
  const code = `U+${char.codePointAt(0).toString(16).toUpperCase().padStart(4, '0')}`
  return isControl(char) ? `the control character ${code}` : `"${char}" (${code})`
}

const ITEM = /^([ \t]*)(?:[-*+•]|(\d{1,9}[.)]))[ \t]+(?=\S)/
const HEADING = /^ {0,3}#{1,6}[ \t]+/
const QUOTE = /^ {0,3}(?:>[ \t]?)+/
const RULE = /^ {0,3}([-*_])(?:[ \t]*\1){2,}[ \t]*$/
const FENCE = /^[ \t]*(`{3,}|~{3,})/

/// The marks of a paragraph or an item taken off. Line breaks stay, so its lines keep their numbers.
function plainInline(markdown) {
  const kept = []
  // What is put aside is not looked at again: code, escaped marks and addresses.
  const keep = (text) => `\uE000${kept.push(text) - 1}\uE001`
  const restore = (text) =>
    text.replace(/\uE000(\d+)\uE001/g, (all, index) => (index in kept ? restore(kept[index]) : all))
  // A name between underscores, such as __init__, is a name and not bold.
  const unwrap = (all, inner) => (/^\w+$/.test(inner) && all.startsWith('_') ? all : inner)
  const text = markdown
    .replace(/(?<![`\\])(`+)(?!`)([\s\S]*?[^`])\1(?!`)/g, (_, __, code) => keep(code.replace(/^ (.+) $/, '$1')))
    .replace(/\\([!-/:-@[-`{-~])/g, (_, mark) => keep(mark))
    .replace(/<((?:https?|mailto):[^<>\s]+)>/g, (_, url) => keep(url))
    .replace(
      /!?\[((?:[^[\]]|\[[^[\]]*\])*)\]\([ \t]*<?((?:[^()<>\s]|\([^()<>\s]*\))+)>?(?:[ \t]+"[^"\n]*")?[ \t]*\)/g,
      (_, label, url) => (label === '' || label === url ? keep(url) : `${label} (${keep(url)})`),
    )
    .replace(/\bhttps?:\/\/[A-Za-z0-9\-._~:/?#@!$&'()*+,;=%]*[A-Za-z0-9\-_~/#@$&+=%]/g, keep)
    // Stars and underscores inside a word, a path or a pattern such as src/**/*.ts stay.
    .replace(/(?<![\w*/])\*\*(?=[^\s*/])([\s\S]*?[^\s*/])\*\*(?![\w*/])/g, '$1')
    .replace(/(?<![\p{L}\p{N}_])__(?=[^\s_])([\s\S]*?[^\s_])__(?![\p{L}\p{N}_])/gu, unwrap)
    .replace(/(?<![\w*/])\*(?=[^\s*/])([^*]*?[^\s*/])\*(?![\w*/])/g, '$1')
    .replace(/(?<![\p{L}\p{N}_])_(?=[^\s_])([^_]*?[^\s_])_(?![\p{L}\p{N}_])/gu, '$1')
    .replace(/~~(?=\S)([\s\S]*?\S)~~/g, '$1')
  return restore(text)
}

/// The plain text of Markdown notes, line by line, each with the number of the line it came from (0
/// for an empty line put between list items). Items begin with "• " or their number.
function plainLines(markdown) {
  const out = []
  let block = []
  let fence
  const flush = () => {
    if (block.length === 0) return
    const texts = plainInline(block.map(({ text }) => text).join('\n')).split('\n')
    block.forEach(({ start, line }, index) => out.push({ line, text: start + texts[index] }))
    block = []
  }
  markdown.split('\n').forEach((source, index) => {
    const line = index + 1
    const mark = source.match(FENCE)?.[1]
    if (fence) {
      // Code stays as it is written.
      if (mark?.startsWith(fence) && source.trim() === mark) fence = undefined
      else out.push({ line, text: source })
      return
    }
    if (mark) {
      flush()
      fence = mark
      return
    }
    let text = source.replace(/(?: {2,}|(?<!\\)\\)$/, '').replace(QUOTE, '')
    let start = ''
    if (RULE.test(text)) text = ''
    const item = text.match(ITEM)
    if (item) {
      flush()
      if (out.length > 0 && out.at(-1).text !== '') out.push({ line: 0, text: '' })
      start = `${item[1].replaceAll('\t', '    ')}${item[2] ?? '•'} `
      text = text.slice(item[0].length)
    } else if (HEADING.test(text)) {
      flush()
      text = text.replace(HEADING, '').replace(/[ \t]+#+[ \t]*$/, '')
      out.push({ line, text: plainInline(text) })
      return
    }
    if (!item && text.trim() === '') {
      flush()
      out.push({ line, text: '' })
      return
    }
    block.push({ start, text, line })
  })
  flush()
  return out
}

const joined = (lines) =>
  lines
    .map(({ text }) => text)
    .join('\n')
    .trim()

/// The Markdown of a note as TestFlight is to show it.
export function plainText(markdown) {
  return joined(plainLines(markdown))
}

/// What is wrong with a note, one line for each character refused and one for its length; empty
/// when App Store Connect should take it. It is the plain text that is checked, by the line numbers
/// of the Markdown.
export function noteProblems(locale, markdown) {
  const plain = plainLines(markdown)
  const found = new Map()
  for (const { line, text } of plain) {
    for (const char of text) {
      if (!REFUSED.includes(char) && !isControl(char)) continue
      if (!found.has(char)) found.set(char, new Set())
      found.get(char).add(line)
    }
  }
  const problems = [...found].map(([char, lines]) => {
    const where = `line${lines.size > 1 ? 's' : ''} ${[...lines].join(', ')}`
    return `What to Test (${locale}) has ${nameOf(char)} on ${where}, which App Store Connect refuses`
  })
  const length = joined(plain).length
  if (length > MAX_LENGTH)
    problems.push(`What to Test (${locale}) has ${length} characters, more than ${MAX_LENGTH}`)
  return problems
}

/// Reads `<locale>=<file>` entries, Markdown with any line endings, as plain text. Throws with all their problems.
export function readNotes(entries) {
  const notes = entries.map((entry) => {
    const at = entry.indexOf('=')
    if (at < 1) throw new Error(`Notes are given as <locale>=<file>, not ${entry}`)
    const text = readFileSync(entry.slice(at + 1), 'utf8').replaceAll('\r\n', '\n')
    return { locale: entry.slice(0, at), text }
  })
  const problems = notes.flatMap(({ locale, text }) => noteProblems(locale, text))
  if (problems.length > 0) throw new Error(problems.join('\n'))
  return notes.map(({ locale, text }) => ({ locale, whatsNew: plainText(text) }))
}

if (import.meta.main) {
  try {
    const entries = process.argv.slice(2)
    // Checking nothing must not look like notes that passed.
    if (entries.length === 0) throw new Error('No notes to check: give each as <locale>=<file>')
    for (const { locale, whatsNew } of readNotes(entries))
      console.log(`What to Test (${locale}): ${whatsNew.length} characters, fine`)
  } catch (error) {
    // Each line of its own, as an annotation ends with its line.
    const mark = process.env.GITHUB_ACTIONS ? '::error::' : ''
    for (const line of error.message.split('\n')) console.error(`${mark}${line}`)
    process.exitCode = 1
  }
}
